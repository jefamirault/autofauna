# Sensor-kit store plan (draft)

Goal (VISION.md, this year): *a grower can order a ready-made sensor kit and parts that work with
Autofauna out of the box.* Tracking issue: #130. Written 2026-12-07 by the PM agent. Nothing here
has been bought, opened or published.

All prices are **estimates** from typical US retail (single units, late 2026). Check them before
quoting a customer.

---

## 1. Decisions for Jef

| # | Decision | Options | Recommendation | Trade-off |
|---|---|---|---|---|
| D1 | **Storefront** | (a) Stripe Payment Links behind a "Store" page; (b) Shopify Basic; (c) Tindie (maker marketplace); (d) built into the Rails app | **(a) Stripe Payment Links** for the beta | $0/month and an afternoon of setup, but no cart, no inventory and manual order handling. Fine below ~20 orders/month. Shopify costs $39/mo ($29 on annual billing) and only pays off at volume. Rails checkout is 1–2 weeks of work that doesn't help sales until provisioning is automated. Lemon Squeezy is ruled out: it's built for digital goods. |
| D2 | **Assembled or DIY** | (a) Assembled, flashed, ready to plug in; (b) DIY kit: parts + guide, buyer wires and flashes; (c) both | **(a) Assembled**, sold as a small "beta" batch, plus a free DIY BOM in the docs | "Out of the box" is the goal, and IoT growers pay for not having to solder. Assembled means Jef builds, tests and supports each unit, and it raises the FCC question (D5). DIY is less work per unit but doesn't meet the goal, and it puts the support load on flashing problems. |
| D3 | **Which kits first** | Climate Node (temp/humidity) · Climate+ (adds soil moisture + light) · 4-pump Doser · Gateway box · loose parts | **Climate Node only** for phase 1; parts and Climate+ in phase 2; Doser and Gateway later | Climate Node is the one design that runs in production, is cheapest (~$40 landed) and needs no command channel. The Doser is the most valuable but moves liquid on command: it needs the command spec (#119), dedupe and safety notes first. |
| D4 | **Pricing** | (a) Cost-plus ~1.6–2× landed cost; (b) at cost, to seed users; (c) value-priced against commercial greenhouse monitors ($100–250) | **(a) ~1.7×**: Climate Node at **$69**, flat $8 US shipping | Covers parts, card fees, failed units and an hour of Jef's time per order, and stays well under commercial monitors. At cost wins goodwill but loses money on every return. Publishing the BOM (open hardware, #122) makes the markup visible; that's fine if the price is honest about assembly and support. |
| D5 | **FCC / CE** | (a) Sell assembled units in the US only, built on a pre-certified radio module, after a lab gives a written opinion on Part 15B (unintentional radiator) testing; (b) sell DIY kits of off-the-shelf certified boards only; (c) full Part 15B test before any sale | **(a), US only, no EU/UK** until volume justifies CE/UKCA | The Nano ESP32's radio module (u-blox NORA-W106) carries its own FCC modular grant, which covers the *transmitter*. A finished product that contains it may still need Part 15B testing and a Supplier's Declaration of Conformity (lab estimate $1–3k, to confirm). A lab consult is cheap; skipping it is the main legal risk. CE (EU Radio Equipment Directive) plus WEEE/RoHS paperwork is a separate project: rule out the EU for this year. |
| D6 | **Sales tax and business set-up** | (a) Sole proprietor, register for home-state sales tax (Vermont, 6%), Stripe Tax on; (b) form an LLC first | **(a) now, (b) before the Doser** | Out-of-state economic-nexus thresholds (usually $100k or 200 orders a year) won't be reached this year, so one state registration is enough. Stripe Tax adds 0.5% per transaction and does the maths. An LLC plus product liability insurance matters once a kit pumps nutrient solution near mains power. |
| D7 | **Fulfilment** | (a) Jef builds, tests and ships from home; (b) contract assembler / 3PL | **(a)** in batches of 5–10 | No upfront spend, and every early unit gets a 24-hour burn-in. Costs about 30–45 min per unit. A 3PL only makes sense above ~50 units/month. |
| D8 | **Warranty and returns** | 30-day return / 1-year replacement · "as-is beta" | **30-day return, 1-year replacement** for hardware faults; "beta" label on the listing | Cheap to honour at $69 and a few units. "As-is" puts off the growers we want. |
| D9 | **Does a kit include a paid tier?** | Kit includes the normal free account · kit includes N months of a future hosted tier | **Free account, no subscription** for now | The gateway design says software stays open and the premium is hosted service and prebuilt hardware. No paid tier exists yet, so don't promise one on a receipt. |

---

## 2. Kit lineup and bill of materials

### Climate Node (phase 1): temperature and humidity, Wi-Fi

Based on `autofauna_control/remote_humid_temp_sensor_nano_esp32` (Nano ESP32, sensor data on pin 2,
reports every 5 min).

| Part | Notes | Est. unit cost |
|---|---|---|
| Arduino Nano ESP32 (with headers) | ~$19–20 at Arduino US / SparkFun; ~$18 at 100+ | $18–20 |
| Temp/humidity sensor | **Swap the DHT11 for an SHT40/SHT31 (I²C)**: DHT11 is ±2 °C / ±5 %RH, too coarse for a greenhouse product. SHT40 breakout ~$6, SHT31 ~$9–14; DHT22 ~$5–10 if we keep the one-wire code | $6–12 |
| Vented enclosure | 3D-printed (filament ~$1–2 + print time) or off-the-shelf vented box | $2–8 |
| 5 V USB power supply + USB-C cable (2 m) | Greenhouses need a long cable | $6–10 |
| Wire, headers, standoffs, screws | | $1–3 |
| Box, label with serial + QR code, quick-start card | | $2–3 |
| **Parts total** | | **$35–56** |
| Card fees (2.9% + 30¢ + 0.5% tax) at $69 | | ~$2.65 |
| Shipping (USPS Ground Advantage, small box) | partly covered by the $8 flat rate | $5–9 |

Target price **$69**. Margin per unit after parts, fees and shipping: roughly $10–30, before Jef's
time.

### Climate+ (phase 2): adds soil moisture and light

Climate Node plus a capacitive soil moisture probe (~$2–4, the `hydroponics` sketch reads one on
A2) and a BH1750 light sensor (~$3–5, `bh1750_test`). Parts ~$42–66, price ~$89. Needs the
SoilMoistureReading and light channels in the v1 API.

### Nutrient Doser (phase 3): 4 peristaltic pumps

Based on `watering_test` (Uno R4 WiFi, pumps on pins 6–9 for FloraMicro/Gro/Bloom/Diamond Nectar,
calibrated at ~570 ms/mL).

| Part | Est. unit cost |
|---|---|
| Nano ESP32 (replace the Uno R4 so there's one board family) | $18–20 |
| 4 × 12 V peristaltic pumps | $35–60 |
| 4-channel MOSFET driver board (not relays: quieter, no contact wear) | $5–10 |
| 12 V 2 A supply + DC jack + fuse | $10–15 |
| Enclosure with drip shield, tubing, fittings | $15–25 |
| Box, labels, card | $3 |
| **Parts total** | **$86–133** |

Price ~$199–249. Blocked on the command channel (#119: dedupe, `expires_at`), a fail-safe for a
lost/repeated dose command, and written safety notes (pump dry-run, liquid near power). Product
liability insurance first (D6).

### Parts (phase 2)

Spare sensors, long USB cables, enclosures, pump tubing. Sold at ~1.5× cost. No firmware work.

### Gateway box (later)

Raspberry Pi based, per `autofauna_gateway/DESIGN.md` ("what's premium is the prebuilt hardware").
The gateway is scaffold only; not this year.

---

## 3. Storefront options

| Option | Monthly cost | Per-order fees | Setup effort | What you get | What you don't |
|---|---|---|---|---|---|
| **Stripe Payment Links** | $0 | 2.9% + 30¢, +0.5% with Stripe Tax | ~2–4 hours: one link per product, shipping rate, address collection, a "Store" page linking to them | Hosted checkout, receipts, tax, address capture, order emails to Jef | Cart (one product per checkout), inventory counts, shipping labels |
| **Shopify Basic** | $39 ($29 billed annually) | 2.9% + 30¢ with Shopify Payments (+2% if using another processor) | 1–2 days: theme, products, shipping, tax, policies | Cart, inventory, discounted USPS labels, a store that looks like a store | Integration with Autofauna accounts (needs an app/webhook) |
| **Tindie** | $0 | Marketplace fee (~5%, verify) + payment processing | ~half a day | Built-in audience of makers who buy small-batch hardware | Control of the brand and checkout; some growers won't know the site |
| **Lemon Squeezy** | $0 | 5% + 50¢ | n/a | n/a | **Physical goods aren't supported.** Ruled out |
| **Built into Rails** (Stripe Checkout + `Order` model + webhook) | $0 | Stripe fees as above | 1–2 weeks, plus tests, admin screens, refunds, ongoing upkeep | An order can create the customer's Device and token automatically | Anything for the first 20 orders that Payment Links doesn't already do |

**Recommendation:** Payment Links now; a page at `/store` (or on the marketing site) that lists the
kit, the published BOM, the setup guide and the "Buy" link. Look again at Shopify or a Rails
checkout when orders pass ~20/month or when a cart (kit + parts) is clearly wanted. The checkout
should ask for "the email you use (or will use) on Autofauna" as a custom field, which phase 1
provisioning needs.

---

## 4. Device provisioning at purchase

Every kit needs its own device token (#117: `Device`, `DeviceToken`, token format
`afd_<lookup12>_<secret32>`, project derived from the token). Two things must be true for "works
out of the box": the device has a token tied to the buyer's project, and it can join the buyer's
Wi-Fi, which can't be known at the factory.

**Wi-Fi.** The current firmware has the SSID compiled into `secrets.h`. Shipped units need a setup
mode: on first boot (or after holding the button) the board starts its own access point,
"Autofauna-XXXX", and serves a one-page form for the home Wi-Fi details, saved to flash (NVS). This
isn't in any spec yet: it's a new firmware issue (below).

**Token — two paths:**

| | A. Pre-assigned at packing (phase 1) | B. Claim code (phase 2) |
|---|---|---|
| How | Buyer gives their account email at checkout. Jef creates the Device in the buyer's project, issues a token, writes it to the board's flash over USB, and ships. | Units are built ahead into a "stock" project. A short claim code is printed on the card. The buyer signs in, enters the code, and the device moves to their project. |
| Needs | #117 tokens + a small admin/flash step. No new public endpoint | A user-facing claim screen, code expiry, rate limit and lockout (#117's open question) |
| Good | Strongest security, matches #117's recommended pre-provisioned path; nothing to build for buyers | Stock can be built in advance; gifts and resales work |
| Bad | Can't pre-build stock; the buyer needs an account before shipping | More code, and claim codes are the weakest link in #117 |

**Recommendation: A for the beta.** Then on first boot the device calls
`POST /api/v1/devices/me/rotate_token` (#116) so the token Jef handled at the bench is retired and
only the device holds the live one. Note on #117's claim-code question: what a store needs is a
*user* claiming a device that already has a token, not a device registering itself. It's a safer
variant and worth adding to the spec.

---

## 5. Dependencies and roadmap

**Hard dependencies before the first sale:**

- **#117 per-device tokens** live, and `Project#api_key` / `/transmit` gone (#120). Shipping units
  on the old shared key would mean recalling them.
- **#116 API v1**: readings over POST with real status codes, plus `rotate_token`.
- **#122 reference design**: the BOM, wiring and firmware fixes (error-streak braces bug,
  `byte temp` wrap-around below 0 °C, the 1000-reading buffer that is never sent). Sold units must
  not be reboot-prone.
- **OTA updates** (flagged in #122 as the top item): without it every firmware fix means a customer
  mailing the unit back.
- **Onboarding (#105)**: a buyer must be able to sign up and see readings without help.
- Liveness alerts (#123) so buyers learn a node went quiet; useful, not blocking.

**Phases**

| Phase | When (est.) | Scope | Exit check |
|---|---|---|---|
| 0. Plan | Dec 2026 | This doc; Jef decides D1–D9 | Decisions logged in DECISIONS.md |
| 1. Beta batch | after #116/#117/#122 + OTA, ~Q1–Q2 2027 | Climate Node, assembled, 5–10 units, Stripe Payment Link, US only, pre-assigned tokens, bilingual setup guide | 5 units sold to people Jef doesn't know, each reporting for 30 days |
| 2. Open the store | ~Q3 2027 | Climate+, parts, claim codes, maybe Shopify or Tindie | 20+ orders; support time < 15 min/order |
| 3. Doser and gateway | late 2027+ | Doser after #119 + safety review + insurance/LLC; gateway box when the gateway ships; Rails checkout if order→device automation is worth it | |

---

## 6. Draft GitHub issues for phase 1 (not filed)

1. **Store: Climate Node beta listing with a Stripe Payment Link**
   A `/store` page (EN/ES) with the kit photo, published BOM, setup guide link and one Payment Link
   (flat $8 US shipping, address collection, Stripe Tax, a custom field for the Autofauna account
   email). No checkout code in the app. Blocked on Jef's D1/D4/D6 decisions.

2. **Firmware: Wi-Fi setup access point for shipped devices**
   On first boot or a long button press, start "Autofauna-XXXX" and serve a form for the home Wi-Fi
   details, stored in NVS. Removes the SSID from `secrets.h` so a unit can ship without knowing the
   buyer's network.

3. **Firmware: store the device token in NVS and rotate it on first boot**
   Read the `afd_` token from flash instead of `secrets.h`; on first successful contact call
   `POST /api/v1/devices/me/rotate_token` and save the new one. Depends on #116/#117.

4. **App: admin step to provision a device for a customer's project**
   Admin-only screen: find the project by account email, create the Device with a serial `uid`,
   show the token once, and print the label/quick-start text. Scoped through the project per the
   tenancy invariants.

5. **Hardware: Climate Node v1 BOM with an SHT40 and a vented enclosure**
   Extends #122: replace the DHT11 with an SHT40 (or DHT22, decide), add the enclosure STL and
   wiring, and lock part numbers and prices for the beta batch.

6. **Docs: quick-start card and setup guide (EN/ES)**
   One printed card (plug in, join "Autofauna-XXXX", enter Wi-Fi, readings appear in ~5 min) and a
   web page with troubleshooting. Screen-reader friendly, shipped in both languages together.

7. **Ops: build-and-ship checklist for kit orders**
   Flash, provision, 24-hour burn-in against production, label, pack, ship, mark the order done in
   Stripe. Track the time per unit so pricing (D4) can be checked against reality.

8. **Legal: pre-sale compliance checklist**
   Get a lab's written opinion on FCC Part 15B for an assembled unit using the pre-certified radio;
   register for Vermont sales tax; publish warranty/returns and privacy pages. No sales until this
   is done.
