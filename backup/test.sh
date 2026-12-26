#!/usr/bin/env bash
#
# Tests for ../backup.sh. Runs it against a fake "server" on this machine
# (AUTOFAUNA_BACKUP_REMOTE empty = local commands and paths): two scratch
# Postgres databases stand in for production and dev, and a temp dir for the
# server's files. Nothing touches the server, ~/backups or the real dev database.
#
# Needs the local Postgres and the dev credentials in .env (DATABASE_USER must
# be able to create databases; it's a superuser per CLAUDE.md § Testing).
#
# Usage: backup/test.sh

set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SCRIPT="$ROOT/backup.sh"
T="$(mktemp -d)"

envval() { grep -E "^$1=" "$ROOT/.env" 2>/dev/null | head -n 1 | cut -d= -f2- | tr -d '\r'; }
DBUSER="${DATABASE_USER:-$(envval DATABASE_USER)}"
export PGPASSWORD="${DATABASE_PASSWORD:-$(envval DATABASE_PASSWORD)}"
export PGHOST=localhost
PROD="autofauna_backup_test_prod_$$"
DEVDB="autofauna_backup_test_dev_$$"

cleanup() {
  dropdb -U "$DBUSER" --if-exists "$PROD" 2>/dev/null
  dropdb -U "$DBUSER" --if-exists "$DEVDB" 2>/dev/null
  rm -rf "$T"
}
trap cleanup EXIT

FAILS=0
ok()   { echo "ok   - $*"; }
fail() { echo "FAIL - $*"; FAILS=$((FAILS + 1)); }
check() { local msg="$1"; shift; if "$@"; then ok "$msg"; else fail "$msg"; fi; }
sql() { psql -X -q -At -v ON_ERROR_STOP=1 -U "$DBUSER" -d "$1" -c "$2"; }
has() { [[ "$(sql "$1" "$2")" == "$3" ]]; }  # has <db> <query> <expected>

SCHEMA="
create table schema_migrations (version varchar primary key);
create table ar_internal_metadata (key varchar primary key, value varchar);
create table users (id serial primary key, email varchar);
create table projects (id serial primary key, owner_id int);
create table plants (id serial primary key, project_id int, name varchar);
create table locations (id serial primary key, project_id int);
create table tanks (id serial primary key, project_id int);
create table active_storage_blobs (id serial primary key, key varchar);
create table active_storage_attachments (id serial primary key, record_type varchar, record_id int, blob_id int);
create table active_storage_variant_records (id serial primary key, blob_id int);
"
make_db() {  # make_db <name> <plant name> <environment>
  dropdb -U "$DBUSER" --if-exists "$1" 2>/dev/null && createdb -U "$DBUSER" "$1" || return 1
  sql "$1" "$SCHEMA
    insert into schema_migrations values ('20260101000001');
    insert into ar_internal_metadata values ('environment', '$3');
    insert into users (email) values ('a@example.com'), ('b@example.com');
    insert into projects (owner_id) values (1), (2);
    insert into plants (project_id, name) values (1, '$2'), (2, 'Cactus');
    insert into active_storage_blobs (key) values ('aabbcc1'), ('ddeeff2'), ('gghhii3');
    insert into active_storage_variant_records (blob_id) values (1);
    insert into active_storage_attachments (record_type, record_id, blob_id) values
      ('Plant', 1, 1), ('Plant', 2, 2), ('ActiveStorage::VariantRecord', 1, 3);"
}

