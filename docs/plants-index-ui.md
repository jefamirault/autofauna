# Plants Index UI & Group Watering

The plants index (`/plants`, the app root) is the main page and the most client-side-heavy
surface in the app. This doc covers its rendering model, the Stimulus coordination, plant
groups / bulk watering, and the many Turbo/Rails gotchas that live here.

> **Invariants that also live in the root `CLAUDE.md`** (repeated here for context):
> triple-rendered cards require `replace_all` (not `replace`); `button_to` inside
> `turbo-frame#plants-results` must NOT get `data: { turbo_frame: "_top" }`; navigating links
> DO need `_top`; `Plant has_many :waterings` has a default order scope (use `reorder`);
> watering `after_save_commit` may not have committed when a stream renders.

## Rendering model

- **Display modes:** Watering (flat list by urgency), Location (grouped), Recipe (grouped) —
  all rendered **server-side**, toggled client-side.
- **Triple-rendered cards:** every plant card is rendered 3× (once per display mode); only one
  mode is visible at a time (CSS `display: none`). All three share the same `dom_id`. Turbo
  Stream actions must therefore use `replace_all` (CSS selector via `targets:`), not `replace`
  (single id via `target:`), or only the first DOM instance updates.
- **Query language (#102):** the header search box holds the whole search — text, filters,
  view — as one Scryfall-style string, evaluated **client-side** (see "Search query" below).
  The server renders every non-archived plant (snoozed included) and never filters.
- **Pagination:** client-side, fixed 50 per page; a "Load More..." button reveals the next 50
  without hiding earlier cards (watering mode only). A "Back to Top" button below the results
  (all display modes) appears when `<main>` overflows and smooth-scrolls it to 0.
- **Search:** filters as you type (no server round trip), with a clear button; `/` focuses it.

## Search query (`app/javascript/plant_search.js`)

The search string is the **source of truth**; `?search=<query>` in the URL (replaceState) and a
saved search's `query_term` are just that string. Keys: bare words (name / `#uid` / location),
`n:`, `loc:`/`l:`/`location:` (`=` exact, `none`), `recipe:`/`r:` (any of the plant's
`recipes`, not just the primary), `g:`/`group:`, `pot:`, `uid:` (comparisons), `is:`/`has:`/
`status:` flags (`due`, `scheduled`, `watered`, `snoozed`, `has:location`…), `order:`/`sort:`
(display mode), `include:snoozed`; plus `-negation`, `or`, `( )`. The reference table is
`plants/_search_help.html.erb` — **keep it in sync with the keys**.

- **UI controls only edit the string.** Location/recipe buttons toggle a top-level
  `(loc=a or loc=b)` clause (`toggleFacet`); sort buttons set `order:`; "Hide watered plants" ⇄
  `is:due`; the snoozed link ⇄ `include:snoozed`; the card 📍 line ⇄ `selectOnly`. Button
  active state is *derived* from the parsed query, so a typed `loc:bed` lights up "Bedroom".
  Clauses joined by `or` or negated aren't touched by the buttons.
- **Snoozed plants are hidden unless the query names them** (`is:snoozed` / `include:snoozed`).
- **Button counts** = plants the button would match given the rest of the query (its own facet
  removed); button *order* uses the static server counts so it doesn't jump while typing.
- **Search records** come from `data-*` on each card (`PlantsHelper#search_data_attributes`);
  a new searchable field needs an attribute there + a key in `plant_search.js` + a help row.
- **Quick water under a filter:** after a Turbo Stream card replace, already-visible plants stay
  visible (`keepVisible`) even if they no longer match (e.g. `is:due`), so "Watered!" shows.
- **Legacy URLs** (`q[name_or_location_name_cont]`, `locations[]`, `recipes[]`, `display`,
  `hide_scheduled`, `show_snoozed`) are converted server-side by `PlantSearchQuery.from_params`;
  the server also reads `order:` from the string (`PlantSearchQuery.display_mode`) for the
  first render. Bulk actions carry `search` through their redirect.
- Engine tests are plain Node (no JS test runner in the app):
  `node test/javascript/plant_search_test.mjs`.

## Plant cards (`_plant_row.html.erb`)

Near-white cards on a **"moisture bloom"**: the urgency tint (blue `normal` / green `scheduled` /
amber `needs_water`) soaks in from the saturated `border-left` **status spine** and fades across
the card, so status reads at the left edge while text sits on near-white. **Left = status, right =
the full-height water button.** All hue-derived surfaces (spine, bloom, gauge, accession chip,
water column) come from CSS custom properties `--hue` / `--hue-ink` / `--hue-soft` / `--hue-wash`
set per urgency class on `.plant-card` — restyle states by overriding the vars, not per-element
rules. (The right-edge water column applies below 1200px; in grid modes and on mobile the water
button is a bottom row — see Responsive layout.) During a quick-water submit, `.plant-card:has(.plant-card-water-wrap form[aria-busy])`
flips the vars to blue for optimistic "card drinks" feedback. `plant.snoozed?` adds a `snoozed`
class → `filter: saturate(.35)` mutes the whole card. Structure:
`.plant-card-graphic-col` (photo) | `.plant-card-body` (wraps `.plant-card-name` over
`.plant-card-details`) | `.plant-card-water-wrap`.

- The title splits `plant.uid` into a `.plant-card-accession` nursery-tag chip ("#90", mono with
  hairline hue border) + `.plant-card-common-name` (rendered separately, **not** via `plant.label`).
- `.plant-card-details` holds the semibold watering-countdown line, the **watering-window gauge**,
  and `.plant-card-meta` (attribute lines in a **single-column** grid — each show/hide-able and
  drag-reorderable via the card-fields menu). Meta lines are `grid: 1.5em 1fr` with the emoji in
  `<span class="mi">` and the value in `<span class="mv">` so values align vertically.

### Watering-window gauge (`.plant-card-gauge`)
A 5px track under the countdown showing where the plant sits in its schedule: track = last
watering → max due date (or → today when overdue), translucent band = the min→max watering
window, fill = elapsed time. Overdue fills overshoot the band, showing *how late* visually.
Percentages come from `PlantsHelper#watering_gauge_style` as inline `--window-start` /
`--window-end` / `--fill` custom properties (nil → no gauge: unscheduled, never watered, or
snoozed). **Coupling:** the gauge belongs to the "Next watering" line in the card-fields menu —
`card_fields_controller#_applyStyles` hides `.plant-card-gauge` whenever `plant-card-watering`
is hidden; keep that rule if the gauge ever moves.

### Responsive layout
- `.plant-cards` is single-column by default, 2-col ≥1200px, 3-col ≥1550px, 4-col ≥1900px (cards
  are narrow since attributes are single-column). In grid modes (≥1200px) the card becomes an
  internal CSS grid (`min-height: 19rem`; 17.5rem at 4-up): columns `[select] [photo] [text]`,
  rows `1fr auto`. The photo track is sized to **min-height × 3/4** (14.25rem; 13.125rem at
  4-up) with zero inset, so a portrait 4:3 image fills the full card height as an edge-to-edge
  plate (other ratios letterbox via `object-fit: contain`); it spans both rows while the water
  button leaves the right edge and becomes a horizontal bottom row of the text column (dashed
  divider on top, like the mobile stacked layout). If you change grid-mode `min-height`, change
  the photo track with it. Below 1200px the base flex layout keeps the classic right-edge
  full-height water column.
- At **≤600px** (the site mobile breakpoint) the card stacks into four full-width rows — title /
  full-width photo hero / details box / water button — via `.plant-card-body { display: contents }`
  (lifts the title out of the middle column) + flex `order`. The photo goes `height:auto`
  full-width (`max-height:70vh`); title/details/button font sizes scale up to match.
- **Mobile layout toggles** — superseded by the **unified view & density switcher**
  (`.card-layout-toggles`, visible on all viewports; `card_layout_controller`):
  - **Gallery (default, `html.plant-view-gallery`):** dense photo-first tile grid showing image +
    `#uid` + title + subtle corner status/tracking badge + 1-tap water droplet. Clicking a tile
    expands full details inline (`plant_card_controller`, `.is-expanded`) without stretching row
    siblings (`align-items: start`).
  - **Cards (`html.plant-view-cards`):** full-detail split cards visible at a glance.
  - **List (`html.plant-view-list`):** compact single-line rows (thumbnail, `#uid` + name,
    watering status/instruction, location, 1-tap water button) with click-to-expand drawer.
  - **Density (`html.plant-density-compact` / `plant-density-comfortable`):** controls grid tile
    density in Gallery and Cards modes.
  - Preferences persist in `localStorage` (`plant-index-view`, `plant-index-density`) and are
    stamped on `<html>` in `<head>` to prevent FOUC and survive Turbo Frame reloads.

## Auto-tracking, catch-up & baseline calibration

Projects choose a `tracking_mode` (`track_all`, `baseline_rotation`, `manual_select`,
`instructions_only`) along with `tracking_batch_size` (default 5), `baseline_waterings_required`
(default 3), and `baseline_refresh_days` (default 90). Plants track `tracking_state`
(`untracked`, `tracking`, `baselined`), `tracking_started_at`, `baseline_established_at`, and
`caught_up_on`.

- **Catch-up (`caught_up_on`):** `Plant#mark_up_to_date!` and `Project#mark_all_plants_up_to_date!`
  clear overdue status without inventing fake `Watering` rows. `effective_last_watering_date`
  uses `[date_last_watering, caught_up_on].compact.max`; any subsequent real watering supersedes
  and clears `caught_up_on`.
- **Baseline calibration:** when a plant is `tracking?`, distinct watering dates with
  `watered_at >= tracking_started_at.beginning_of_minute` count toward `baseline_waterings_required`.
  On completion (`Plant#evaluate_tracking_progress!`, called from `Watering#update_last_watering`),
  `min_watering_freq`/`max_watering_freq` are set from the session intervals (ignoring older gaps)
  and the plant transitions to `:baselined`.
- **Simple care instructions:** non-actively-tracked plants (`!Plant#actively_tracked?`) display
  bilingual `Plant#watering_instruction_text` ("Water 1x/week", "Water every 10 days", "Water
  every 2-3 weeks") instead of overdue countdowns and are excluded from `User#plants_needing_water`.
- **Search flags:** `is:tracking`, `is:baselined`, `is:untracked`, `is:needs_baseline`.
- **Standardized index pages:** Archive, Locations, Plant Groups, Tanks, Recipes, Recipe Sources,
  Recipe Batches, Sensors, Sensor Types, and Zones share `shared/_index_toolbar.html.erb`,
  `index_view_controller.js` (Grid/List toggle), and `.resource-cards.is-grid` / `.is-list`.

## Photo prompts & photo history

Each plant keeps dated `PlantPhoto`s (`plant_photos`, optional `milestone` + notes, `HasPicture`);
`Plant#custom_image` is still the image shown on cards, usually sharing a blob with one of them.
Schedule logic lives in `app/models/concerns/photo_schedule.rb`.

- **When a plant is due:** never photographed, `projects.photo_interval_months` (default 6) since
  `date_last_photo`, or a missed checkpoint in `MILESTONE_CHECKPOINTS` (seed, cutting, transplant,
  repot: weekly at first, then sparser). One photo clears every checkpoint already passed; one taken
  up to 3 days early counts. A photo tagged with one of those milestones restarts the schedule.
- **Prompt:** `plants/_photo_prompt` inside the tracking bar (editors only, first 6 plants), backed by
  `@photo_due_plants` in `load_tracking_bar_state`; search flag `is:needs_photo`. "Not now" sets
  `photo_snoozed_until` a week out. Independent of `tracking_mode`; `photo_prompts_enabled` turns it off.
  Photo prompts are not sent by email or push.
- **Replacing the main image must not lose history:** change it with `Plant#use_photo_as_main!`, which
  first records the current upload. Delete photos with `Plant#remove_photo!`, which also fixes the
  displayed image.

### Quick water
Water button is a `button_to` (POST) creating a watering inline via Turbo Stream. Card updates
to "Watered!" + edit link (full-column `link_to`). Uses `aria-busy` CSS for optimistic feedback.
The `<form>` has `padding: 0` and the `<button>` inside carries the padding so the whole column
is clickable. `.plant-card-water-col` has `min-width: 6rem` to prevent width changes when content
swaps between states.

## Header (collapsible search panel)

`header_extra` renders a `display:contents` wrapper
(`data-controller="location-filter filter-collapse"`) holding:
- `.header-top-row` (flex/wrap) = `#headerSearch` (search form) + `.saved-searches-row`;
- `.header-collapse-panel` > `.header-collapse-inner` = the location/recipe filter buttons
  (`.filter-row-content`) + `.sort-toggle-row` (sort/display-mode buttons + the **"Hide watered
  plants" checkbox**, `name=hide_scheduled`, linked to the search form via `form="plantSearchForm"`);
- a floating rectangular `.filter-collapse-btn` handle straddling the header's bottom edge.

Panel is **collapsed by default** (`filter_collapse_controller`).

**Saved searches hide with the panel:** `.saved-searches-row` (chips + "name this search" save
form) is `display:none` while collapsed, shown only when expanded
(`header:has(.filter-collapse-btn[aria-expanded="true"]) .saved-searches-row`) at all widths, so
chips don't wrap and clutter the minimized header. The hide targets the **row**, not the children,
because the save form's visibility is set via a JS-managed **inline** `style.display`
(`location_filter#updateSaveFormVisibility`) that would override a selector-based rule on the form
itself; a `display:none` ancestor hides the subtree regardless.

## Counts toolbar

`.plants-toolbar` sits at the **top of the results frame** (NOT the header). Shows "Showing N
Plants" + a " - Show All" link (= `clearSearch`; rendered when a search/filter/non-default-display/
hide-scheduled is active) via `location_filter#updateResultsCount`. In multi-select mode it reads
"Selected X out of N plants". The "☑ Select" button is left-aligned here, right after the counts.
N is the client-side filtered/visible count.

## Multi-select / bulk actions

The "☑ Select" toggle (`plant_select_controller#toggleMode`) reveals per-card checkboxes + a
bulk-action bar (Water selected / Create group / Add to group / Set location / Archive). In
selection mode the **whole card toggles selection** (`plant_select#cardClick`) **except** the
watering column (`.plant-card-water-wrap`) and the checkbox; plant-show and location links are
disabled via `.selection-mode { pointer-events: none }` so their clicks fall through to the card.
Selection is keyed by plant id and synced across the triple-rendered cards.

In location/recipe display modes, each group header carries a **"Select all" chip** on its right
edge (`plant_select#selectGroup`, `stopPropagation` so it doesn't toggle collapse) that enters
selection mode and toggle-selects that group's visible cards — this replaced the per-location
"💧 Water all" button. The chip is **stateful**: `_refreshGroupButtons()` (called from
`_updateCount`) flips it to "✓ Selected" (`.active` + `aria-pressed`) whenever every visible plant
in its group is selected, reverting live as cards toggle. Its colors derive from the group's color
via inline `--group-color` / `--group-color-soft` / `--group-color-tint` custom properties on the
`<h3>`; the active fill is the tint (ink stays `$blue` — free-form group colors can be too light
to read as ink). At ≤600px the header flex-wraps: count hugs the name, chip owns the right edge.

The per-card checkbox (`label.plant-card-select`) is **hidden by default via an inline
`style="display: none;"`** (NOT a CSS class or the `hidden` attribute), toggled by
`_showCheckboxes`. See the "inline style vs stale CSS" gotcha below. Every selection/mode change
calls `_refreshCount()` → the sibling `location_filter#updateResultsCount`.

## Card fields menu (⚙️)

A cog button floating in the **header's bottom-right corner** (`.card-fields-menu` in
`header_extra`, positioned `absolute` relative to `<header>`; `card_fields_controller`) opens a
two-column dropdown: a **draggable example card preview** (left) + a **show/hide checklist**
(right). Users toggle which attribute lines appear and drag preview rows to reorder. Both prefs
persist per-device in localStorage (`plant-card-hidden-lines`, `plant-card-line-order`) and apply
to every real card via a single injected `<style id="plant-card-line-toggles">` in `<head>`
(`display:none !important` + grid `order` rules), so they survive display-mode switches,
pagination, and Turbo Stream replaces. "Next watering" is a fixed headline (not reorderable); the
6 `.plant-card-meta` fields are. Since it lives outside `turbo-frame#plants-results`, the
controller doesn't re-init on search.

## Plant Groups & Group Watering

Plants can be watered one-at-a-time or in bulk. Bulk watering reuses **`Plant#quick_water!(at:)`**
— the carry-forward logic (copies the last watering's volume/units/notes/recipe/batch/tds),
extracted from `PlantsController#quick_water` so single and group watering share it.

**Two grouping mechanisms (both supported):**
- **Locations as implicit groups** — `Location#water_all!` waters every non-archived plant in the
  location; reachable from the location show page ("Water all" + "Create a group from these
  plants"). On the plants index, location **and** recipe group headers instead carry a stateful
  "Select all" chip (`plant_select#selectGroup`, gated by `can_edit?`): it enters selection
  mode if needed and toggle-selects the group's visible (non-`data-filter-hidden`) cards — bulk
  "Water selected" is the index's water-all pathway. See the multi-select section for chip
  state/styling details.
- **`PlantGroup` model** — custom, possibly cross-location collections. `PlantGroupsController` is
  standard CRUD (auth checklist like LocationsController) + `member post :water` (`water_all!`) +
  `collection post :seed_from_location`. `PlantGroup#apply_schedule_to_members!` pushes the group's
  min/max freq onto members (opt-in `apply_schedule` checkbox). Reachable via a "👪 Groups" nav item.

**Turbo Stream DRY:** `plants/_watered_streams.turbo_stream.erb` (locals `plant`, `watering`)
holds the `replace_all "##{dom_id(plant)}"` (triple-rendered cards) + `replace dom_id(plant, :show)`
pair. `quick_water`, `plant_groups/water`, and `locations/water_all` all render it (the bulk ones
loop over `@watered`).

**Plant form:** group membership is a checkbox block (`plant[plant_group_ids][]` with a leading
hidden blank to allow clearing); `PlantsController#assign_plant_groups` filters ids to
`current_project.plant_groups` (prevents IDOR), mirroring `assign_plant_recipes`.

**Deferred (Phase B):** a dedicated "Groups" *display mode* on the index was NOT built — a plant
in multiple groups would render duplicate cards with the same `dom_id` in one visible container,
breaking `location_filter_controller.js` pagination/count logic. Manual-group watering is reached
via the group show page. Also future: a 0/1/2 per-plant/per-group tracking-level continuum
(default on Project, override on plant/group).

## Turbo / Rails gotchas specific to this page

- **`plants/_plant.html.erb` reads the `@plant` ivar, not a `plant` local** (unlike
  `_plant_row.html.erb`). `render @plant` only works when `@plant` is set. Bulk watering has no
  `@plant`, so `_watered_streams.turbo_stream.erb` sets `@plant = plant` before the show-view
  `replace`. Any new context rendering the `_plant` show partial must set `@plant`.
- **Nested route param names:** routes nested in `resources :plants do` (`get 'water'`,
  `post 'quick_water'`) use `params[:plant_id]`, not `params[:id]`. `set_plant` uses `params[:id]`,
  so these actions find the plant manually via `current_project.plants.find(params[:plant_id])`.
- **`button_to` inside `turbo-frame#plants-results`** returns streams fine — do NOT add
  `_top` (breaks the stream into a page navigation, reverting the update). Links that navigate
  away DO need `data: { turbo_frame: "_top" }` or they show "Content Missing".
- **`display:contents` header wrapper — keep its HTML perfectly balanced.** A stray/mismatched
  tag inside the `<div style="display:contents" data-controller="location-filter filter-collapse">`
  makes the browser close the wrapper early and **hoist trailing elements out of it** — they fall
  outside the controllers' scope and their Stimulus actions silently never bind (symptom: clicking
  does nothing, `aria-expanded` never flips, though the controller is connected). `display:contents`
  doesn't change the DOM tree, so `btn.closest('[data-controller]')` still reveals the real parent
  — use it to debug. Verify `<div>`/`</div>` balance **per block**, not just file-wide.
- **`aria-busy` loading state:** setting `aria-busy="true"` on `turbo-frame#plants-results`
  (manually before `requestSubmit`, then Turbo-managed) dims `.plant-cards` and
  `.pagination-controls`. `_resetInstantly()` on `location_filter_controller` does the immediate
  client-side reset (clear inputs, deactivate filters, remove clear-search links) before the
  server round-trip.
- **Default-hide with inline `style="display:none"`, not a class or `hidden`, when stale compiled
  CSS is a risk.** The multi-select checkbox uses inline style. A `.plant-card-select{display:none}`
  rule and the `hidden` attribute both failed in dev because the running server served a **stale
  compiled stylesheet** with `.plant-card-select{display:flex}`. Inline style (specificity 1,0,0)
  beats any selector-based author rule and lives in fresh server-rendered ERB (no Sprockets
  recompile). **General lesson:** if a `display`/visibility change "isn't taking effect" in dev,
  suspect stale assets. (Note: SASS *does* reload on refresh — see `docs/deployment.md`; the stale
  case here was a compiled artifact, not a live SASS edit.)
- **N+1:** use `.includes(:location, :recipe, :last_watering)` on the Ransack result.
- **Plant model N+1 risks:** `first_watering`, `last_fertilized`, `suggested_watering_unit`,
  `calculate_watering_frequency` each load the `waterings` collection. `last_watering` uses
  `belongs_to :last_watering` (eager-loadable) with a `waterings.last` fallback. `graphic_path`
  calls `available_graphics` which does an unmemoized `Dir.glob` every call.
- **`params[:q]` with Ransack:** use `params[:q]&.to_unsafe_h` when passing search params to URL
  helpers.
- **`prompt:` vs `include_blank:`** on `collection_select`: `prompt:` shows only when value is nil;
  `include_blank:` always shows (use for "None" on edit forms).

## Coordinating Stimulus controllers

`location_filter_controller.js` handles filtering, pagination, display-mode switching, and the
counts line. It runs as **two coordinating instances** — see
`app/javascript/controllers/CLAUDE.md` for the dual-instance mechanics and the other index
controllers (`filter_collapse`, `card_fields`, `plant_select`).
