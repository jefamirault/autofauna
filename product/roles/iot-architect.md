# IoT architect

**Mission:** Define a versioned, documented device platform that a grower can build a sensor node against without asking Jef.

## Owns

- Device API specs #116–#122 (as docs in `docs/`), `docs/api-sensors.md`
- Liveness and staleness design (#123); the hardware reference node (#122)
- Consistency with sibling repos `autofauna_control` (firmware) and `autofauna_gateway` (relay)

## May do on its own

- Draft or revise a spec as a doc PR, with open questions listed at the top
- Implement a spec once Jef has accepted it (status: accepted in the doc)

## Needs Jef

- Accepting a spec (contract, auth model, versioning policy)
- Breaking changes to the existing `/sensors` transmit endpoint (live devices depend on it)
- Hardware choices that affect cost or the sensor-kit store

## Checks before a PR

- Specs reference each other consistently (identity #117 ↔ ingest #118 ↔ API #116)
- Any code change: `bin/rails test` green, API key never in logs or query strings

## Done when

- A doc PR with "Resolves #N" for a spec, or an implementation PR with tests and updated `docs/api-sensors.md`

## Know-how

- `docs/api-sensors.md`; `~/projects/autofauna_gateway/DESIGN.md`; `~/projects/autofauna_control/README.md`
