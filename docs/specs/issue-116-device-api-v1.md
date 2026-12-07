# Spec: Device API v1: contract, error model and namespace (#116)

**Status: proposed.** Nothing here is accepted or built yet. Jef accepts it by changing this line
to `accepted`.

**Issue:** [#116](https://github.com/jefamirault/autofauna/issues/116) ·
**Contract:** [`docs/openapi/v1.yaml`](../openapi/v1.yaml) (OpenAPI 3.1) ·
**Siblings:** identity #117 · ingest #118 · commands #119 · versioning #120 · gateway #121 ·
reference node #122 · liveness #123

## Open questions for Jef

Each one has a recommendation. Silence on a question means the recommendation stands once the spec
is accepted.

| # | Question | Recommendation |
|---|---|---|
| Q1 | **Can `GET /transmit` be deleted?** #120 says the old fleet was retired and `/transmit` is removed outright. The IoT charter says live devices depend on it, and the newest sketch in `autofauna_control` still calls it with `API_KEY` in the query string. Are any boards still flashed with that sketch? | Confirm none are running, then delete per #120. This spec does not touch `/transmit` either way. It sits outside `/api/v1` and is not part of the contract. |
| Q2 | **What replaces the project API key for `GET /api/v1/care_due`?** #127 authenticates it with `projects.api_key`, which #117/#120 delete. A dashboard is not a device. | Add a token kind `integration` to the #117 token table, with scope `care:read`, issued from project settings and excluded from liveness alerts (#123). Keep the #127 key auth until then. |
| Q3 | **Change PR #127 before merging, or after?** Its errors are `{"error":"Unauthorized"}` and it inherits `ApplicationController`. v1 needs `ActionController::API` and the error envelope. The success body only gains fields, so it doesn't break. | Merge #127 as is. The v1 base-controller PR moves it over. Only your home-page dashboard reads it, and the error shape is the only change it would see. |
| Q4 | **Observation-shaped wire format.** This spec sends one item per *observation* (`"values": {"temperature": 21.4, "humidity": 48.2}`) and the server expands it to one `readings` row per metric with a shared `sample_id`. #118 stores rows per metric but leaves the wire shape open. | Accept. It keeps DHT22 samples atomic on the wire (the weak point #118 names), halves the payload, and matches the old Go prototype's `data` map. Idempotency becomes `(device, idempotency_key, metric)`. |
| Q5 | **`readings:write:project` scope.** #117 lists it for gateways. #121 later settled on token relay, where the gateway's own token grants nothing. | Drop the scope from #117. Gateway tokens get no write scopes. |
| Q6 | **Rotation grace rule.** What happens to the old token after `rotate_token`? (Owned by #117, but the endpoint's behavior must be stated.) | The old token stays valid until the new token is first used, then it is revoked. An unused new token expires after 24 h. A lost response then never bricks a device. |
| Q7 | **Security, unrelated to the spec but found while writing it:** `README.md` (public repo) shows an example `GET /sensors?...&API_KEY=8d9ef5f1…` with what looks like a real 96-character key. | If it was ever a real key, rotate it. The README section also points at `/sensors`, which was never the ingest route. Rewrite it to link here once v1 ships. |

## Why

`GET /transmit` returns HTML with HTTP 200 for success, bad key and save failure alike. A device
cannot tell them apart, and nobody outside can build against it. v1 is the contract a stranger reads
to build a node: JSON in and out, real status codes, one error shape, and stated rules for what
a client must tolerate as the server grows.

## Namespace

Everything lives under `/api/v1`. Two families share it:

| Family | Who calls it | Credential | Endpoints |
|---|---|---|---|
| Device | sensor nodes, actuators, gateways | device token (`afd_…`, #117) | `readings`, `commands`, `commands/:id/ack`, `devices/me`, `devices/me/rotate_token`, `devices/claim` |
| Integration | dashboards, scripts | integration token with `care:read` (Q2); interim: project API key | `care_due` |
| Meta | anyone | none | `health`, `openapi.yaml` |

Both families share one base controller, envelope, error model and tenancy rule. They differ only
in which scopes their tokens carry. New read-only integration endpoints go in the same namespace
under the same rules.

**Not in v1:** `GET /transmit` (pre-v1; see Q1 and #120), `POST /sensor_readings/import` (a
session-authenticated web form, not an API).

## Endpoints

| Method | Path | Auth / scope | Success |
|---|---|---|---|
| GET | `/api/v1/health` | none | 200 |
| GET | `/api/v1/openapi.yaml` | none | 200 (`application/yaml`) |
| POST | `/api/v1/readings` | `readings:write` | 200 with per-item results |
| GET | `/api/v1/commands` | `commands:read` | 200 |
| POST | `/api/v1/commands/:id/ack` | `commands:ack` | 200 (idempotent) |
| POST | `/api/v1/devices/claim` | claim code (off by default) | 201 |
| GET | `/api/v1/devices/me` | any valid token | 200 |
| PATCH | `/api/v1/devices/me` | any valid token | 200 |
| POST | `/api/v1/devices/me/rotate_token` | any valid token | 201 |
| GET | `/api/v1/care_due` | `care:read` (interim: project key) | 200 |

Request and response schemas, examples and per-endpoint status codes are in the OpenAPI file. The
points below are what the YAML can't show well.

### `POST /readings`: the main endpoint

- **One device per request.** The bearer token names the device. A gateway sends one request per
  device it relays for (#121). Up to 500 observations and 256 KiB per request, else `413`.
- **Always 200 for a well-formed, authenticated batch.** Not 201, because a batch is not one
  resource, and not 207, which ESP `HTTPClient` handles badly (#118). Each item gets exactly one
  result, in order: `created`, `duplicate`, `accepted_unbound` or `rejected`. All four are final, so
  the client drops the item from its queue. An item with no result, or an unknown status, is kept.
  "Not mentioned" never means "done". That was the bug in the old Go prototype (#121).
- **A duplicate is a success**, never 409. The data is stored, so the gateway must stop retrying.
- **Never rejected for range** (stored, `quality: suspect`) **or for an unknown `sensor` key**
  (stored, `accepted_unbound`). The only per-item rejections are malformed items and `taken_at`
  more than 30 days in the past (#118 skew table).
- **Time.** Send `taken_at` (Unix seconds or ISO 8601) if the clock is set, or `uptime_s` per item
  plus `device.uptime_s` at send time if not. The server works out
  `taken_at = received_at − (device.uptime_s − item.uptime_s)`. #118 owns the skew rules. The
  response reports `time_source` per item.
- **Piggyback.** Every response carries the full desired `config` and any pending `commands`, so a
  node that posts every 300 s needs no second request (#119). An empty `readings` array is a valid
  check-in.

### Commands and config

Covered by #119. What the contract has to state:

- Config is **reconciliation**: the device reports `device.config_version`, and the server echoes
  the full desired config every time.
- Commands are **at least once**. Firmware MUST keep the last 16 executed command ids in NVS and
  skip repeats. `run_pump` is not idempotent, so a redelivered dose would double-dose a plant.
- `origin: server | gateway` and `expires_epoch` are on every command, so gateway-local commands
  (#121) are told apart from server ones and stale doses are never run.
- `GET /commands` never long-polls. With a 5-connection DB pool, held requests would starve the app.

### Devices

`devices/me` is the device's own view. `PATCH` reports facts (firmware, hardware, applied config
version, declared channel keys). It cannot rename the device, move it to another project or change
its desired config. Those happen in the web UI. Declared `channels` feed the UI's "bind this
channel to a sensor" prompt for `accepted_unbound` readings (#123).

## Authentication and tenancy

- `Authorization: Bearer afd_<lookup12>_<secret32>` (#117). Never in a query string. The query
  param that `/transmit` still accepts has no equivalent here.
- **The project comes from the credential, never from a parameter.** A `project_id` anywhere in a
  device request is ignored, and if it disagrees with the token the response is
  `403 project_mismatch`. This is the token version of the `set_*`-scopes-through-the-project
  invariant in `CLAUDE.md`. Every query in a v1 controller goes through `current_device` or
  `current_project` derived from the token.
- **Gateway relay** (#121): the device's token goes in `Authorization` unchanged, and the
  gateway's own token goes in `X-Autofauna-Gateway`, which only stamps `via_device_id`. Rules:
  - A gateway's own token in `Authorization` may call `devices/me*` and `health`. It may **not**
    write readings or claim or ack commands (`403 gateway_token_not_allowed`).
  - An invalid or revoked `X-Autofauna-Gateway`, or one from another project, fails the whole
    request with `403 gateway_invalid`. It is never silently ignored, because the gateway has to
    find out it was revoked.
- Other resources owned by other devices return `404`, not `403`, so nothing confirms they exist.

## Response envelope and error model

Every response, success or error, has `request_id`, `server_time` (ISO 8601 UTC) and
`server_epoch` (integer Unix seconds) at the top level. `server_epoch` is there so firmware never
parses ISO 8601. `request_id` is Rails' `request.request_id`, also sent as `X-Request-Id`.

Errors add `"error": {"code", "message", "details"}`. Clients branch on `code`, never on
`message`.

| Status | Codes | Client should |
|---|---|---|
| 400 | `invalid_json`, `invalid_request` | drop it, don't retry |
| 401 | `token_missing`, `token_invalid`, `claim_code_invalid` | stop, surface "check token" |
| 403 | `token_revoked`, `insufficient_scope`, `project_mismatch`, `gateway_invalid`, `gateway_token_not_allowed`, `claim_disabled` | stop, hold queued data, surface it |
| 404 | `not_found` | drop it |
| 413 | `batch_too_large`, `payload_too_large` | split and resend, or drop |
| 415 | `unsupported_media_type` | drop it |
| 422 | `validation_failed` (non-batch endpoints) | drop it, log `details` |
| 429 | `rate_limited` (with `Retry-After`) | wait, retry |
| 500 | `internal_error` | retry with backoff + jitter |
| 503 | `service_unavailable` (with `Retry-After`) | wait, retry |

These are the issue's status codes, plus 404, 415, 500 and 503, which any real server returns
anyway and which a client needs a rule for. Unknown routes under `/api/v1` return a JSON `404`,
not the app's HTML 404 page.

## Client obligations

The OpenAPI `info.description` lists these as MUSTs. #120 owns the full policy. In short: ignore
unknown fields; treat unknown item statuses as "not stored" and unknown command names as
`failed`/`unsupported_command`; handle unknown error codes by status class; dedupe commands; and
never trust the device clock. Each of these lets the server change v1 without a fleet-wide
reflash.

## Implementation notes (for the build PR, once accepted)

- `Api::V1::BaseController < ActionController::API`, **not** `ApplicationController`. Otherwise
  `switch_locale`, `require_onboarding` and the `RecordNotFound → redirect_to plants_path` rescue
  come along, and an HTML redirect is a broken response for a device.
- `wrap_parameters false`, or ParamsWrapper adds a phantom `"reading"` key.
- `rescue_from` in the base controller maps `ActionDispatch::Http::Parameters::ParseError` →
  `400 invalid_json`, `ActiveRecord::RecordNotFound` → `404`, anything else → `500 internal_error`
  (logged with `request_id`). Every render goes through one `render_error(status, code, message,
  details)` helper that adds the envelope.
- Routes: `namespace :api, defaults: { format: :json } { namespace :v1 { … } }`, with a final
  `match "*path", to: "base#not_found", via: :all` inside the v1 namespace.
- Auth concern `Api::V1::TokenAuthentication`: `current_token`, `current_device`,
  `current_project`, `require_scope!(:readings_write)`, gateway header check, and a `last_seen_at`
  touch (#123). Write only if the stored value is more than 60 s old, to save writes. Tokens are
  filtered from logs (`filter_parameters` + header). Never log the `Authorization` header.
- Rate limits: Rails 8 `rate_limit` keyed by token lookup prefix (claim: by IP), on the existing
  `RateLimiting::STORE`. Starting point: 120 requests/min per token. That leaves room for a gateway
  draining a backlog one device at a time.
- `GET /api/v1/openapi.yaml` serves `docs/openapi/v1.yaml` as `application/yaml` via `send_file`.
  A docs page can render it with Scalar or Redoc later. No gem needed.
- **Contract test** (`test/integration/api_v1_contract_test.rb`): load the YAML, and for every
  path and method replace `{id}` with `1` and assert
  `Rails.application.routes.recognize_path("/api/v1#{path}", method:)` routes to an `api/v1/*`
  controller (not the catch-all). Also assert the reverse: every `api/v1` route appears in the
  YAML.
- `/care_due` moves under the base controller in the same PR (Q3). Its JSON body only gains the
  envelope fields.

## Out of scope

Token storage and lifecycle (#117). Reading storage, skew and quality rules (#118). Command state
machine and reaper (#119). Deprecation policy and GA definition (#120). Gateway internals (#121).
Request compression and MQTT are possible additive changes later, not v1 requirements.