APP="$T/app"      # the server's deploy_to
BK="$T/backups"
STORE="$T/dev-storage"
reset_server() {
  rm -rf "$APP"
  mkdir -p "$APP/shared/storage/aa/bb" "$APP/shared/storage/dd/ee" "$APP/shared/storage/gg/hh" \
           "$APP/shared/config"
  echo fern > "$APP/shared/storage/aa/bb/aabbcc1"
  echo cactus > "$APP/shared/storage/dd/ee/ddeeff2"
  echo variant > "$APP/shared/storage/gg/hh/gghhii3"
  echo key > "$APP/shared/config/master.key"
  echo 'RAILS_MASTER_KEY=x' > "$APP/.rbenv-vars"
  make_db "$PROD" Fern production
}
env_run() {  # env_run <stdin> <args...>: backup.sh with the fake setup
  local input="$1"; shift
  printf '%s\n' "$input" | AUTOFAUNA_BACKUP_REMOTE="" AUTOFAUNA_DEPLOY_PATH="$APP" \
    AUTOFAUNA_PROD_DB="${PRODDB_OVERRIDE:-$PROD}" AUTOFAUNA_PROD_DB_USER="$DBUSER" AUTOFAUNA_PROD_DB_HOST=localhost \
    AUTOFAUNA_SIDEKIQ_STOP="echo stop >> $T/services" AUTOFAUNA_SIDEKIQ_START="echo start >> $T/services" \
    AUTOFAUNA_APP_RESTART="echo restart >> $T/services" \
    AUTOFAUNA_BACKUP_DIR="$BK" AUTOFAUNA_DEV_STORAGE="$STORE" \
    DATABASE="$DEVDB" DATABASE_USER="$DBUSER" DATABASE_PASSWORD="$PGPASSWORD" AUTOFAUNA_DEV_DB_HOST=localhost \
    bash "$SCRIPT" "$@" > "$T/out" 2>&1
  local rc=$?
  [[ -z "${VERBOSE:-}" ]] || sed "s/^/   | /" "$T/out"
  return $rc
}
run() { env_run "" "$@"; }  # output goes to $T/out
TODAY="$(date +%F)"

psql -X -U "$DBUSER" -d postgres -Atc 'select 1' >/dev/null 2>&1 \
  || { echo "can't reach Postgres as $DBUSER (check .env)"; exit 1; }

# --- Snapshot layout -----------------------------------------------------------
reset_server
run; rc=$?
check "first run succeeds" test $rc -eq 0
check "snapshot has a readable db.dump" pg_restore --list "$BK/$TODAY/db.dump" -f /dev/null
check "snapshot records the schema version" grep -qx 20260101000001 "$BK/$TODAY/schema_version"
check "snapshot has the uploads" test -f "$BK/$TODAY/storage/aa/bb/aabbcc1"
check "snapshot has master.key" test -f "$BK/$TODAY/server/master.key"
check "snapshot has .rbenv-vars" test -f "$BK/$TODAY/server/rbenv-vars"
check "missing production.key only warns" grep -q "could not copy.*production.key" "$T/out"
check "missing shared/public dirs are skipped" test -z "$(ls -A "$BK/$TODAY/public")"
check "latest points at today" test "$(readlink "$BK/latest")" = "$TODAY"
check "backup dir is 700" test "$(stat -c %a "$BK")" = 700

# --- Hard links against the previous snapshot ------------------------------------
mv "$BK/$TODAY" "$BK/2000-01-01"
mkdir -p "$APP/shared/public/uploads"; echo old > "$APP/shared/public/uploads/a.png"
run; rc=$?
check "second run succeeds" test $rc -eq 0
check "shared/public/uploads copied once it exists" test -f "$BK/$TODAY/public/uploads/a.png"
same_inode() { [[ -e "$1" && -e "$2" && "$(stat -c %i "$1")" == "$(stat -c %i "$2")" ]]; }
check "unchanged upload is hard-linked" \
  same_inode "$BK/$TODAY/storage/aa/bb/aabbcc1" "$BK/2000-01-01/storage/aa/bb/aabbcc1"
rm -rf "$BK"

# --- A failed dump -----------------------------------------------------------------
reset_server
mkdir -p "$BK/2000-01-01"
PRODDB_OVERRIDE="no_such_db_$$" run; rc=$?
check "failed pg_dump fails the run" test $rc -ne 0
check "no snapshot written for today" test ! -e "$BK/$TODAY"
check "older snapshot untouched" test -d "$BK/2000-01-01"
check "in-progress dir kept for inspection" test -d "$BK/.in-progress-$TODAY"
rm -rf "$BK"

# --- Stale in-progress dirs are pruned -------------------------------------------
mkdir -p "$BK/.in-progress-2000-01-01" "$BK/.in-progress-recent"
touch -d '10 days ago' "$BK/.in-progress-2000-01-01"
run
check "week-old in-progress dir removed" test ! -e "$BK/.in-progress-2000-01-01"
check "recent in-progress dir kept" test -d "$BK/.in-progress-recent"
rm -rf "$BK"

