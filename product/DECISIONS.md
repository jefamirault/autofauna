# Decisions

Top-level calls, newest first. One line each: date, the call, the issue, why.
The PM appends these; Jef can edit or reverse any of them (add a new line, don't delete).

- 2026-12-13: Make "a record only references records in its own project" (and create-through-the-project) a CLAUDE.md multi-tenant invariant, landing with #141 (#140). Why: stops future work reintroducing the cross-project bug.
- 2026-12-13: File and fix cross-project record creation in 8 controllers now, ahead of the #105 work (#140, engineer). Why: live security bug breaking the multi-tenant invariant; the sensor-onboarding screen depends on it.
- 2026-12-13: Started agents on PR rebases (engineer), Sidekiq restart on deploy (#137, ops) and the New User Setup spec (#105, ux-designer). Why: Jef approved today's tasks; onboarding had no work under it.
- 2026-12-13: #102 is closed by Jef by hand. Why: already decided done on 2026-12-07 (a409e78).
- 2026-12-13: No off-site backup copy for now; backups stay on Jef's desktop (#134). Why: Jef's call; revisit with the 24.04 server move.
- 2026-12-13: Accept all 9 store-plan recommendations for a beta; store work starts after the device API v1 spec (#133) lands (#130, #132). Why: the kit needs a stable API to ship against.
- 2026-12-13: Merged and deployed the Ruby 3.4.12 / Rails 8.0.5.2 upgrade (#135, #136), with libvips 8.18.8 built from source on the 22.04 server. Why: production ran Rails 8.0.1 with 154 open Dependabot alerts (6 critical).
- 2026-12-07: Started agents on #126 (ops), #116 (iot-architect), #129 (a11y-l10n) and a store plan (#130). Why: Jef approved today's tasks; store goal had no work under it.
- 2026-12-07: #102 is done, delivered by a409e78 (#102). Why: Jef confirmed the scryfall-style search covers it.
- 2026-12-07: Push care-due-api and plant-card-columns and open PRs (#127, #128). Why: the work existed only on one machine.
- 2026-12-07: Adopt role:*, horizon:* and needs-decision labels and label all open issues. Why: GitHub labels are the agents' work queue.
- 2026-12-07: Set up product/ with five goals (reliability, IoT platform, daily care loop, onboarding, sensor-kit store) and five roles (engineer, ops, iot-architect, ux-designer, a11y-l10n). Why: give agents a charter and a queue tied to long-term goals.
- 2026-12-07: Primary audience is IoT/greenhouse growers. Why: Jef's call; sets priority over general houseplant users.
- 2026-12-07: The Android PWA wrapper (autofauna-twa) is in scope. Why: it exists and has been neglected.
