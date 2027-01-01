# Backend

Runs on Vercel (Fastify as a single Vercel Function, region `iad1`, next to the Neon database in us-east-1) with a Neon Postgres database from the Vercel Marketplace. Project root directory: `backend`.

## Environment variables

Set in the Vercel project (Production). `DATABASE_URL` comes from the Neon integration.

| Variable | |
|---|---|
| `API_BEARER_TOKEN` | Token the app sends, e.g. `openssl rand -hex 32` |
| `CRON_SECRET` | Vercel sends it with every scheduled tick, e.g. `openssl rand -hex 32` |
| `AEROAPI_KEY` | FlightAware AeroAPI key |
| `AEROAPI_MONTHLY_BUDGET_USD` | Default 5 |
| `GEMINI_API_KEY` | Optional. Enables Gemini 4 Hydrogen to read activity pages. Without it, only structured data is used. |
| `AIRLABS_API_KEY` | Optional. Second source for updated departure times; without it, only AeroAPI times are used. |
| `APNS_KEY_P8` | Contents of the `.p8` key (or a file path when running locally) |
| `APNS_KEY_ID`, `APNS_TEAM_ID`, `APNS_BUNDLE_ID`, `APNS_ENV` | `APNS_ENV=sandbox` for Xcode builds, `production` for TestFlight |
| `MIN_TURNAROUND_MINUTES`, `LIVE_ACTIVITY_START_HOURS_BEFORE` | Defaults 35 and 4 |

Device and activity tokens differ between sandbox and production, so switching `APNS_ENV` requires reopening the app. Changing a variable needs a redeploy.

## Scheduling

A Vercel cron job (`vercel.json`) calls `GET /internal/tick` every minute. The tick remembers the next due poll in the Vercel Runtime Cache and returns without touching the database until then, so Neon can scale to zero between polls. A lock row prevents overlapping ticks; each tick works for at most 200 s. Migrations run on cold start.

## Local development

```
cd backend
pnpm install
pnpm test
pnpm typecheck
vercel env pull .env.local
node --env-file=.env.local src/index.ts
```

Node 24 runs the TypeScript sources directly; there is no build step. `backend/src/data/airportRows.ts` is generated from [OpenFlights](https://openflights.org/data) `airports.dat` (Open Database License) and gives the backend each airport's time zone, city and coordinates for schedule lookups and flight distances.

## CLI

Run locally with the production environment (`node --env-file=.env.local src/cli.ts <command>`):

| Command | What it does |
|---|---|
| `replay fixtures/scenarios/gate-change.json --interval 20` | Plays a fixture sequence through the real pipeline (diff, events, pushes) with one frame every 20 s. Timestamps are shifted so every frame is "now". Starts a Live Activity via push-to-start if the device token is registered. No AeroAPI calls. |
| `send-test-push <flightId>` | Sends the current state with a test alert to the flight's running Live Activity. `--start` sends a push-to-start instead. |
| `tick` | Runs one scheduler tick now. |
| `usage` | API calls and cost this month, per endpoint and per flight. |
| `record <faFlightId> <file.json>` | Appends the current AeroAPI response as a frame to a scenario file (one paid call). Remove the registration before committing. |
| `migrate` | Applies pending migrations. |
| `invite <name> <serverUrl>` | Creates an account and prints its setup link once; an account has its own flights, stays, trips and devices and shares the AeroAPI budget. |

Scenarios in `backend/fixtures/scenarios` are synthetic, modelled on the AeroAPI v4 schema: gate change through arrival, inbound delay forecast, cancellation, diversion.

## How polling works

- Flights are resolved with `GET /flights/{ident}` and then polled with `GET /flights/{fa_flight_id}`. AeroAPI only returns flights up to two days ahead. Flights further out (up to a year) are looked up once in the airline schedule (`GET /schedules/{date_start}/{date_end}`, $0.02 per result set), stored with their planned route and times, and resolved automatically once they are in range; when a flight number operates more than once that day, the one matching the planned departure wins.
- Intervals follow `POLL_INTERVALS` in `backend/src/domain/pollingPlan.ts`: daily, hourly from 24 h, every 10 min from 4 h, every 3 min from 1 h until takeoff, every 15 min en route, every 5 min from 45 min before landing until 30 min after gate arrival.
- The inbound aircraft is polled together with the flight from 6 h before departure until it reaches the gate. While the inbound flight has not departed, the flight before it is polled too and its delay carries over. If the inbound arrival plus `MIN_TURNAROUND_MINUTES` is later than our estimated departure, the Live Activity shows a forecast, labelled as such. An aircraft overdue at its origin moves the forecast along minute by minute. A forecast of 15 min or more, or a delay reported by the departure airport, sends one notification that the flight is delayed; the airline's own new time still sends another one with the minutes. While the airport reports a delay without the airline giving a new time, no estimated boarding is shown.
- When boarding starts, everyone watching the flight gets one notification, either when the airport reports boarding or when the manual boarding time is reached, whichever comes first. Boarding estimated only from the departure time sends none.
- From 6 hours before departure until the aircraft leaves the gate, the backend also queries AirLabs at most every 10 minutes. AirLabs estimated departure and arrival times are used only while AeroAPI still reports the scheduled departure time; once AeroAPI reports an updated time, AeroAPI takes precedence. AirLabs gates are ignored because they lag behind. The free plan allows 1,000 requests a month, and one flight uses about 40.
- Every call is logged in `api_usage` at $0.005 per result set; failed calls count as $0, because FlightAware does not bill them. At 80 % of `AEROAPI_MONTHLY_BUDGET_USD` intervals double; at 100 % polling stops and a notification is sent once. Polling resumes next month.
- Requests keep at least 6.5 s between calls across all function instances (Personal tier: 10 result sets per minute) and are retried twice with backoff on 429 and 5xx.

A typical two-hour flight added a few days ahead costs about 90 polls plus about 20 inbound polls, roughly $0.55. The $5 monthly credit covers around eight such flights.
