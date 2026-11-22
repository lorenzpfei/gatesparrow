# GateSparrow

Personal flight tracker: a Node.js backend polls FlightAware AeroAPI and pushes gate, status and times to an iOS Live Activity over APNs. Single user, no App Store.

```
backend/   Fastify + Postgres, scheduler, APNs client, CLI, fixtures
ios/       SwiftUI app + widget extension (XcodeGen project)
```

## Backend

### Run with Docker Compose

1. `cp .env.example .env` and fill in the values (`API_BEARER_TOKEN`: any long random string, e.g. `openssl rand -hex 32`).
2. Put the APNs auth key at `secrets/apns.p8` (Apple Developer → Keys → new key with "Apple Push Notifications service"). `APNS_KEY_ID` is the key's ID, `APNS_TEAM_ID` your team ID, `APNS_BUNDLE_ID` the app's bundle identifier.
3. `docker compose up -d --build`. The app listens on `127.0.0.1:3000`; point your reverse proxy at it. Migrations run on start.

`APNS_ENV=sandbox` for builds installed from Xcode, `production` for TestFlight. Device and activity tokens differ between the two, so switching requires reopening the app.

### Local development

```
cd backend
pnpm install
pnpm test
pnpm typecheck
DATABASE_URL=... API_BEARER_TOKEN=... pnpm start
```

Node 24 runs the TypeScript sources directly; there is no build step.

### CLI

Run inside the container with `docker compose exec app node src/cli.ts <command>`:

| Command | What it does |
|---|---|
| `replay fixtures/scenarios/gate-change.json --interval 20` | Plays a fixture sequence through the real pipeline (diff, events, pushes) with one frame every 20 s. Timestamps are shifted so every frame is "now". Starts a Live Activity via push-to-start if the device token is registered. No AeroAPI calls. |
| `send-test-push <flightId>` | Sends the current state with a test alert to the flight's running Live Activity. `--start` sends a push-to-start instead. |
| `usage` | API calls and cost this month, per endpoint and per flight. |
| `record <faFlightId> <file.json>` | Appends the current AeroAPI response as a frame to a scenario file (one paid call). Remove the registration before committing. |
| `migrate` | Applies pending migrations. |

Scenarios in `backend/fixtures/scenarios` are synthetic, modelled on the AeroAPI v4 schema: gate change through arrival, inbound delay forecast, cancellation, diversion.

### How polling works

- Flights are resolved with `GET /flights/{ident}` (AeroAPI only returns flights up to two days ahead; flights further out are stored and resolved automatically once they are in range) and then polled with `GET /flights/{fa_flight_id}`.
- Intervals follow `POLL_INTERVALS` in `backend/src/domain/pollingPlan.ts`: daily, hourly from 24 h, every 10 min from 4 h, every 3 min from 1 h until takeoff, every 15 min en route, every 5 min from 45 min before landing until 30 min after gate arrival.
- The inbound aircraft is polled together with the flight from 6 h before departure until it reaches the gate. If its arrival plus `MIN_TURNAROUND_MINUTES` is later than our estimated departure, the Live Activity shows a forecast, labelled as such.
- Every call is logged in `api_usage` at $0.005 per result set. At 80 % of `AEROAPI_MONTHLY_BUDGET_USD` intervals double; at 100 % polling stops and a notification is sent once. Polling resumes next month.
- Requests are serialized at one per 6.5 s (Personal tier: 10 result sets per minute) and retried with backoff on 429 and 5xx.

A typical two-hour flight added a few days ahead costs about 90 polls plus about 20 inbound polls, roughly $0.55. The $5 monthly credit covers around eight such flights.

### API

All routes except `/health` need `Authorization: Bearer $API_BEARER_TOKEN`.

| Route | |
|---|---|
| `POST /flights {ident, date, faFlightId?}` | 201 with the flight, 300 with `candidates` when several flights match |
| `GET /flights`, `GET /flights/:id` | Flight with snapshot, Live Activity `attributes` and `contentState`; detail includes events |
| `DELETE /flights/:id` | Ends a running Live Activity and deletes the flight |
| `POST /devices/push-to-start-token {token}` | |
| `POST /devices/device-token {token}` | Regular APNs token for alerts when no Live Activity runs |
| `POST /flights/:id/live-activity {activityId, pushToken}` | |
| `POST /flights/:id/live-activity/end` | |

## iOS app

Requires Xcode 26 and a physical iPhone on iOS 17.2 or later.

1. `brew install xcodegen`, then `cd ios && xcodegen`.
2. In `project.yml` set `bundleIdPrefix`, both `PRODUCT_BUNDLE_IDENTIFIER`s and `DEVELOPMENT_TEAM`, or set them in Xcode under Signing & Capabilities. The bundle ID must match `APNS_BUNDLE_ID`.
3. Open `GateSparrow.xcodeproj`, run on the device, allow notifications, open Settings in the app and enter the backend URL and token.

The app registers the push-to-start token, the regular device token and the token of every running Live Activity with the backend. All visible text lives in `ios/Shared/Localizable.xcstrings` (English and German); push alerts reference its `alert.*` keys.

`ContentState` dates are Unix seconds (`Int`), not `Date`, because ActivityKit decodes `Date` as seconds since 2001. `backend/test/contentState.test.ts` checks that the Swift struct and the backend payload have the same keys and types.

## Known limits

- iOS ends a Live Activity after 8 hours. With the default start 4 h before departure, flights longer than about 4 h lose the Live Activity before landing.
- AeroAPI's `cancelled` means FlightAware stopped tracking the flight, which is nearly always but not strictly an airline cancellation.
- The static Live Activity attributes cannot change, so a diversion shows the original destination code with the status "Diverted".
- Apple does not guarantee delivery of priority 10 pushes beyond a per-device budget; most updates go out with priority 5.
