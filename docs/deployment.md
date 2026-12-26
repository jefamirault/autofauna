# Deployment & Dev Environment

Capistrano to the production server. Config in `config/deploy.rb` and `config/deploy/production.rb`.

```bash
cap production deploy
```

## Server environment variables (rbenv-vars)

- Location: `/home/deploy/autofauna/.rbenv-vars`
- Contains: `RAILS_MASTER_KEY`, `REDIS_URL`, `MAILGUN_SMTP_USERNAME`, `MAILGUN_SMTP_PASSWORD`
- If credentials are regenerated locally, update `RAILS_MASTER_KEY` on the server.
- VAPID keys for push notifications are stored in Rails credentials.

## Sidekiq in production

- Runs as the **system** unit `sidekiq-autofauna` (`/etc/systemd/system/sidekiq-autofauna.service`),
  `User=deploy`, `WorkingDirectory=/home/deploy/autofauna/current`. It is installed by hand, not by
  Capistrano.
- ExecStart is `/home/deploy/.rbenv/bin/rbenv exec bundle exec sidekiq -e production -C
  /home/deploy/autofauna/shared/config/sidekiq.yml` (rbenv isn't on systemd's PATH). The unit pins
  no Ruby version, so a restart picks up the new release's `.ruby-version` and gems. Secrets come
  from `EnvironmentFile=/home/deploy/autofauna/.rbenv-vars`.
- Config: `shared/config/sidekiq.yml` (a Capistrano `linked_file`). Log (stdout and stderr):
  `/home/deploy/autofauna/shared/log/sidekiq.log`.
- Stop is graceful: `ExecStop` sends `TSTP` (stop fetching), then systemd sends `TERM`; Sidekiq
  finishes or requeues in-flight jobs within `TimeoutStopSec=30`.

### Restart on deploy

`lib/capistrano/tasks/sidekiq.rake` runs `sidekiq:restart` after `deploy:publishing` (so also on
`cap production deploy:rollback`):

1. `sudo -n /usr/bin/systemctl restart sidekiq-autofauna`.
2. Waits up to `:sidekiq_boot_timeout` (120 s, `config/deploy.rb`) until the unit's main process
   has booted (its process title shows `[n of m busy]`) **and** its working directory is the
   release `current` points to.
3. Otherwise it prints `systemctl status` and the tail of `sidekiq.log` and fails the deploy. The
   new release is already live for web requests at that point; fix Sidekiq, then re-run
   `cap production sidekiq:restart`.

The restart needs sudo, and `deploy` has no general passwordless sudo. The drop-in
`config/server/sudoers-autofauna-sidekiq` allows exactly `systemctl restart sidekiq-autofauna` and
`systemctl status sidekiq-autofauna`, nothing more. Without it, `sudo -n` fails and so does the
deploy. Install it once (and again whenever the file changes) from a machine with this repo:

```bash
scp config/server/sudoers-autofauna-sidekiq deploy@<server>:/tmp/autofauna-sidekiq
ssh -t <sudo-user>@<server>     # an account that has sudo; deploy doesn't
sudo install -o root -g root -m 440 /tmp/autofauna-sidekiq /etc/sudoers.d/autofauna-sidekiq
sudo visudo -c                  # must print "parsed OK" for every file
rm /tmp/autofauna-sidekiq
exit
ssh deploy@<server> 'sudo -n /usr/bin/systemctl status sidekiq-autofauna'   # works, no prompt
ssh deploy@<server> 'sudo -n /usr/bin/systemctl stop sidekiq-autofauna'     # still refused
```

The name in `/etc/sudoers.d/` must contain no `.` and not end in `~`, or sudo silently skips it.
If `visudo -c` reports an error, `sudo rm /etc/sudoers.d/autofauna-sidekiq` before closing the
session.

The `capistrano-sidekiq` gem was dropped: the Capfile required it but never called
`install_plugin`, so it defined no tasks and nothing restarted Sidekiq. Version 2.x also defaults
to a systemd **user** unit and ignores `systemctl` failures.

### The stale `sidekiq.service`

`/etc/systemd/system/sidekiq.service` is an older unit (Ruby pinned to 3.2.2, logs in
`/home/deploy/autofauna/log/`, config read from the release). It is inactive and disabled and must
stay that way: starting it would run a second Sidekiq on the same Redis queues. Remove it:

```bash
sudo systemctl disable --now sidekiq.service   # no-op if already stopped and disabled
sudo rm /etc/systemd/system/sidekiq.service
sudo systemctl daemon-reload
systemctl list-unit-files 'sidekiq*'           # only sidekiq-autofauna.service, enabled
```

