# Spec: New User Setup (#105)

**Status: proposed.** Nothing here is built. Jef accepts it by changing this line to `accepted`.

**Issue:** [#105 New User Setup](https://github.com/jefamirault/autofauna/issues/105) ·
**Goal served:** New-user onboarding: "a stranger signs up and gets value without help", measured by
a new account reaching its **first watering** and its **first sensor reading** (`product/VISION.md`).
**Related:** sensor API today [`docs/api-sensors.md`](../api-sensors.md) · device API v1 spec
(#116, PR #133, branch `iot-architect/116-device-api-v1-spec`) · onboarding wizard
[`docs/feature-flags.md`](../feature-flags.md).

The issue body is two lines: "What would you like to track? Watering: amount? fertilizer? water
parameters?" and "Add your first plant!". The first half already exists (the onboarding wizard,
plus feature flags that switch on at first use). This spec covers what's missing: getting a stranger
from sign-up to a logged watering without leaving the setup flow, and giving the IoT grower (the
primary audience, DECISIONS 2026-12-07) a guided path to a first sensor reading. Today that path
does not exist in the UI at all.

---

## 1. What a new user sees today

Walked from the code on `main` at 3f4faa8. Line numbers are approximate.

### 1.1 Arriving and signing up

| Step | Where | What happens |
|---|---|---|
| Open the site signed out | `root "plants#index"` → `authenticate` | Redirect to **Log in** (`sessions/new`). The heading is "Welcome", then email/password, Google, "Try without signing up", and a small "Sign up" link. Nothing says what Autofauna is. |
| Sign up | `registrations/new` | Email, password, confirmation, Google. **No guest button** (it's only on the log-in page). Placeholders `"e.g. janedoe@gmail.com"` and `"6 characters minimum"` are hard-coded English on both pages. |
| Submit | `RegistrationsController#create` | `User` `after_create :create_default_project` makes a project called **"My Plants"** (hard-coded English, `user.rb:150`, also `application_controller.rb:148`). Redirect to `/plants` → `require_onboarding` → `/onboarding`. |
| Google, new user | `GoogleAuthController#callback` case 4 | Same as above. |
| Guest | `GuestsController#create` | Same, as a `guest: true` user. The guest banner offers conversion later. |

### 1.2 The onboarding wizard (`/onboarding`)

`onboarding/show.html.erb` + `onboarding_controller.js`, one form submitted at the end.

1. **"Which of these do you have?"**: plants (checked, and **ignored by the server**) / aquarium.
2. **"How do you water your plants?"**: tap / fertilizer / distilled-RO.
   2b. **"Which fertilizers do you use?"** (only if fertilizer): 8 brand checkboxes, the first two
   **pre-checked** (Miracle-Gro, General Hydroponics), plus free-text "Other".
3. **"You're ready to go! 🎉"**: "Add a plant" / "Add a tank" (aquarium only) / "Skip for now".

"Add a plant" saves the flags and redirects to `new_plant_path` with the flash "You're all set!".

**Where it falls short:**

- **Sensors are never mentioned.** The wizard asks nothing about sensors, so the primary audience is
  never pointed at the thing that sets the product apart.
- **The "ready to go" step is premature.** It celebrates before the user has added anything.
- **Pre-checked brands** create two sources and two recipes the user may not own. Unchecking them
  is easy to miss on a phone.
- **Accessibility:** step changes don't move focus (a screen reader stays on the old, now hidden,
  Next button). The "1 / 3" progress isn't announced (no `aria-live`), and isn't labelled
  ("Step 1 of 3"). Each step's checkboxes have no `fieldset`/`legend`, so the question isn't read
  with the options. The emoji at the start of every label are read aloud ("potted plant I have
  plants"). The "✕" remove button has `aria-label="Remove"` in English only.

### 1.3 First plant (`/plants/new`)

The full plant form: Basics (name, container), Where (location, groups), Care (frequency), Photo,
Recipes. For a first plant that is a long screen on a phone.

- **Nothing is required.** `Plant` validates only `uid` uniqueness, so a blank plant can be saved.
- **Watering frequency is optional and in English only:** `'⏳ Watering Frequency'`, `"Every"`,
  `"days"`, `"👪 Groups"`, `"🧪 Recipes"` and its hint, `"🗄️ Archived?"`, the `"e.g. Pothos"` /
  `"e.g. Clay pot"` placeholders, the `"N errors prohibited…"` heading, and the page title `New Plant`
  (`plants/_form.html.erb`, `plants/new.html.erb`).
- **No location yet.** A new project has no zones or locations, so the location picker shows only
  "None". That's fine (`Plant belongs_to :location, optional: true`), but nothing explains that
  locations exist or why to use them.

On save the user lands on the plant show page. With no frequency set, it shows a link
"⏳ Set watering frequency" (hard-coded English, `plants/_plant.html.erb`) and the water-drop button.

### 1.4 First watering

**This part already works.** The water drop on the plant show page (`plants#quick_water`) or the
card on the index (`waterings#create`) logs a watering in one tap. The gap is that nobody tells the
user to tap it, or that it starts the watering schedule.

If the user chose "Skip for now" instead, they land on **`/plants` with zero plants**. The index
has **no empty state**: the search bar and display-mode controls render over three empty
containers (`plants/index.html.erb`). The only way forward is the sidebar's "✏️ New Plant" sub-link.

### 1.5 First sensor reading: currently not reachable without Jef

The path a stranger would need, and where each step breaks:

| # | Needed | Today | Stuck? |
|---|---|---|---|
| 1 | Find Sensors | The Sensors nav item and Project settings are shown only when `advanced_mode?` (`layouts/application.html.erb:72,158`). **No UI sets `advanced_mode`**: it's a DB column with no form. | **Blocked.** |
| 2 | A sensor type | `Sensor belongs_to :sensor_type` (required). A new project has none, so the sensor form's type select is empty and the user has to find `/sensor_types` and fill out 9 spec fields. | Stuck |
| 3 | A zone | `Sensor belongs_to :zone` (required), entered as a **raw `number_field :zone_id`**. A new project has no zones. | Stuck |
| 4 | An API key | `projects.api_key` is `nil` by default. The only way to set one is to **type your own** into a text field on the Project edit page (advanced mode only). | Stuck |
| 5 | IDs for firmware | `/transmit` needs `project_id` and `sensor_id`. Neither is shown anywhere: the user has to read them from URLs. | Stuck |
| 6 | Know it worked | `/transmit` returns HTML 200 for success, a wrong key ("Hello Arduino!") and a missing sensor ("Malformed Request") alike. The sensor page has no "waiting for data" state. | Stuck |
| 7 | Read the docs | `docs/api-sensors.md` lives in the repo. Nothing in the app links to it. | Stuck |

Display problems once readings arrive: the sensor page hard-codes `°F` and the labels "Name",
"Zone", "Temperature" etc. in English, and `hygro_sensor_readings.temperature` / `humidity` are
`integer` columns (decimals are truncated).

### 1.6 Security finding found during the walk (fix before building §3)

`SensorsController#create`, `ZonesController#create` and `SensorTypesController#create` build with
`Model.new(params)` and **permit `:project_id` from the form** (a hidden field). A signed-in editor
of any project can POST another project's id and create records in it. `sensor[zone_id]` and
`sensor[sensor_type_id]` are not checked against the project either. This breaks the multi-tenant
invariant in `CLAUDE.md` ("Mass-assignment of associations must filter to the project"). The
guided sensor screen below creates sensors, zones and types, so it **depends on this fix** (issue
draft A).

---

## 2. Proposed flow

### 2.1 Principles for this flow

- **Two milestones, both measured:** first watering (every user) and first sensor reading (anyone
  who says they have or want sensors). Setup is "done" when the milestones that apply are reached,
  not when the wizard is closed.
- **Do the thing inside setup, don't describe it.** The first plant and first watering happen in the
  wizard, on the real water-drop control, so the user learns the main gesture by using it.
- **Never a dead end.** Every step can be skipped, and every skipped milestone reappears as an item
  in a **Getting started** checklist on the plants index until it's done or dismissed.
- **Ask less.** Nothing pre-checked that creates data. Defaults that need no answer.
- **No new stack.** Server-rendered steps, one Stimulus controller (the existing
  `onboarding_controller.js`, extended), Turbo for the sensor wait screen. Importmap only.
- **Scoped through the project.** Everything the flow creates goes through `current_project.<assoc>`.

### 2.2 Map

```
Sign up / Google / Guest
        │
        ▼
1 Welcome: "What are you growing?"   plants · aquarium · sensors (have one / plan to)
        │
        ▼
2 How do you water?  (+ 2b fertilizers, only if chosen; nothing pre-checked)
        │
        ▼
3 Your first plant: name · how often · where (optional)   ── skip ─┐
        │                                                          │
        ▼                                                          │
4 Water it: "When did you last water <name>?"                      │
   [💧 Just now]  [Earlier…]  [Not yet]   ── first watering ──     │
        │                                                          │
        ├── sensors chosen ──► 5 Connect a sensor (own page, §2.6) │
        │                         └─ waiting… ─► first reading ✓   │
        ▼                                                          ▼
/plants with the Getting started checklist (until done or dismissed)
```

Steps 1–4 stay one wizard page as today, but submit **per step** (each step is its own small form
posted to `OnboardingController`), so that a plant created in step 3 exists before step 4 and a
reload doesn't lose answers. `onboarding_completed_at` is set when step 4 is answered or skipped. It
keeps gating `require_onboarding` exactly as today. Step 5 is a normal page, outside the gate.

### 2.3 Screens and copy

Keys are proposals. English and Spanish ship together; Spanish follows the existing `tú` tone of
`es.yml`. Emoji stay **out of `<label>` text** and go in an `aria-hidden` span (see §2.7).

**Sign up / Log in (small fixes)**

| Key | EN | ES |
|---|---|---|
| `auth.tagline` | Plant care, water and sensor data in one place. | Cuidado de plantas, agua y datos de sensores en un solo lugar. |
| `auth.email_placeholder` | e.g. jane@example.com | ej. ana@ejemplo.com |
| `auth.password_placeholder` | At least 6 characters | Mínimo 6 caracteres |
| `projects.default_name` | My Plants | Mis plantas |

The tagline goes under the heading on both pages. The sign-up page gets the existing
`guest.try_without_signing_up` button. Signed-out visitors to `/` land on **Sign up** rather than
Log in, with "Already have an account? Log in" (`auth.have_account`: "Already have an account?" /
"¿Ya tienes una cuenta?"). That last change is open question Q1.

**Step 1: What are you growing?** (replaces "Which of these do you have?")

| Key | EN | ES |
|---|---|---|
| `onboarding.progress` | Step %{current} of %{total} | Paso %{current} de %{total} |
| `onboarding.have.title` | What are you growing? | ¿Qué estás cultivando? |
| `onboarding.have.intro` | Pick everything that applies. You can change this later in Settings. | Elige todo lo que corresponda. Puedes cambiarlo después en Configuración. |
| `onboarding.have.plants` | Plants | Plantas |
| `onboarding.have.aquarium` | Fish or an aquarium | Peces o un acuario |
| `onboarding.have.sensors` | I have a sensor, or plan to build one (ESP32, Arduino) | Tengo un sensor o pienso armar uno (ESP32, Arduino) |
| `onboarding.have.sensors_hint` | We'll help you connect it and see your first reading. | Te ayudaremos a conectarlo y ver tu primera lectura. |

"Sensors" sets a new feature flag `use_sensors` (§2.8). It doesn't turn on `advanced_mode`.

**Step 2 / 2b: How do you water?** Wording unchanged. Changes: no fertilizer is pre-checked, and the
brand list moves from the view into config (`config/onboarding.yml` or similar) so it isn't
hard-coded and can be changed per deploy.

**Step 3: Your first plant**

A short form, not the full plant form. It posts to `OnboardingController#plant`, which calls
`current_project.plants.create!(…)` with `uid: current_project.next_uid`.

| Key | EN | ES |
|---|---|---|
| `onboarding.plant.title` | Add your first plant | Agrega tu primera planta |
| `onboarding.plant.intro` | Just a name is enough. You can add photos and details later. | Con un nombre basta. Puedes agregar fotos y detalles después. |
| `onboarding.plant.name` | Name | Nombre |
| `onboarding.plant.name_placeholder` | e.g. Pothos, Tomato #1 | ej. Pothos, Tomate n.º 1 |
| `onboarding.plant.frequency` | How often do you water it? | ¿Cada cuánto la riegas? |
| `onboarding.plant.freq_2_3` | Every 2–3 days | Cada 2–3 días |
| `onboarding.plant.freq_week` | About once a week | Una vez por semana |
| `onboarding.plant.freq_2_weeks` | Every 2 weeks | Cada 2 semanas |
| `onboarding.plant.freq_unsure` | Not sure yet | Aún no sé |
| `onboarding.plant.freq_unsure_hint` | We'll learn it from your waterings. | Lo aprenderemos de tus riegos. |
| `onboarding.plant.where` | Where is it? (optional) | ¿Dónde está? (opcional) |
| `onboarding.plant.where_placeholder` | e.g. Greenhouse, Kitchen window | ej. Invernadero, Ventana de la cocina |
| `onboarding.plant.add` | Add plant | Agregar planta |
| `onboarding.plant.skip` | I'll add plants later | Agregaré plantas después |
| `onboarding.plant.name_required` | Give your plant a name. | Ponle un nombre a tu planta. |

Frequency chips set `min/max_watering_freq` (2/3, 7/7, 14/14, nil). "Where" is a free-text field
that `find_or_create_by`s a `Location` in `current_project` (no zone). Name is required here (the
model doesn't require it; this form does).

**Step 4: Water it**

Shows the new plant's card (name, graphic placeholder) and three choices. "Just now" calls
`plant.quick_water!`. "Earlier…" reveals a date input (today and the past 30 days) and calls
`quick_water!(at:)`. "Not yet" saves nothing.

| Key | EN | ES |
|---|---|---|
| `onboarding.water.first_title` | When did you last water %{name}? | ¿Cuándo regaste %{name} por última vez? |
| `onboarding.water.first_intro` | This starts its watering schedule. Next time, tap the water drop on its card. | Así empieza su calendario de riego. La próxima vez, toca la gota en su tarjeta. |
| `onboarding.water.just_now` | Just now | Ahora mismo |
| `onboarding.water.earlier` | Earlier… | Antes… |
| `onboarding.water.date_label` | Date watered | Fecha de riego |
| `onboarding.water.not_yet` | Not yet | Todavía no |
| `onboarding.water.done` | Watered! %{name} is due again %{when}. | ¡Regada! %{name} vuelve a tocar %{when}. |
| `onboarding.water.done_no_freq` | Watered! Log a few more and we'll suggest a schedule. | ¡Regada! Registra algunos riegos más y te sugeriremos un calendario. |
| `onboarding.water.continue` | Continue | Continuar |

The "Just now" button reuses the water-drop visual from `_plant.html.erb`, with a text label. After
it's answered: if `use_sensors`, go to the sensor screen (§2.6); otherwise go to `/plants`.

**Getting started checklist (plants index, top)**

A `.settings-card` above the plant list, shown while any applicable item is open and
`setup_dismissed_at` is nil. Items are **derived from data**, so there's no new progress state to
keep in sync:

| Item | Done when | Shown when |
|---|---|---|
| Add a plant | `current_project.plants.exists?` | always |
| Log a watering | `current_project.waterings.exists?` | always |
| Connect a sensor | `current_project.hygro_sensor_readings.exists?` (later: v1 `readings`) | `use_sensors?` |
| Add a tank | `current_project.tanks.exists?` | `has_aquarium?` |
| Turn on reminders | user has an enabled push subscription or email notifications | always |

| Key | EN | ES |
|---|---|---|
| `setup.checklist.title` | Getting started | Primeros pasos |
| `setup.checklist.progress` | %{done} of %{total} done | %{done} de %{total} listos |
| `setup.checklist.add_plant` | Add your first plant | Agrega tu primera planta |
| `setup.checklist.water` | Log a watering: tap the water drop on a plant | Registra un riego: toca la gota en una planta |
| `setup.checklist.sensor` | Connect a sensor and see your first reading | Conecta un sensor y ve tu primera lectura |
| `setup.checklist.tank` | Add your first tank | Agrega tu primer tanque |
| `setup.checklist.reminders` | Get reminded when plants need water | Recibe avisos cuando tus plantas necesiten agua |
| `setup.checklist.done_label` | Done | Listo |
| `setup.checklist.todo_label` | To do | Pendiente |
| `setup.checklist.dismiss` | Hide this list | Ocultar esta lista |
| `setup.checklist.all_done` | You're set up. Happy growing! | ¡Todo listo! ¡Felices cultivos! |

When every item is done, the card shows `all_done` once, then stays hidden.

**Plants index empty state** (zero active plants, with or without the checklist)

| Key | EN | ES |
|---|---|---|
| `plants.empty.title` | No plants yet | Aún no hay plantas |
| `plants.empty.body` | Add a plant to start tracking when it needs water. | Agrega una planta para saber cuándo necesita agua. |
| `plants.empty.add` | Add a plant | Agregar una planta |
| `plants.empty.import` | Import from a spreadsheet | Importar desde una hoja de cálculo |

The search and filter controls are hidden when there are no plants.

### 2.4 Path A: a user with no sensor reaches first watering

Sign up → step 1 (Plants) → step 2 → step 3 "Pothos", "About once a week" → step 4 "Just now".
**First watering is logged inside setup, in five screens, with no free-form navigation.** If they
skip step 3, the index shows the empty state plus the checklist, and the plant form leads back to
the water drop. The checklist line "tap the water drop on a plant" teaches the gesture.

Sensor UI stays hidden for these users (`use_sensors` off). It's switchable in Settings → Features,
like every other flag.

### 2.5 Path B: an IoT grower reaches a first sensor reading

Sign up → step 1 (Plants + Sensors) → steps 2–4 → **Connect a sensor** (§2.6) → flash the board →
the page flips to "First reading received". The checklist keeps "Connect a sensor" open if they
leave before data arrives.

### 2.6 The "Connect a sensor" screen

One page, `/sensors/connect` (or `/setup/sensor`), three sections that open in order. It works for
today's `/transmit` and is shaped so the v1 device API (#116/#117) can replace the credential
without a redesign.

**① Describe it**

| Field | Control | Notes |
|---|---|---|
| Name | text, required | placeholder "e.g. Greenhouse bench 1" |
| Sensor model | chips: DHT22 · DHT11 · SHT31 · Other | Picking one `find_or_create_by`s a `SensorType` in `current_project` from a preset table in config (ranges, accuracy). "Other" creates a type with just a name. The 9-field `/sensor_types` form stays for power users. |
| Where | location select or new name | as in step 3. **Zone is no longer asked:** make `Sensor belongs_to :zone, optional: true` (needs a migration only if a NOT NULL constraint exists; the schema has none). |

Submit creates `current_project.sensors.create!(…)`.

**② Connect it**

- If `current_project.api_key` is blank, **generate one** server-side
  (`SecureRandom.base58(32)`), never typed by the user. Show it masked with **Show** and **Copy**
  buttons, plus "Generate a new key" (confirmation: existing devices stop working).
- A ready-to-paste config block with real values filled in:

  ```c
  // secrets.h
  #define AUTOFAUNA_HOST    "plants.example.com"
  #define AUTOFAUNA_PROJECT 12
  #define AUTOFAUNA_SENSOR  34
  #define AUTOFAUNA_KEY     "…"
  ```

  and a one-line test that needs no hardware:

  ```
  curl -H "Authorization: Bearer <key>" "https://<host>/transmit?project_id=12&sensor_id=34&temp=21&humidity=48"
  ```

  The host comes from the request (`request.base_url`), not a constant, so other deploys work.
- A link "How the sensor API works" to the docs (see Q4 for where they're served).
- **When v1 ships:** this section issues a **device token** (`afd_…`, #117) per sensor/device
  instead of showing the project key, shown once, with the same Copy button. The snippet changes to
  `POST /api/v1/readings`. The page layout doesn't change.

**③ Wait for the first reading**

- A status region polls every 5 s (Stimulus `setInterval` + `fetch` of a small
  `sensors/:id/status` HTML fragment, or a `<turbo-frame src>` reload; no Action Cable needed),
  and stops after 15 minutes with a "Still waiting?" troubleshooting block and a "Check again"
  button.
- On the first reading: "First reading received: 21 °C, 48 % humidity, 10 seconds ago", a checkmark
  icon **and** the words, and a button "Go to your plants".

| Key | EN | ES |
|---|---|---|
| `sensors.connect.title` | Connect a sensor | Conecta un sensor |
| `sensors.connect.describe` | 1. Describe it | 1. Descríbelo |
| `sensors.connect.name_placeholder` | e.g. Greenhouse bench 1 | ej. Mesa del invernadero 1 |
| `sensors.connect.model` | Sensor model | Modelo del sensor |
| `sensors.connect.model_other` | Other | Otro |
| `sensors.connect.connect` | 2. Connect it | 2. Conéctalo |
| `sensors.connect.key_label` | Project API key | Clave API del proyecto |
| `sensors.connect.show` | Show | Mostrar |
| `sensors.connect.hide` | Hide | Ocultar |
| `sensors.connect.copy` | Copy | Copiar |
| `sensors.connect.copied` | Copied | Copiado |
| `sensors.connect.regenerate` | Generate a new key | Generar una clave nueva |
| `sensors.connect.regenerate_confirm` | Devices using the old key will stop sending data until you update them. Continue? | Los dispositivos con la clave anterior dejarán de enviar datos hasta que los actualices. ¿Continuar? |
| `sensors.connect.snippet_intro` | Paste this into your firmware's secrets file: | Pega esto en el archivo de secretos de tu firmware: |
| `sensors.connect.test_intro` | No board yet? Send a test reading from a terminal: | ¿Aún no tienes la placa? Envía una lectura de prueba desde una terminal: |
| `sensors.connect.docs` | How the sensor API works | Cómo funciona la API de sensores |
| `sensors.connect.wait` | 3. Waiting for the first reading… | 3. Esperando la primera lectura… |
| `sensors.connect.received` | First reading received: %{temp}, %{humidity} humidity, %{ago}. | Primera lectura recibida: %{temp}, %{humidity} de humedad, %{ago}. |
| `sensors.connect.still_waiting` | Still waiting? | ¿Sigues esperando? |
| `sensors.connect.check_again` | Check again | Volver a comprobar |
| `sensors.connect.tip_key` | Check the key matches exactly. A wrong key is silently ignored. | Verifica que la clave coincida exactamente. Una clave incorrecta se ignora sin avisar. |
| `sensors.connect.tip_ids` | Check the project and sensor numbers above. | Verifica los números de proyecto y sensor de arriba. |
| `sensors.connect.tip_wifi` | Open the board's serial monitor and check it joined Wi-Fi. | Abre el monitor serie de la placa y verifica que se conectó al Wi-Fi. |
| `sensors.connect.done` | Go to your plants | Ir a tus plantas |
| `sensors.connect.later` | I'll finish this later | Terminaré esto después |

The tip "a wrong key is silently ignored" is true of `/transmit` today. It goes away with v1, whose
`401 token_invalid` can be surfaced as "last attempt rejected: check token" in this same region
(that needs the server to record rejected attempts per device, #117/#123).

### 2.7 Accessibility

**Screen readers**
- Each wizard step is a `<section aria-labelledby>` whose `<h2>` gets `tabindex="-1"` and
  **receives focus** on Next/Back. Progress is a `<p aria-live="polite">` with "Step 2 of 4", not
  "2 / 4".
- Each question group is a `<fieldset>` with the question as `<legend>`. Frequency chips are radio
  inputs styled as chips (`role` comes free), not buttons with JS state.
- Emoji go in `<span aria-hidden="true">` outside the label text, so "Plants" is read, not "herb
  Plants". This matters most for Spanish voices, which read emoji names in English on some
  platforms.
- Errors (`name_required`) are linked with `aria-describedby` and focused on submit.
- The sensor status region is `role="status"` (`aria-live="polite"`); polling updates only change
  its text when the state changes, so it doesn't chatter every 5 s.
- Copy buttons announce "Copied" via the same live region. The masked key is
  `<input type="password" readonly>` with a labelled Show toggle (`aria-pressed`).

**Colorblind**
- Checklist items use a **check icon plus the words "Done" / "To do"**, never green vs grey alone.
- The water-drop urgency color on the step-4 card is decoration: the text "Watered!" / the due date
  carries the meaning (already true on plant cards).
- The sensor status uses icon + text for waiting / received / still waiting; no red/green dot alone.
- Frequency chips show the selected state with a border and a ✓, not just a fill color.

**Keyboard and touch**
- Targets ≥ 44 px on phones; the whole chip is the hit area.
- Enter on step 3's name field submits step 3 (it is its own form now, so the existing
  `keydown` guard isn't needed there).

### 2.8 Data and code changes (summary)

| Change | Why |
|---|---|
| `users.use_sensors` boolean (column default `true` like the other flags; the wizard and "skip" write it explicitly); the migration backfills existing users with their `advanced_mode` value so nobody's sidebar changes; added to `User::FEATURE_FLAGS`; Settings → Features row | Sensors stop depending on `advanced_mode`, which has no UI and also gates multi-project UI. |
| Sidebar "Sensors" item shown when `feature_enabled?(:use_sensors)` instead of `advanced_mode?` | Navigation change: needs Jef (Q2). |
| `users.setup_dismissed_at` datetime | Hide the checklist. |
| `Sensor belongs_to :zone, optional: true` | Zones aren't needed to connect a sensor. |
| `OnboardingController` gains `plant` and `water` actions (per-step posts), all through `current_project` | First plant and first watering inside setup. |
| `SensorsController#connect` + `#status`, API key generation on `Project` | §2.6. |
| Brand list and sensor presets in config | No hard-coded vendor lists in views (generic and reusable). |
| Strings above in `en.yml` + `es.yml`; the hard-coded strings in §1.1, §1.3, §1.5 moved too | Bilingual principle. |

No Node, no new JS libraries: one extended Stimulus controller (`onboarding`), one new small one
(`sensor_connect`: copy, show/hide, polling).

### 2.9 Measuring the goal

"A new account reaches first watering + first sensor reading" is derivable from data with no
tracking added:

- **Signed up:** `users.created_at` (exclude guests, or report them separately).
- **First watering:** `MIN(waterings.created_at)` across the user's owned projects. Use
  `created_at`, not `watered_at`, because step 4 may backdate.
- **First sensor reading:** `MIN(hygro_sensor_readings.created_at)` (later the v1 `readings` table).
- **Wanted sensors:** `use_sensors` set during onboarding.

An admin-only page or a rake task reports, per signup week: signups, % reached first watering
within 24 h / 7 days, and of those who chose sensors, % reached a first reading within 7 days.

---

## 3. Issues to file (drafts, not filed)

**A. Scope sensor, zone and sensor-type creation to the current project** · `role:engineer` ·
`horizon:now`
`SensorsController`, `ZonesController`, `SensorTypesController` `#create` build via
`current_project.<assoc>.new`, drop `:project_id` from strong params and the hidden form fields, and
reject a `zone_id` / `sensor_type_id` outside the project. Tests: a cross-project POST creates
nothing in the other project. Blocks D.

**B. Onboarding v2: first plant and first watering inside setup** · `role:ux-designer` ·
`horizon:next`
Steps 1–4 of §2.3: per-step posts, the sensors option and `use_sensors` flag, short first-plant
form, "When did you last water it?", nothing pre-checked, brand list to config, a11y per §2.7.
Also the sign-up/log-in fixes (tagline, guest button, translated placeholders, `projects.default_name`).
Done when a new account can reach a logged watering without leaving `/onboarding`, in both
languages, with screenshots at phone and desktop widths.

**C. Plants index empty state and Getting started checklist** · `role:ux-designer` ·
`horizon:next`
Empty state for zero plants; checklist derived from data with `setup_dismissed_at`; non-color done
state. Includes moving the plant form's hard-coded strings (§1.3) into the locale files.

**D. "Connect a sensor" guided screen** · `role:ux-designer` with `role:iot-architect` review ·
`horizon:next` · depends on A
§2.6: presets, optional zone, server-generated API key with copy, filled-in snippet and curl test,
live wait-for-first-reading with troubleshooting. Sensors nav behind `use_sensors` (after Jef's call
on Q2). Written against `/transmit` now; a follow-up swaps in v1 device tokens when #117 is built.

**E. Onboarding funnel report** · `role:engineer` · `horizon:later`
§2.9 as an admin page or `rake onboarding:funnel`. This is how the goal's "How we'll know" gets
checked.

---

## 4. Open questions for Jef

| # | Question | Recommendation |
|---|---|---|
| Q1 | Should signed-out visitors to `/` land on **Sign up** instead of **Log in**? | Yes for a visitor with no `user_id` cookie ever set; returning users (cookie expired) still see Log in. Cheap to do: a long-lived "has had an account" cookie. |
| Q2 | Move **Sensors** out of `advanced_mode` behind a new `use_sensors` flag? This changes navigation, which the UX charter says needs you. | Yes. IoT growers are the primary audience, and today no UI can turn `advanced_mode` on, so sensors are invisible to every stranger. Keep `advanced_mode` for multi-project UI only. |
| Q3 | Step 4 can **backdate** the first watering ("Earlier…"). Does a backdated watering count as the "first watering" milestone? | Count it (it's real data and starts the schedule), and measure on `created_at` so the funnel isn't skewed. |
| Q4 | Where should "How the sensor API works" link? `docs/api-sensors.md` is only in the repo, and the repo is not public yet. | Serve the device API docs from the app (`/docs/sensors`, rendered from the Markdown, or the v1 `GET /api/v1/openapi.yaml` from #116 plus a short how-to page). Until then, put the essentials on the Connect screen itself. |
| Q5 | Build D against `/transmit` now, or wait for v1 device tokens (#117)? | Build now against `/transmit` with a generated project key: it unblocks the goal this quarter, and the screen is designed so the credential section swaps out. Wait only if #117 is about to be accepted. |
| Q6 | Temperature unit on the first-reading message: °C, °F, or a user setting? Today the sensor page hard-codes °F and stores integers. | A per-user unit setting defaulting from locale (°F for `en`, °C for `es`), and store decimals when v1 storage lands (#118). |
| Q7 | Should the onboarding fertilizer brand list stay at all? It names commercial products in a generic tool. | Keep it but move it to config, so a deploy (or the sensor-kit store) can set its own list. |