# --- Retention: 14 daily + 8 weekly ----------------------------------------------
mkdir -p "$BK"
for i in $(seq 1 90); do mkdir "$BK/$(date -d "$TODAY - $i days" +%F)"; done
run; rc=$?
check "run with 90 old snapshots succeeds" test $rc -eq 0
mapfile -t KEPT < <(find "$BK" -mindepth 1 -maxdepth 1 -type d -name '????-??-??' -printf '%f\n' | sort)
check "22 snapshots kept (14 daily + 8 weekly)" test ${#KEPT[@]} -eq 22
newest14=$(printf '%s\n' "${KEPT[@]}" | tail -n 14)
expect14=$(for i in $(seq 13 -1 0); do date -d "$TODAY - $i days" +%F; done)
check "the 14 newest days are the daily ones" test "$newest14" = "$expect14"
weeks=$(printf '%s\n' "${KEPT[@]}" | head -n 8 | while read -r d; do date -d "$d" +%G-W%V; done | sort -u | wc -l)
check "the 8 older ones are in 8 different weeks" test "$weeks" -eq 8
rm -rf "$BK"

# --- --check and --list ------------------------------------------------------------
mkdir -p "$BK/$(date -d "$TODAY - 5 days" +%F)"
run --check; rc=$?
check "--check fails on a 5-day-old snapshot" test $rc -ne 0
mkdir -p "$BK/$TODAY"
run --check; rc=$?
check "--check passes on today's snapshot" test $rc -eq 0
rm -rf "$BK"
run
run --list; rc=$?
check "--list shows today's snapshot and its schema" grep -q "^$TODAY .*20260101000001" "$T/out"

# --- --restore dev -----------------------------------------------------------------
make_db "$DEVDB" "DEV WORK" development
rm -rf "$STORE"
run --restore dev --dry-run; rc=$?
check "--restore dev --dry-run is refused" test $rc -ne 0
run --restore dev; rc=$?
check "--restore dev succeeds" test $rc -eq 0
check "dev database holds production's rows" has "$DEVDB" "select name from plants where id = 1" Fern
check "dev environment flag is reset to development" \
  has "$DEVDB" "select value from ar_internal_metadata where key = 'environment'" development
check "replaced dev database kept in dev-previous/" \
  bash -c "pg_restore --data-only --table=plants -f - '$BK/dev-previous/db.dump' | grep -q 'DEV WORK'"
check "shallow restore copies no uploads" test ! -e "$STORE/aa"
run --restore dev dev-previous; rc=$?
check "--restore dev dev-previous undoes the load" has "$DEVDB" "select name from plants where id = 1" "DEV WORK"
run --restore dev --deep; rc=$?
check "--restore dev --deep succeeds" test $rc -eq 0
check "--deep copies all uploads" test -f "$STORE/dd/ee/ddeeff2"
rm -rf "$STORE"
AUTOFAUNA_SYNC_USER_EMAIL=a@example.com run --restore dev --deep; rc=$?
check "--deep with a user email succeeds" test $rc -eq 0
check "... copies that user's upload" test -f "$STORE/aa/bb/aabbcc1"
check "... and its tracked variant" test -f "$STORE/gg/hh/gghhii3"
check "... but not another user's" test ! -e "$STORE/dd/ee/ddeeff2"

# Everything above ran without a plant_photos table, like a snapshot from before photo history.
mkdir -p "$APP/shared/storage/ii/jj" "$APP/shared/storage/kk/ll"
echo old-photo > "$APP/shared/storage/ii/jj/iijjkk4"
echo cactus-photo > "$APP/shared/storage/kk/ll/kkllmm5"
sql "$PROD" "
  create table plant_photos (id serial primary key, plant_id int);
  insert into plant_photos (plant_id) values (1), (2);
  insert into active_storage_blobs (key) values ('iijjkk4'), ('kkllmm5');
  insert into active_storage_attachments (record_type, record_id, blob_id) values
    ('PlantPhoto', 1, 4), ('PlantPhoto', 2, 5);"
rm -rf "$STORE"
run && AUTOFAUNA_SYNC_USER_EMAIL=a@example.com run --restore dev --deep; rc=$?
check "--deep with a user email succeeds once plant_photos exists" test $rc -eq 0
check "... copies that user's photo history" test -f "$STORE/ii/jj/iijjkk4"
check "... still copies the plant's main image" test -f "$STORE/aa/bb/aabbcc1"
check "... but not another user's photos" test ! -e "$STORE/kk/ll/kkllmm5"
AUTOFAUNA_SYNC_USER_EMAIL=nobody@example.com run --restore dev --deep; rc=$?
check "--deep with an unknown email fails loudly" test $rc -ne 0

# --- --sync ------------------------------------------------------------------------
sql "$PROD" "update plants set name = 'Fresh' where id = 1"
run --sync; rc=$?
check "--sync succeeds" test $rc -eq 0
check "--sync loaded the new snapshot into dev" has "$DEVDB" "select name from plants where id = 1" Fresh
sql "$DEVDB" "insert into schema_migrations values ('20990101000000'); update plants set name = 'MIGRATING' where id = 1"
sql "$PROD" "update plants set name = 'Fresher' where id = 1"
run --sync; rc=$?
check "--sync with dev ahead of prod still exits 0" test $rc -eq 0
check "... says it skipped the dev load" grep -q "skipped loading it into dev" "$T/out"
check "... leaves dev alone" has "$DEVDB" "select name from plants where id = 1" MIGRATING
check "... but keeps the backup" \
  bash -c "pg_restore --data-only --table=plants -f - '$BK/$TODAY/db.dump' | grep -q Fresher"
PRODDB_OVERRIDE="no_such_db_$$" run --sync; rc=$?
check "--sync with a failed dump fails" test $rc -ne 0

# --- --restore prod --------------------------------------------------------------
reset_server
rm -rf "$BK" "$T/services"
run
sql "$PROD" "update plants set name = 'CHANGED' where id = 1"
echo changed > "$APP/shared/storage/aa/bb/aabbcc1"
run --restore; rc=$?
check "--restore without a target fails" test $rc -ne 0
run --restore prod --dry-run; rc=$?
check "--restore prod --dry-run succeeds" test $rc -eq 0
check "--restore prod --dry-run lists the upload it would copy" grep -q 'aa/bb/aabbcc1' "$T/out"
check "--restore prod --dry-run changes nothing" has "$PROD" "select name from plants where id = 1" CHANGED
check "--restore prod --dry-run leaves the uploads" grep -q changed "$APP/shared/storage/aa/bb/aabbcc1"
check "--restore prod --dry-run takes no pre-restore snapshot" \
  test -z "$(find "$BK" -maxdepth 1 -name 'pre-restore-*')"
check "--restore prod --dry-run touches no services" test ! -e "$T/services"
env_run no --restore prod; rc=$?
check "--restore prod aborts without 'yes'" test $rc -ne 0
check "an aborted restore changes nothing" has "$PROD" "select name from plants where id = 1" CHANGED
echo extra > "$APP/shared/storage/zz-newer-upload"
env_run yes --restore prod; rc=$?
check "--restore prod succeeds" test $rc -eq 0
check "--restore prod puts the snapshot's database back" has "$PROD" "select name from plants where id = 1" Fern
check "--restore prod puts the snapshot's uploads back" grep -q fern "$APP/shared/storage/aa/bb/aabbcc1"
check "--restore prod keeps newer uploads (no --delete)" test -f "$APP/shared/storage/zz-newer-upload"
check "--restore prod stops Sidekiq, restarts the app, starts Sidekiq" \
  test "$(tr '\n' ' ' < "$T/services")" = "stop restart start "
PRE="$(find "$BK" -maxdepth 1 -type d -name 'pre-restore-*' | head -n 1)"
check "--restore prod saved the overwritten database first" \
  bash -c "pg_restore --data-only --table=plants -f - '$PRE/db.dump' | grep -q CHANGED"
check "pre-restore snapshot isn't counted as a dated snapshot" test "$(readlink "$BK/latest")" = "$TODAY"

echo
if (( FAILS )); then echo "$FAILS test(s) failed"; exit 1; fi
echo "all tests passed"