### Debugging

- `sudo systemctl status sidekiq-autofauna` (works for `deploy` without a password).
- `tail -n 100 /home/deploy/autofauna/shared/log/sidekiq.log`.
- Which release is it running? `readlink /proc/$(systemctl show -p MainPID --value
  sidekiq-autofauna)/cwd` should equal `readlink -f /home/deploy/autofauna/current`.
- **Rails commands on the server:** use `/home/deploy/autofauna/current`, e.g.
  `cd /home/deploy/autofauna/current && RAILS_ENV=production bin/rails db:migrate`.

## Backups, sync to dev, and restore

`./backup.sh` (repo root) follows the `live-data` standard. Backups live **only on Jef's desktop**
(`~/backups/autofauna/`, mode 700); there is no off-site copy.

```bash
./backup.sh                          # snapshot production -> ~/backups/autofauna/YYYY-MM-DD
./backup.sh --list                   # snapshots: size, space each adds, schema version
./backup.sh --check                  # exit 1 if the newest snapshot is over 2 days old
./backup.sh --sync [--deep]          # snapshot, then load it into the dev database
./backup.sh --restore dev  [DATE] [--deep]
./backup.sh --restore prod [DATE] [--dry-run]
```

**A snapshot** holds `db.dump` (`pg_dump -Fc` streamed over SSH: no dump is left on the server),
`schema_version` (newest migration in the dump), `storage/` (`shared/storage/`, the Active Storage
Disk service), `public/` (`shared/public/{uploads,system}` if present) and `server/` (`master.key`,
`sidekiq.yml`, `production.key` if any, `.rbenv-vars`: secrets, never commit them). Unchanged
uploads are hard-linked to the previous snapshot. A dump that `pg_restore --list` can't read fails
the run, stays as `.in-progress-<date>/` for a week, and nothing is pruned. Retention: newest 14 +
one per ISO week for 8 weeks before (`AUTOFAUNA_KEEP_DAILY` / `_WEEKLY`). A prod restore first saves
`pre-restore-<timestamp>/` (kept 30 days).

**Settings** come from the environment, else `.env` / `.rbenv-vars` in the repo root (parsed, not
sourced; `.env` has CRLF endings). Server: `AUTOFAUNA_SERVER` (default: the `server` line in
`config/deploy/production.rb`), `AUTOFAUNA_USER` (`deploy`), `AUTOFAUNA_DEPLOY_PATH`
(`/home/deploy/autofauna`). Prod DB: `AUTOFAUNA_PROD_DB` (`autofauna`), `_PROD_DB_USER` (`deploy`),
`_PROD_DB_HOST` (`127.0.0.1`); the password comes from `~/.pgpass` on the server. Dev DB: `.env`'s
`DATABASE`, `DATABASE_USER`, `DATABASE_PASSWORD`. Prod restore service commands:
`AUTOFAUNA_SIDEKIQ_STOP` / `_START` (`sudo systemctl stop|start sidekiq-autofauna`), `AUTOFAUNA_APP_RESTART`
(`touch …/current/tmp/restart.txt`). `AUTOFAUNA_BACKUP_DIR` moves the backups.

**Dev load** (`--sync`, `--restore dev`): dumps the current dev DB to
`~/backups/autofauna/dev-previous/` (undo: `./backup.sh --restore dev dev-previous`), then
`pg_restore --clean --if-exists --no-owner --no-acl --single-transaction` (all or nothing), and resets
`ar_internal_metadata.environment` to `development`. It uses `psql`/`pg_restore` only, no Rails; if
the checkout has newer migrations than the snapshot it says to run `bin/rails db:migrate`.
- **`--sync` skips the dev load (exit 0, logged) when the dev DB has a migration newer than the
  snapshot**, so a migration in progress isn't wiped nightly. `--restore dev` warns and loads anyway.
- **Shallow by default** (database only): uploads render as broken images. `--deep` copies the
  snapshot's `storage/` into local `storage/` (no deletes; production's is ~0.5 GB).
- **Variants do not "just regenerate" after a load.** `track_variants` is on, so the dump carries
  `active_storage_variant_records` rows; Rails serves a tracked variant without rebuilding it, so a
  missing file is a blank image. Any variant that is *tracked* must also be *transferred*.
