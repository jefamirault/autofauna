#!/usr/bin/env bash
#
# Back up production's live data, sync it into local dev, and restore it.
# Follows the live-data skill's contract (Rails + Postgres + Active Storage).
#
# Usage:
#   ./backup.sh                          # take today's snapshot, then prune old ones
#   ./backup.sh --list                   # show the snapshots on this machine
#   ./backup.sh --check                  # exit 1 if the newest snapshot is over 2 days old
#   ./backup.sh --sync [--deep]          # snapshot, then load it into local dev
#   ./backup.sh --restore dev  [DATE] [--deep]
#                                        # load a snapshot (default: latest) into local dev
#   ./backup.sh --restore prod [DATE] [--dry-run]
#                                        # put a snapshot back on the production server
#
# Each run writes a dated snapshot under $AUTOFAUNA_BACKUP_DIR (default
# ~/backups/autofauna), for example ~/backups/autofauna/2026-12-07/:
#
#   db.dump          pg_dump -Fc of the production database, streamed over SSH
#                    (nothing is left on the server)
#   schema_version   the newest migration in db.dump
#   storage/         shared/storage/: Active Storage uploads (Disk service)
#   public/          shared/public/{uploads,system}, if the server has them
#   server/          master.key, sidekiq.yml, .rbenv-vars, production.key.
#                    These hold secrets, so the backup dir is kept at 700.
#
# Unchanged files are hard-linked to the previous snapshot (rsync --link-dest),
# so a daily run costs little more than the dump unless uploads changed.
# Retention: the newest 14 snapshots, plus the newest snapshot of each of the
# 8 most recent weeks before those. A snapshot whose dump doesn't read back
# (pg_restore --list) fails the run, is kept as .in-progress-<date> for a week,
# and nothing is pruned.
#
# Dev: the database named in .env (DATABASE, DATABASE_USER, DATABASE_PASSWORD).
#   Shallow (default): the database only. --deep also copies the uploads into
#   ./storage (no deletes). With AUTOFAUNA_SYNC_USER_EMAIL set (an app login
#   email), --deep copies only that user's uploads (backup/user_storage_paths.sql).
#   The dev database being replaced is dumped to <backup dir>/dev-previous/ first.
#   --sync skips the dev load (exit 0) when dev has a migration newer than the
#   snapshot, so an in-progress migration isn't wiped every night.
#
# Restoring to prod first asks for "yes", then takes a pre-restore-<timestamp>
# snapshot of production (kept 30 days), stops Sidekiq, restores the database
# (one transaction), copies the uploads back (no deletes), restarts Passenger
# and starts Sidekiq.
#
# Scheduled daily (--sync) by backup/autofauna-backup.timer; a failed run pops
# a Windows toast (backup/autofauna-backup-failed.service). See
# docs/deployment.md § Backups. Needs passwordless SSH to the server and a
# ~/.pgpass there for the database user.
# Tests: backup/test.sh (fake "server" = this machine, scratch databases).

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# .env and .rbenv-vars supply defaults; anything already set in the
# environment wins, so AUTOFAUNA_SERVER=... ./backup.sh (and backup/test.sh)
# behave as they read. Parsed, not sourced: .env has CRLF line endings.
load_defaults() {
  local file="$1" line key val
  [[ -f "$file" ]] || return 0
  while IFS= read -r line || [[ -n "$line" ]]; do
    line="${line%$'\r'}"
    [[ "$line" =~ ^[[:space:]]*(export[[:space:]]+)?([A-Za-z_][A-Za-z0-9_]*)=(.*)$ ]] || continue
    key="${BASH_REMATCH[2]}" val="${BASH_REMATCH[3]}"
    [[ "$val" =~ ^\"(.*)\"$ || "$val" =~ ^\'(.*)\'$ ]] && val="${BASH_REMATCH[1]}"
    [[ -n "${!key+x}" ]] || printf -v "$key" '%s' "$val"
  done < "$file"
}
load_defaults "$SCRIPT_DIR/.env"
load_defaults "$SCRIPT_DIR/.rbenv-vars"

# The server Capistrano deploys to, unless AUTOFAUNA_SERVER says otherwise.
default_host() {
  sed -nE 's/^[[:space:]]*server[[:space:]]+"([^"]+)".*/\1/p' \
    "$SCRIPT_DIR/config/deploy/production.rb" 2>/dev/null | head -n 1
}
HOST="${AUTOFAUNA_SERVER:-$(default_host)}"
SSH_USER="${AUTOFAUNA_USER:-deploy}"
APP_PATH="${AUTOFAUNA_DEPLOY_PATH:-/home/deploy/autofauna}"
PROD_DB="${AUTOFAUNA_PROD_DB:-autofauna}"
PROD_DB_USER="${AUTOFAUNA_PROD_DB_USER:-deploy}"
PROD_DB_HOST="${AUTOFAUNA_PROD_DB_HOST:-127.0.0.1}"
SIDEKIQ_STOP="${AUTOFAUNA_SIDEKIQ_STOP:-sudo systemctl stop sidekiq-autofauna}"
SIDEKIQ_START="${AUTOFAUNA_SIDEKIQ_START:-sudo systemctl start sidekiq-autofauna}"
APP_RESTART="${AUTOFAUNA_APP_RESTART:-touch $APP_PATH/current/tmp/restart.txt}"

BACKUP_DIR="${AUTOFAUNA_BACKUP_DIR:-$HOME/backups/autofauna}"
KEEP_DAILY="${AUTOFAUNA_KEEP_DAILY:-14}"
KEEP_WEEKLY="${AUTOFAUNA_KEEP_WEEKLY:-8}"

DEV_DB="${DATABASE:-autofauna_development}"
DEV_DB_USER="${DATABASE_USER:-$USER}"
DEV_DB_HOST="${AUTOFAUNA_DEV_DB_HOST:-localhost}"
DEV_DB_PASSWORD="${DATABASE_PASSWORD:-}"
DEV_STORAGE="${AUTOFAUNA_DEV_STORAGE:-$SCRIPT_DIR/storage}"

# Source prefix for rsync/ssh. Empty means "this machine" (used by backup/test.sh).
REMOTE="${AUTOFAUNA_BACKUP_REMOTE-$SSH_USER@$HOST:}"
SSH_OPTS=(-o BatchMode=yes -o ConnectTimeout=20)

log() { echo ">> $*"; }
die() { echo "!! $*" >&2; exit 1; }

[[ -n "$REMOTE" && "$REMOTE" == *@: ]] && die "no server: set AUTOFAUNA_SERVER"

umask 077
mkdir -p "$BACKUP_DIR"
chmod 700 "$BACKUP_DIR"

snapshots() {
  # Dated snapshot dirs, oldest first. pre-restore-* and dev-previous don't match.
  find "$BACKUP_DIR" -mindepth 1 -maxdepth 1 -type d -name '????-??-??' -printf '%f\n' | sort
}

remote() {  # remote <shell command>: run on the server (or here, for the tests)
  if [[ -n "$REMOTE" ]]; then
    ssh "${SSH_OPTS[@]}" "${REMOTE%:}" "$1"
  else
    bash -c "$1"
  fi
}

remote_tty() {  # like remote, but with a terminal so sudo can ask for a password
  if [[ -n "$REMOTE" ]]; then
    ssh -t -o ConnectTimeout=20 "${REMOTE%:}" "$1"
  else
    bash -c "$1"
  fi
}

q() { printf '%q' "$1"; }

dev_psql() {  # dev_psql <args...>: psql against the dev database
  PGPASSWORD="$DEV_DB_PASSWORD" psql -X -q -v ON_ERROR_STOP=1 \
    -h "$DEV_DB_HOST" -U "$DEV_DB_USER" -d "$DEV_DB" "$@"
}

dump_version() {  # dump_version <db.dump>: newest schema_migrations version in it
  pg_restore --data-only --table=schema_migrations -f - "$1" 2>/dev/null \
    | grep -E '^[0-9]+$' | sort -n | tail -n 1
}

# --- Snapshot ------------------------------------------------------------------

take_snapshot() {  # take_snapshot <name>: pull everything live into $BACKUP_DIR/<name>
  local name="$1"
  local dest="$BACKUP_DIR/$name" work="$BACKUP_DIR/.in-progress-$name"
  rm -rf "$work"
  mkdir -p "$work"/{storage,public,server}

  # Hard-link unchanged files against the newest dated snapshot.
  local prev
  prev="$(snapshots | grep -v "^$name\$" | tail -n 1 || true)"

  pull() {  # pull <remote path> <dest under $work> [subdir for --link-dest]
    local src="$1" dst="$2" sub="${3:-}"
    local link=()
    if [[ -n "$prev" && -n "$sub" && -d "$BACKUP_DIR/$prev/$sub" ]]; then
      link=(--link-dest="$BACKUP_DIR/$prev/$sub")
    fi
    rsync -a -e "ssh ${SSH_OPTS[*]}" "${link[@]}" "$REMOTE$src" "$work/$dst"
  }

  log "Backing up ${REMOTE:-local}… -> $dest"
  # Streamed straight to this machine: no dump is left on the server.
  remote "pg_dump -Fc -h $(q "$PROD_DB_HOST") -U $(q "$PROD_DB_USER") $(q "$PROD_DB")" \
    > "$work/db.dump" || die "pg_dump failed; partial run kept in $work"

  pull "$APP_PATH/shared/storage/" "storage/" storage
  # Capistrano linked dirs that may be empty or missing. test -d exits 1 for
  # "no such dir"; anything else (ssh's 255) is a failure, not a reason to
  # quietly leave them out of the snapshot.
  local d rc
  for d in uploads system; do
    rc=0
    remote "test -d $(q "$APP_PATH/shared/public/$d")" || rc=$?
    case $rc in
      0) mkdir -p "$work/public/$d"; pull "$APP_PATH/shared/public/$d/" "public/$d/" "public/$d" ;;
      1) ;;
      *) die "could not check for shared/public/$d on the server (exit $rc)" ;;
    esac
  done
  # Rebuild helpers: nice to have, so a failure here warns instead of failing.
  local spec
  for spec in "$APP_PATH/shared/config/master.key|server/" \
              "$APP_PATH/shared/config/sidekiq.yml|server/" \
              "$APP_PATH/shared/config/credentials/production.key|server/" \
              "$APP_PATH/.rbenv-vars|server/rbenv-vars"; do
    pull "${spec%%|*}" "${spec#*|}" 2>/dev/null || echo "?? could not copy ${spec%%|*} (skipped)" >&2
  done

  # Refuse to keep a snapshot whose dump doesn't read back. Pruning would
  # otherwise eventually rotate the good copies out. (Not grep -q: under
  # pipefail, its early exit makes pg_restore die of SIGPIPE.)
  pg_restore --list "$work/db.dump" 2>/dev/null | grep 'TABLE DATA public schema_migrations' >/dev/null \
    || die "db.dump missing or unreadable in $work; kept it for inspection, previous snapshots untouched"
  dump_version "$work/db.dump" > "$work/schema_version"

  # Swap in atomically-enough: a same-day re-run replaces that day's snapshot.
  rm -rf "$dest"
  mv "$work" "$dest"
  log "Snapshot $name written ($(du -sh --apparent-size "$dest" | cut -f1), schema $(cat "$dest/schema_version"))."
}

