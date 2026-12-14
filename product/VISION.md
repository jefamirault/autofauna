# Autofauna vision

Jef's file: the PM suggests changes, Jef makes them. Lines marked *(draft — confirm)* are the PM's
guesses from the README, CLAUDE.md and issue history.

## Who it's for

Growers with sensor-equipped setups (greenhouses, grow rooms, hydroponics, aquariums) who want plant
care, water chemistry and environmental data in one place, and who are willing to wire up an ESP32.
Houseplant owners are served by the same care loop, but IoT growers set the priorities.

The product is a family of repos: this Rails app (web + PWA, live at plants.jefamirault.com),
`autofauna-twa` (Android wrapper for the PWA), `autofauna_control` (Arduino/ESP32 firmware) and
`autofauna_gateway` (optional on-site relay, scaffold only).

## Goals

| Goal | Horizon | How we'll know |
|---|---|---|
| **Reliability & ops**: live data is backed up and restorable, the stack is current and hardened | this month *(draft — confirm)* | Dated backups + a tested restore (#126); Rails 8.1 (#125); CSP on (#108) |
| **IoT platform**: a documented, versioned device API that a stranger can build a node against | this quarter *(draft — confirm)* | Specs #116–#122 merged as docs; liveness alerts live (#123); reference node buildable from docs |
| **Daily care loop**: logging care is the fastest thing in the app, on web and Android | ongoing *(draft — confirm)* | Watering in ≤2 taps from the index; care_due API shipped; Android wrapper rebuilt from current PWA |
| **New-user onboarding**: a stranger signs up and gets value without help | this quarter *(draft — confirm)* | New User Setup (#105) done; a new account reaches first watering + first sensor reading |
| **Sensor-kit store**: order a ready-made sensor kit and parts | this year *(draft — confirm)* | A storefront where a grower can order a kit that works with Autofauna out of the box |

## Out of scope

- Vendor-specific hardware integrations: devices talk to the generic HTTP device API *(draft — confirm)*
- A Node/JS build step: Importmap only (stack invariant in CLAUDE.md)

## Principles

- Accessible and bilingual: every screen works for colorblind and screen-reader users, and ships in
  English and Spanish together.
- The gateway is optional: every module works posting straight to the API.
- Generic and reusable: customer specifics live in config, never in code.
- Multi-tenant safety first: every resource scoped through the project (CLAUDE.md invariants).
