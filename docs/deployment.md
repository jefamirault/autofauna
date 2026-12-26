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

## Cloning production data locally

`util/clone_production_db_to_local.sh` (env vars `AUTOFAUNA_SERVER`, `AUTOFAUNA_USER` — from the
shell env or `.rbenv-vars`, which the script loads via `eval "$(rbenv vars)"`; pass `-s` to also
boot the dev server) dumps + restores the production DB. Paths are derived from the script's
location, so it works from any checkout path.

- Uploads use the **Disk** service rooted at `Rails.root.join("storage")` (a Capistrano
  `linked_dir` → `shared/storage/` on prod). The DB clone copies `active_storage_blobs` rows (with
  keys) but **not** the files; pass `--storage` to also rsync `shared/storage/` → local `storage/`.
- **Active Storage files are NOT synced by default** — without `--storage`, cloned records render
  broken images locally.
- **Variants do not "just regenerate" after a clone.** `track_variants` is on, so the dump carries
  `active_storage_variant_records` rows from production; Rails treats a tracked variant as already
  processed and serves a URL to a file that was never synced (blank image) instead of rebuilding it.
  Any variant that is *tracked* must also be *transferred* — or its record deleted so Rails rebuilds.
- **Targeted image sync (bandwidth saver):** with `--storage`, set
  `AUTOFAUNA_SYNC_USER_EMAIL=<email>` (the **app login** email) to sync only that user's images. The
  script runs `util/list_user_storage_paths.rb` against the restored local DB to compute Disk paths
  (`key[0..1]/key[2..3]/key`) and passes them to `rsync --files-from`. Unset → full sync.
  - It covers **every attachable model** scoped to the user's projects — `Plant#custom_image`
    (PlantGraphics), `PlantPhoto#picture` and `Location#picture` / `Tank#picture` (HasPicture) — **plus tracked variants**.
    A new attachable model must be added to `record_scopes` in that script or its uploads will
    silently never sync.
  - Scoping is `user.projects` (`owner_id`), so records in projects you only *collaborate* on are
    excluded.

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