cleanup() {
  # Failed runs keep their .in-progress dir for inspection; drop week-old ones.
  find "$BACKUP_DIR" -mindepth 1 -maxdepth 1 -type d -name '.in-progress-*' -mtime +7 \
    -exec rm -rf {} + 2>/dev/null || true
  find "$BACKUP_DIR" -mindepth 1 -maxdepth 1 -type d -name 'pre-restore-*' -mtime +30 \
    -exec rm -rf {} + 2>/dev/null || true
}

retention() {
  local -a all
  mapfile -t all < <(snapshots)
  local -A keep=() week_seen=()
  local n=${#all[@]} i d s wk weeks=0
  for (( i = n - 1, d = 0; i >= 0 && d < KEEP_DAILY; i--, d++ )); do
    keep[${all[i]}]=1
  done
  for (( i = n - 1; i >= 0 && weeks < KEEP_WEEKLY; i-- )); do
    s="${all[i]}"
    [[ -n "${keep[$s]:-}" ]] && continue
    wk="$(date -d "$s" +%G-W%V)"
    if [[ -z "${week_seen[$wk]:-}" ]]; then
      week_seen[$wk]=1
      keep[$s]=1
      weeks=$((weeks + 1))
    fi
  done
  for s in "${all[@]}"; do
    if [[ -z "${keep[$s]:-}" ]]; then
      rm -rf "${BACKUP_DIR:?}/$s"
      log "Pruned $s"
    fi
  done
  log "Done. ${#keep[@]} snapshot(s) kept in $BACKUP_DIR."
}

backup_today() {
  local today
  today="$(date +%F)"
  cleanup
  take_snapshot "$today"
  ln -sfn "$today" "$BACKUP_DIR/latest"
  retention
}

# --- Restore -----------------------------------------------------------------

snapshot_dir() {  # snapshot_dir [DATE]: echo a usable snapshot's path, or die
  local date="${1:-}"
  [[ -n "$date" ]] || date="$(snapshots | tail -n 1)"
  local src="$BACKUP_DIR/$date"
  [[ -n "$date" && -f "$src/db.dump" ]] || die "no usable snapshot ${date:-(none)} in $BACKUP_DIR"
  echo "$src"
}

restore_dev() {  # restore_dev <snapshot dir> <deep: 0|1> <from sync: 0|1>
  local src="$1" deep="$2" sync="$3"
  local snap_ver dev_ver repo_ver
  snap_ver="$(cat "$src/schema_version" 2>/dev/null || dump_version "$src/db.dump")"

  dev_psql -c 'select 1' >/dev/null \
    || die "can't reach the dev database $DEV_DB on $DEV_DB_HOST as $DEV_DB_USER (check .env)"
  dev_ver="$(dev_psql -Atc "select coalesce(max(version), '') from schema_migrations" 2>/dev/null || true)"

  # Dev is ahead of the snapshot: a migration in progress that a load would wipe.
  if [[ -n "$dev_ver" && "$dev_ver" > "$snap_ver" ]]; then
    if (( sync )); then
      log "Dev database is at migration $dev_ver, newer than the snapshot's $snap_ver:"
      log "skipped loading it into dev (the backup itself is kept). Use --restore dev to force."
      return 0
    fi
    log "Warning: dev is at migration $dev_ver, newer than the snapshot's $snap_ver; replacing it anyway."
  fi

  log "Loading $src -> dev database $DEV_DB"
  # One level of undo: the dev database this replaces becomes dev-previous/
  # once the load succeeds (so "--restore dev dev-previous" also works).
  local prev="$BACKUP_DIR/dev-previous" next="$BACKUP_DIR/.dev-previous-new"
  rm -rf "$next"
  mkdir -p "$next"
  PGPASSWORD="$DEV_DB_PASSWORD" pg_dump -Fc -h "$DEV_DB_HOST" -U "$DEV_DB_USER" "$DEV_DB" \
    > "$next/db.dump" || die "could not save the current dev database; dev untouched"

  # One transaction: if anything fails, dev is left exactly as it was.
  PGPASSWORD="$DEV_DB_PASSWORD" pg_restore --clean --if-exists --no-owner --no-acl \
    --single-transaction --exit-on-error \
    -h "$DEV_DB_HOST" -U "$DEV_DB_USER" -d "$DEV_DB" "$src/db.dump" \
    || { rm -rf "$next"; die "pg_restore into $DEV_DB failed; dev database unchanged"; }
  rm -rf "$prev"
  mv "$next" "$prev"
  # The dump says "production", which makes Rails refuse destructive dev tasks.
  dev_psql -c "update ar_internal_metadata set value = 'development' where key = 'environment'"

  if (( deep )); then
    mkdir -p "$DEV_STORAGE"
    if [[ -n "${AUTOFAUNA_SYNC_USER_EMAIL:-}" ]]; then
      local list
      list="$(mktemp)"
      dev_psql -At -v email="$AUTOFAUNA_SYNC_USER_EMAIL" \
        -f "$SCRIPT_DIR/backup/user_storage_paths.sql" > "$list"
      if [[ ! -s "$list" ]]; then
        rm -f "$list"
        die "no uploads for '$AUTOFAUNA_SYNC_USER_EMAIL' (is that the app login email?); database was loaded"
      fi
      log "Copying $(wc -l < "$list") upload(s) for $AUTOFAUNA_SYNC_USER_EMAIL -> $DEV_STORAGE"
      rsync -a --files-from="$list" "$src/storage/" "$DEV_STORAGE/"
      rm -f "$list"
    else
      log "Copying all uploads -> $DEV_STORAGE"
      rsync -a "$src/storage/" "$DEV_STORAGE/"
    fi
  else
    log "Uploads not copied (shallow; pass --deep). Missing images show as broken in dev."
  fi

  repo_ver="$(find "$SCRIPT_DIR/db/migrate" -name '[0-9]*_*.rb' -printf '%f\n' 2>/dev/null \
    | cut -d_ -f1 | sort -n | tail -n 1)"
  log "Dev database now holds $(basename "$src") (schema $snap_ver). Restart bin/rails server if it's running."
  if [[ -n "$repo_ver" && "$repo_ver" > "$snap_ver" ]]; then
    log "This checkout has newer migrations (up to $repo_ver): run bin/rails db:migrate"
  fi
  log "Undo: $0 --restore dev dev-previous   (the database this load replaced)"
}

restore_prod() {  # restore_prod <snapshot dir> <dry: 0|1>
  local src="$1" dry="$2"
  local -a dryopt=()
  (( dry )) && dryopt=(--dry-run -i)  # -i: list what would change
  local snap_ver
  snap_ver="$(cat "$src/schema_version" 2>/dev/null || dump_version "$src/db.dump")"
  local restore_cmd
  restore_cmd="pg_restore --clean --if-exists --no-owner --no-acl --single-transaction --exit-on-error"
  restore_cmd+=" -h $(q "$PROD_DB_HOST") -U $(q "$PROD_DB_USER") -d $(q "$PROD_DB")"

  log "Restoring $src (schema $snap_ver) -> ${REMOTE:-local}${dryopt:+ (dry run: nothing is changed)}"
  if (( dry )); then
    pg_restore --list "$src/db.dump" >/dev/null || die "db.dump unreadable"
    local live_ver
    live_ver="$(remote "psql -X -At -h $(q "$PROD_DB_HOST") -U $(q "$PROD_DB_USER") -d $(q "$PROD_DB") \
      -c 'select max(version) from schema_migrations'" 2>/dev/null || echo unknown)"
    log "Database: $(pg_restore --list "$src/db.dump" | grep -c 'TABLE DATA') tables would be replaced in $PROD_DB"
    log "  (production is at schema ${live_ver:-unknown}; the snapshot is at $snap_ver)"
    log "Uploads that would be copied back (no deletes):"
  else
    read -r -p "Overwrite production's database and uploads with $(basename "$src")? Type yes: " ok
    [[ "$ok" == yes ]] || die "aborted"
    # Whatever is live now becomes restorable too, in case this was a mistake.
    take_snapshot "pre-restore-$(date +%Y-%m-%dT%H%M%S)"
    log "Stopping Sidekiq: $SIDEKIQ_STOP"
    remote_tty "$SIDEKIQ_STOP"
    log "Restoring the database (one transaction)…"
    if ! remote "$restore_cmd" < "$src/db.dump"; then
      remote_tty "$SIDEKIQ_START" || true
      die "pg_restore failed; the production database was left as it was. Sidekiq restarted."
    fi
  fi

  push() { rsync -a "${dryopt[@]}" -e "ssh ${SSH_OPTS[*]}" "$src/$1" "$REMOTE$2"; }
  push storage/ "$APP_PATH/shared/storage/"
  local d
  for d in uploads system; do
    if [[ -d "$src/public/$d" ]]; then push "public/$d/" "$APP_PATH/shared/public/$d/"; fi
  done

  if (( dry )); then
    log "Would run: $restore_cmd < db.dump"
    log "Would run: $SIDEKIQ_STOP; then $APP_RESTART; $SIDEKIQ_START"
  else
    remote "$APP_RESTART"
    remote_tty "$SIDEKIQ_START"
    log "Restored. If the deployed code has migrations newer than $snap_ver, run on the server:"
    log "  cd $APP_PATH/current && RAILS_ENV=production bin/rails db:migrate"
  fi
}

# --- Commands ----------------------------------------------------------------

parse_restore_args() {  # sets DRY DEEP DATE from the remaining args
  DRY=0; DEEP=0; DATE=""
  local a
  for a in "$@"; do
    case "$a" in
      --dry-run) DRY=1 ;;
      --deep) DEEP=1 ;;
      -*) die "unknown option: $a" ;;
      *) DATE="$a" ;;
    esac
  done
}

