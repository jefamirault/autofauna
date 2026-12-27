# Agent Log

## 2026-12-17 — PR #142 review round 1 (Gemini)

Addressed review of c4d742c: regenerate clears end date; minute-precision period start;
unscheduled status text; sharing toggle survives Turbo cache restore; "Saved" cue on end date;
cross-project test; shared.sass CRLF restored; log rotated.

## 2026-12-26 — Plants UI/UX revamp & auto-tracking plan (Gemini)

Plan for `plants-ui-revamp-and-auto-tracking`:
1. Schema & models: project-level `tracking_mode` (`track_all`, `baseline_rotation`, `manual_select`, `instructions_only`), `tracking_batch_size`, `baseline_waterings_required`, `baseline_refresh_days`; plant-level `tracking_state` (`untracked`, `tracking`, `baselined`), `tracking_started_at`, `baseline_established_at`, `caught_up_on`. Catch-up (`mark_up_to_date!`), baseline calibration from distinct session watering dates, rotation suggestions, bilingual `watering_instruction_text` ("Water 1x/week", "Water every 10 days", "Water every 2-3 weeks"), and notification filtering in `User#plants_needing_water`.
2. Controller & routes: project-scoped catch-up, start/stop tracking (single + bulk), and tracking settings actions; N+1-free session counts; search flags (`is:tracking`, `is:baselined`, `is:untracked`, `is:needs_baseline`).
3. Plants index UI/UX revamp: photo-first Gallery view as default (image + #uid + title, click-to-expand details inline, 1-tap water drop), plus Detailed Cards and List views, density control, and collapsible tracking/catch-up/calibration bar.
4. Standardize similar index pages (Archive, Locations, Plant Groups, Tanks, Recipes, Recipe Sources, Recipe Batches, Sensors, Sensor Types, Zones) with shared toolbar + Grid/List view switcher + unified `.resource-card` system.
5. Bilingual en/es locales, docs updates, and full Minitest + Node JS test coverage.

## 2026-12-26 — PR #153 review round 1 fixes (Gemini)

Addressed all 16 items from Claude's review of `637b2ec`: catch-up resets active tracking sessions; `start_tracking!` is idempotent; `mark_all_plants_up_to_date!` matches banner (`overdue_for_catch_up?`, excludes due-today and snoozed); sitter schedule/shared page respect `effective_last_watering_date` and ignore owner tracking mode; `plants_needing_water` converts `tracking_started_at` to `Time.zone` before casting to date and wakes stalled 0-watering sessions after `max_watering_freq`; `.length` on grouped Locations/PlantGroups counts; wrapping/short status in Cards & List; Ctrl/Cmd-click opens links in Gallery; Turbo Stream refreshes `#plants-tracking-bar`; `enum :tracking_mode, validate: true`; near-week rounding for >= 12-day baseline ranges; fixed label flex specificity, `!` badge circle, expanded Gallery 2-col span, and removed unused `layout_*` locale keys. 526 runs, 0 failures.

## 2026-12-26 — Photo prompts & photo history (Claude)

Plan (prompt for plant photos the way auto-tracking prompts for baselines):
1. `plant_photos` (dated history, optional milestone + notes, `HasPicture`). Before this a new upload
   replaced and purged the old one. Existing `custom_image`s are backfilled as first photos, sharing the blob.
2. Schedule: every `projects.photo_interval_months` (default 6), plus denser checkpoints after a
   milestone (seed, cutting, transplant, repot). `photo_prompts_enabled` turns prompts off per project.
3. UI: prompt in the index tracking bar ("Not now" = 1 week), `is:needs_photo` search flag, Photos strip on
   plant show, add/edit photo form, milestone field on the plant form, settings beside tracking options.
4. en/es, tests, docs, and `PlantPhoto` in the storage sync script. No email/push for photo prompts.

Done as planned. A photo tagged with a seed/cutting/transplant/repot milestone restarts that schedule;
photo prompts are independent of `tracking_mode`. Schema written by hand and checked against the
migration in the test DB. Migrated in dev; production migrates on deploy (20261226000002).

## 2026-12-07 — Issue #126: backups, scheduled sync, restore to prod (Ops)

Built the `live-data` standard (recipe C, modeled on ncnahub's `backup.sh`). New: `backup.sh`
(snapshot / `--list` / `--check` / `--sync [--deep]` / `--restore dev|prod`), `backup/` (daily timer
+ service + OnFailure toast, `notify-failure.sh`, `user_storage_paths.sql`, `test.sh`). Removed
`util/clone_production_db_to_local.sh` and `util/list_user_storage_paths.rb` (folded into
`--sync`; the per-user upload list is now SQL so no `rails runner` is needed). `pg_dump` streams
over SSH, so nothing piles up in the server's `db_backups/`. Dev loads are one transaction, save the
old dev DB to `dev-previous/`, and `--sync` skips (exit 0) when dev's schema is ahead.
Gotcha found: `pg_restore --list | grep -q` under `pipefail` fails on large dumps (SIGPIPE).
Verified: `backup/test.sh` (63 checks); the July prod dump loaded into a scratch "prod" DB → backup
→ `--sync` correctly skipped the real dev DB (dev at 20261025 > 20260730) → `--restore dev --deep`
with a user email into a scratch dev DB (data identical, 149 uploads) → damaged + restored the
scratch prod (pre-restore snapshot taken, services called in order); round trip of the real dev DB
(36 tables, checksums identical). `bin/rails test` green. Nothing was run against production.
Pending Jef (PR body): first real backup, prod dry run, enable the timer, delete server `db_backups/`,
confirm the Sidekiq unit name / sudo.

## 2026-12-26 — PR #134: merge main, cover photo history (Claude)

Merged main into `ops/126-backups`. `backup/user_storage_paths.sql` now lists `PlantPhoto` uploads for a
per-user `--deep` load. It checks for `plant_photos` first, because snapshots taken before that migration
don't have the table and the query would fail. Tests in `backup/test.sh` cover both cases.

## 2026-12-07 — Issue #129: 42 missing Spanish locale keys (a11y-l10n)

Flatten-and-diff of `en.yml`/`es.yml` found 42 en-only keys (`plants.index` card-fields menu +
`needs_water`, `plants.bulk` toolbar/flash messages, `plant_groups` default name + selection
flashes). Added Latin-American-neutral translations to `es.yml` in en.yml order; interpolation
variables match on every shared key. Now no en-only keys. Left alone: es-only `plants.index.overdue`
/`needs_water_today` (unused) and `date.*` (Spanish date formats). PR #128 adds en-only
`plants.index.fields_compact_note`, still needing Spanish. `bin/rails test`: 439 runs, green.

## 2026-12-26 — Merge PR #131 (Spanish keys) (Claude)

Kept both sides of the `es.yml` conflict, minus the `layout_*` keys that #153 removed as unused.

## 2026-12-27 — Unknown `?locale=` no longer returns a 500 (Claude)

Bots sending junk in `?locale=` raised `I18n::InvalidLocale` in `switch_locale`. An unsupported value
in the param or the `locale` cookie is now ignored (remembered language, else the default) and never
saved to the cookie. Tests in `test/controllers/locale_switching_test.rb`.