- **One user's uploads:** with `--deep`, set `AUTOFAUNA_SYNC_USER_EMAIL=<app login email>` to copy
  only uploads attached to that user's projects (`projects.owner_id`; collaborations excluded), plus
  their tracked variants. `backup/user_storage_paths.sql` computes the Disk paths
  (`key[0..1]/key[2..3]/key`) from the freshly loaded dev DB. **A new attachable model must be added
  to that SQL** (today: Plant `custom_image`, PlantPhoto/Location/Tank `picture`) or its uploads never sync.
  An email with no uploads fails loudly.

**Prod restore** (Jef only, never an agent): always `--dry-run` first (lists the upload changes,
table count, and production's vs. the snapshot's schema). The real run asks for `yes`, takes a
`pre-restore-*` snapshot, stops Sidekiq, restores the DB in one transaction (on failure the DB is
untouched and Sidekiq is restarted), copies uploads back (no `--delete`: newer uploads stay),
restarts Passenger and starts Sidekiq. If the deployed code is ahead of the snapshot's schema, run
`cd /home/deploy/autofauna/current && RAILS_ENV=production bin/rails db:migrate` afterwards.

**Schedule:** `backup/autofauna-backup.timer` runs `backup.sh --sync` daily at 03:45 (±30 min,
`Persistent=true`) from the main checkout `~/projects/autofauna`; on failure,
`autofauna-backup-failed.service` runs `backup/notify-failure.sh`, a Windows toast (the desktop is
WSL). Install:

```bash
systemctl --user link ~/projects/autofauna/backup/autofauna-backup.service \
                      ~/projects/autofauna/backup/autofauna-backup.timer \
                      ~/projects/autofauna/backup/autofauna-backup-failed.service
systemctl --user enable --now autofauna-backup.timer
journalctl --user -u autofauna-backup      # logs
```

Don't start `autofauna-backup-failed.service` to test it (real toast); run
`backup/notify-failure.sh autofauna-backup "test"` instead.

**Tests:** `backup/test.sh` runs `backup.sh` against a fake server on this machine (two scratch
Postgres databases + a temp dir; needs `.env`'s dev credentials). It never touches the server,
`~/backups` or the dev database.

## Plant graphics / Active Storage

- Plants have `has_one_attached :custom_image` (see `app/models/concerns/plant_graphics.rb`).
  `display_graphic` returns a resized AS variant when an upload is attached, else the library
  asset-path string, else nil — **a custom upload always wins** over the library `graphic`. Views
  render via `display_graphic` / `has_graphic?` (not the old `graphic_path` / `graphic.present?`).
- Storage is the local Disk service; `storage` is in Capistrano `linked_dirs` so uploads survive
  deploys.
- **Requires libvips >= 8.13 on every box (dev + production).** Rails 8.0.5+ refuses to boot
  with an older libvips while `ruby-vips` is bundled (it needs `Vips.block_untrusted` to fence off
  unfuzzed loaders for user uploads). Ubuntu 22.04 apt ships 8.12, which is too old; 24.04 ships 8.15.

## Dev-environment gotchas

- **Newly-bundled gems require a server (and Sidekiq) restart.** A long-lived `bin/rails server`
  loads its gems once at boot; adding a gem mid-session causes runtime `LoadError` (e.g.
  `image_processing` when generating AS variants, `ruby-vips` in `ActiveStorage::AnalyzeJob`) until
  you restart the server **and** any running Sidekiq worker. ERB/view changes reload without a
  restart; **SASS reloads on refresh too** (Sprockets live-compiles in dev — do not tell the user
  to restart for CSS/SASS). Only gem changes require a restart.
- **`active_storage:install` fails with "Invalid DATABASE provided".** Rails'
  `railties:install:migrations` reads `ENV["DATABASE"]` as a multi-db *config name* (expects
  `primary`), but this app repurposes `DATABASE` as the literal db name (`.env` → `database.yml`).
  The values collide and the task raises. **Workaround:** copy the gem's migration directly —
  `cp "$(bundle show activestorage)/db/migrate/*_create_active_storage_tables.rb" db/migrate/<fresh-timestamp>_create_active_storage_tables.active_storage.rb`,
  then migrate. Same caveat for any `*:install:migrations` task. (`DATABASE=primary` would satisfy
  the task but breaks `database.yml`.)

## Related checklists

The `agent_log/` directory holds standalone reference checklists carried over from earlier work:
`DEPLOYMENT_CHECKLIST.md`, `PRODUCTION_NOTIFICATIONS_CHECKLIST.md`, `SIDEKIQ_DEPLOYMENT_GUIDE.md`,
`SIDEKIQ_SETUP.md`.