case "${1:-}" in
  "")
    backup_today ;;
  --sync)
    shift
    parse_restore_args "$@"
    [[ -z "$DATE" && $DRY -eq 0 ]] || die "usage: $0 --sync [--deep]"
    backup_today
    SRC="$(snapshot_dir)"  # on its own line, so a failure here stops the run
    restore_dev "$SRC" "$DEEP" 1 ;;
  --list)
    # du counts each hard-linked file once, in argument order, so the third
    # column is the disk space each snapshot adds on top of the older ones.
    mapfile -t ALL < <(snapshots)
    [[ ${#ALL[@]} -gt 0 ]] || { echo "No snapshots in $BACKUP_DIR"; exit 0; }
    printf '%-10s  %6s  %6s  %s\n' snapshot size added schema
    paste <(printf '%s\n' "${ALL[@]}") \
          <(cd "$BACKUP_DIR" && for d in "${ALL[@]}"; do du -sh --apparent-size "$d"; done | cut -f1) \
          <(cd "$BACKUP_DIR" && du -sh "${ALL[@]}" | cut -f1) \
          <(for d in "${ALL[@]}"; do cat "$BACKUP_DIR/$d/schema_version" 2>/dev/null || echo '?'; done) \
      | awk -F'\t' '{ printf "%-10s  %6s  %6s  %s\n", $1, $2, $3, $4 }'
    ;;
  --check)
    NEWEST="$(snapshots | tail -n 1)"
    [[ -n "$NEWEST" ]] || die "no snapshots in $BACKUP_DIR"
    AGE=$(( ( $(date +%s) - $(date -d "$NEWEST" +%s) ) / 86400 ))
    (( AGE <= 2 )) || die "newest snapshot is $NEWEST, $AGE days old"
    log "OK: newest snapshot is $NEWEST ($AGE day(s) old)."
    ;;
  --restore)
    TARGET="${2:-}"
    shift $(( $# < 2 ? $# : 2 ))
    parse_restore_args "$@"
    case "$TARGET" in
      prod)
        (( ! DEEP )) || die "--deep is for dev; a prod restore always includes the uploads"
        SRC="$(snapshot_dir "$DATE")"
        restore_prod "$SRC" "$DRY" ;;
      dev)
        (( ! DRY )) || die "--dry-run is for prod; a dev restore keeps the old database in dev-previous/"
        SRC="$(snapshot_dir "$DATE")"
        restore_dev "$SRC" "$DEEP" 0 ;;
      *) die "usage: $0 --restore dev|prod [DATE] [--deep|--dry-run]" ;;
    esac
    ;;
  *) die "unknown option: $1 (see the header of $0)" ;;
esac
