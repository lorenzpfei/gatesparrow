# GateSparrow

Personal flight tracker: a Node.js backend polls FlightAware AeroAPI and pushes gate, status and times to an iOS Live Activity over APNs. Single user, no App Store.

```
backend/   Fastify + Postgres, scheduler, APNs client, CLI, fixtures
ios/       SwiftUI app + widget extension (XcodeGen project)
```

## Backend

Runs on Vercel (Fastify as a single Vercel Function, region `iad1`, next to the Neon database in us-east-1) with a Neon Postgres database from the Vercel Marketplace. Project root directory: `backend`.

### Environment variables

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

### Scheduling

A Vercel cron job (`vercel.json`) calls `GET /internal/tick` every minute. The tick remembers the next due poll in the Vercel Runtime Cache and returns without touching the database until then, so Neon can scale to zero between polls. A lock row prevents overlapping ticks; each tick works for at most 200 s. Migrations run on cold start.

### Local development

```
cd backend
pnpm install
pnpm test
pnpm typecheck
vercel env pull .env.local
node --env-file=.env.local src/index.ts
```

Node 24 runs the TypeScript sources directly; there is no build step. `backend/src/data/airportRows.ts` is generated from [OpenFlights](https://openflights.org/data) `airports.dat` (Open Database License) and gives the backend each airport's time zone, city and coordinates for schedule lookups and flight distances.

### CLI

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

### How polling works

- Flights are resolved with `GET /flights/{ident}` and then polled with `GET /flights/{fa_flight_id}`. AeroAPI only returns flights up to two days ahead. Flights further out (up to a year) are looked up once in the airline schedule (`GET /schedules/{date_start}/{date_end}`, $0.02 per result set), stored with their planned route and times, and resolved automatically once they are in range; when a flight number operates more than once that day, the one matching the planned departure wins.
- Intervals follow `POLL_INTERVALS` in `backend/src/domain/pollingPlan.ts`: daily, hourly from 24 h, every 10 min from 4 h, every 3 min from 1 h until takeoff, every 15 min en route, every 5 min from 45 min before landing until 30 min after gate arrival.
- The inbound aircraft is polled together with the flight from 6 h before departure until it reaches the gate. While the inbound flight has not departed, the flight before it is polled too and its delay carries over. If the inbound arrival plus `MIN_TURNAROUND_MINUTES` is later than our estimated departure, the Live Activity shows a forecast, labelled as such. An aircraft overdue at its origin moves the forecast along minute by minute. A forecast of 15 min or more, or a delay reported by the departure airport, sends one notification that the flight is delayed; the airline's own new time still sends another one with the minutes. While the airport reports a delay without the airline giving a new time, no estimated boarding is shown.
- When boarding starts, everyone watching the flight gets one notification, either when the airport reports boarding or when the manual boarding time is reached, whichever comes first. Boarding estimated only from the departure time sends none.
- From 6 hours before departure until the aircraft leaves the gate, the backend also queries AirLabs at most every 10 minutes. AirLabs estimated departure and arrival times are used only while AeroAPI still reports the scheduled departure time; once AeroAPI reports an updated time, AeroAPI takes precedence. AirLabs gates are ignored because they lag behind. The free plan allows 1,000 requests a month, and one flight uses about 40.
- Every call is logged in `api_usage` at $0.005 per result set; failed calls count as $0, because FlightAware does not bill them. At 80 % of `AEROAPI_MONTHLY_BUDGET_USD` intervals double; at 100 % polling stops and a notification is sent once. Polling resumes next month.
- Requests keep at least 6.5 s between calls across all function instances (Personal tier: 10 result sets per minute) and are retried twice with backoff on 429 and 5xx.

A typical two-hour flight added a few days ahead costs about 90 polls plus about 20 inbound polls, roughly $0.55. The $5 monthly credit covers around eight such flights.

### Airport data

AeroAPI has no boarding status and reports gates and baggage belts with a delay, if at all. For the airports below, the backend also reads the airport's own flight board: every minute from 60 min before departure until the aircraft leaves the gate, and from 60 min before landing until 60 min after gate arrival. These calls are free and do not count against the AeroAPI budget. Airport data overrides AeroAPI while it is less than 10 minutes old. When AeroAPI has no departure terminal, FRA's board fills it in at the regular AeroAPI polls, also before that window. Gates are read the same way from 24 h before departure, except at the ASUR airports, which publish none, and at MEX, where the board has no dates and is only read on the day of departure. Everywhere else, and whenever an airport source fails, the app falls back to AeroAPI and estimates boarding from the departure time (starts 30 min, gate closes 15 min before), labelled as an estimate.

| Airport | Source | Departure gate | Gate and boarding status | Baggage belt | Exit | Bags on the belt |
|---|---|---|---|---|---|---|
| FRA Frankfurt | frankfurt-airport.com, website JSON | ✓ | gate open, boarding, gate closed, left the gate | ✓, often during approach | ✓ | ✓ |
| MEX Mexico City | aicm.com.mx, HTML board | ✓ | gate closed | – | – | – |
| GAP airports: AGU, BJX, GDL, HMO, KIN, LAP, LMM, MLM, MXL, PVR, SJD, TIJ, ZLO | aeropuertosgap.com.mx, HTML flight list per airport | ✓ | boarding (including last call), gate closed, departed | ✓ | – | – |
| ASUR airports: CUN, CZM, HUX, MID, MTT, OAX, TAP, VER, VSA | asur.com.mx, JSON | – | go to gate (shown as gate open), closing (shown as boarding), departed | – | – | – |
| HKG Hong Kong | hongkongairport.com, JSON | ✓ | gate open, boarding, gate closed, departed | ✓ | – | ✓ |
| DOH Doha | dohahamadairport.com, JSON | ✓ | gate open, boarding, gate closed, departed | ✓ | – | ✓ |
| VIE Vienna | viennaairport.com, JSON | ✓ | gate open, boarding, gate closed, departed | – | – | – |
| HND Tokyo Haneda | tokyo-haneda.com, JSON | ✓ | gate open, boarding, gate closed, departed | – | – | – |
| TPE Taipei Taoyuan | taoyuan-airport.com, CSV | ✓ | gate open, boarding, gate closed, departed | – | – | – |

Raw values the sources are mapped from, in `backend/src/airports/`:

- FRA: `Gate offen`, `Boarding`, `Geschlossen`, `Position verlassen`, `Gestartet`; arrivals `Gepäckausgabe` for bags on the belt. The per-flight URL sits behind an edge cache of several minutes, so requests add a per-minute parameter.
- MEX: `CERRADO`, `DEMORADO` (delayed). The board also shows `A TIEMPO` and `ATERRIZO`, which AeroAPI already covers. The full board ends about an hour ahead, so before that it is requested per airline, which covers the whole day.
- GAP: `BRD`, `LSC` (last call), `CLS`, `OPE`, `RET` (delayed, without a new time). Flights are listed as `AM 211`, with a space. The backend reads each airport's own list, because the search by flight number returns only one entry for a flight between two GAP airports, possibly the other airport's.
- ASUR: `Ir a puerta`, `Cerrando`, `Despegado`. The API has no gate and no baggage belt.
- HKG, DOH, VIE, HND, TPE: English status texts, matched by pattern in `gateStatus()` in `boards.ts`. Texts it does not recognize are ignored.

None of these are official, documented APIs. They are the data behind the public flight boards and can change without notice; a failing source only logs a warning. Fraport's developer portal (`developer.fraport.de`) was unreachable at the time of writing.

### API

All routes except `/health` and `/internal/tick` need `Authorization: Bearer $API_BEARER_TOKEN`.

| Route | |
|---|---|
| `GET /flights/lookup?ident=&date=` | `candidates` without creating anything (cached 15 min, so adding one costs no second AeroAPI call). Beyond AeroAPI's lookahead the candidates come from the airline schedule, marked `planned`, with `searchableAt` |
| `GET /routes/lookup?origin=&destination=&date=` | Nonstop airline flights between two airports (ICAO preferred) on the local departure date, same shape, cache and schedule fallback as `/flights/lookup` |
| `POST /flights {ident, date, faFlightId?}` | 201 with the flight, 300 with `candidates` when several flights match. With `following: {name}`, the flight belongs to someone else; `name` may be `null`. |
| `GET /flights`, `GET /flights/:id` | Flight with snapshot, Live Activity `attributes`, `contentState` and great-circle `distanceKm`; detail includes events. Flights beyond the lookahead carry the schedule data with `source.provider = "schedule"`. Every flight in an API response includes `aircraftLegs` with up to two flights its aircraft still operates before it (the inbound flight and, until it departs, the one before it), each with cities, time zones, status (`waiting`, `airborne`, `landed`), and expected or actual times. It is empty when unknown or once the flight has departed, and the app shows it on the detail page while the flight is delayed. |
| `GET /flights/past` | All finished flights, newest first, for the history tab and its statistics |
| `PATCH /flights/:id {seats, boardingGroup?, checkedBags?}` | Stores seats (like `12A`), boarding group and whether bags were checked per account, for the calling account only; seats and group appear in the Live Activity header |
| `PUT /flights/:id/gate {gate}` | Stores a departure gate entered by hand for everyone following the flight (`null` removes it); shown until an official source reports a gate different from the one known when it was entered |
| `PUT /flights/:id/boarding {boardingAt}` | Sets the manual boarding start time as an ISO timestamp; `null` clears it. Ignored once it is more than 90 minutes before expected departure (for example after a new delay). A live boarding status from the airport takes precedence. |
| `PUT /flights/:id/following {name, pickup}` | Updates the person's name and whether the user is picking them up. |
| `DELETE /flights/:id` | Ends a running Live Activity and deletes the flight |
| `POST /stays/preview {url}` | Name, image, city, coordinates and, where the link carries them, check-in and check-out for an Airbnb or Booking.com link |
| `GET /stays`, `POST /stays`, `PATCH /stays/:id`, `DELETE /stays/:id` | Stays (hotels, apartments) shown between flights; `POST` and `PATCH` take `imageUrl` or `imageBase64` |
| `GET /stays/:id/image` | The stored image of a stay |
| `GET /trips`, `POST /trips`, `PATCH /trips/:id`, `DELETE /trips/:id` | Trips; `GET` first creates or updates automatic trips from flights and stays and includes trips shared with the account with `shared: true`, `PATCH` turns a trip into a manual one, `DELETE` hides an own trip so it is not created again or leaves a shared one |
| `POST /activities/preview {url, html?}` | Returns name, image, address, coordinates, opening hours, duration, date, and start time from the page's schema.org data or Open Graph tags. Gemini fills in what the structured data leaves out. When a page lists several shows, `sessions` holds each with date, time, and address. Parses `html` when the device sends the page, otherwise fetches it. |
| `GET /activities`, `POST /activities`, `PATCH /activities/:id`, `DELETE /activities/:id` | Activities of a trip; one without a date is an idea |
| `GET /activities/:id/image` | The stored image of an activity |
| `GET /me` | Always returns `owner`; kept only for app builds up to 7 that still ask for it |
| `GET /trips/:id/shares`, `POST /trips/:id/shares {label}`, `DELETE /shares/:id` | Invite links of a trip (owner only); `POST` returns the link once, `DELETE` revokes the link and the access of whoever used it |
| `POST /shares/accept {token}` | Adds the trip of an invite link to the calling account; returns 409 if another account already used the link |
| `GET /join/:token` | Public page that opens the app with an invite |
| `POST /devices/push-to-start-token {token}` | |
| `POST /devices/device-token {token}` | Regular APNs token for alerts, used even while a Live Activity runs |
| `POST /flights/:id/live-activity {activityId, pushToken}` | |
| `POST /flights/:id/live-activity/end` | |

`POST /flights` and `POST /stays` take an optional `tripId`; with the id of a shared trip and a date inside it, the item goes into that trip instead of the caller's own account.

## iOS app

Requires Xcode 26 and a physical iPhone on iOS 18 or later. The Live Activity also appears in the Apple Watch Smart Stack (watchOS 11 or later).

1. `brew install xcodegen`, then `cd ios && xcodegen`.
2. `project.yml` uses bundle ID `com.pfeitec.gatesparrow` and team `M697FU479Y`. The bundle ID must match `APNS_BUNDLE_ID`.
3. Open `GateSparrow.xcodeproj`, run on the device, allow notifications, open Settings in the app and enter the backend URL and token.

Airline logos are downloaded once by the app from an unofficial image CDN (`pics.avs.io`) into the App Group `group.com.pfeitec.gatesparrow`, where the widget reads them; without a logo the airline code is shown. No logo files are committed. Aircraft photos come from the Planespotters.net API with photographer credit; its terms require a contact in the User-Agent. Aircraft type names come from the bundled `ios/App/aircraft-types.json` (OpenFlights). Airline name suggestions come from the bundled `ios/App/airlines.json` and airport suggestions from `ios/App/airports.json` (plus Berlin Brandenburg, which opened after the data was last updated; ISO country codes come from OpenFlights' countries table). Country flags in `ios/App/Flags.xcassets` are PNG renderings of [circle-flags](https://github.com/HatScripts/circle-flags) (MIT), both built from [OpenFlights](https://openflights.org/data) (Open Database License). The zoomable route map shows cities, lakes and rivers from the bundled `ios/App/map-detail.json` ([Natural Earth](https://www.naturalearthdata.com), public domain), so it works offline. From three hours before departure until six hours after arrival, the map shows the device's GPS position, which stays on the device. Without a GPS fix from the last five minutes, it shows the plane at a position estimated on the device from the flight times. Calendar import reads events on the device and sends only the flight number and date to the backend.

The app works offline. Every GET response (upcoming and past flights, each flight's detail, stays) is stored as raw JSON in Application Support and shown at launch before the refresh; after each refresh the app also fetches the detail of every upcoming flight, every past flight it has not stored yet, stay images and aircraft photos. When the backend is unreachable the lists keep the stored data and show when it was last updated. Changing the backend URL clears the stored data.

The app registers the push-to-start token, the regular device token and the token of every running Live Activity with the backend. All visible text lives in `ios/Shared/Localizable.xcstrings` (English and German); push alerts reference its `alert.*` keys.

`ContentState` dates are Unix seconds (`Int`), not `Date`, because ActivityKit decodes `Date` as seconds since 2001. `backend/test/contentState.test.ts` checks that the Swift struct and the backend payload have the same keys and types.

### Stays

Stays are added by sharing a link from the Airbnb or Booking.com app to the GateSparrow share extension, by pasting the link, or by hand. Neither service offers an API for a guest's own bookings, so the backend only reads the public listing page:

- Airbnb: the listing page returns name, image, city and approximate coordinates (Airbnb shows the exact address only inside a booking). A shared listing link carries no dates.
- Booking.com: the hotel page sits behind a JavaScript bot check, and requests from data centers often get no redirect for the short share link. The app therefore opens the link in an invisible web view on the device, takes `checkin` and `checkout` from the redirect, reloads the bare hotel page (with Booking's app parameters it shows an "open in the app" page) and reads name, image and address from its schema.org data.

Check-in and check-out times come from the same pages: Booking.com embeds them in the page data, Airbnb loads its house rules only after scrolling, so the web view scrolls the page and reads "Check-in ab 12:00" or "Check-in after 12:00" from the text. Missing dates and the address are entered in the app, which geocodes the address on the device for the map and the country. Directions and check-in info (door codes, key boxes) are separate free-text fields. The Airbnb and Booking.com icons in the list are downloaded by the app from the sites' own icon URLs and cached; none are committed. Images are stored in the database.

### Trips

The "Trip" tab opens the trip that is running, or the next one, as a timeline scrolled to the current time; the back button leads to all trips. A trip is a date range: every flight and stay inside it belongs to it. The backend groups flights and stays that are at most one free day apart into automatic trips, named after the stay's city or the first flight's destination; a single flight on its own is not a trip. Automatic trips follow their flights and stays until they are edited, and a deleted trip is not recreated.

Activities are added from a link (museum, restaurant, event) or by hand. The device loads the page itself, since many sites block requests from data centers, and sends it to the backend to parse; if the page has no title or image, Link Presentation fills them in. Without coordinates from the page, the device looks the place up in Apple Maps by address, or by name near the trip's stay on that day. The page's schema.org data supplies opening hours and, where present, a duration (`duration`, `timeRequired`, or an event's start and end); otherwise the duration defaults to one hour. An activity without a date is an idea, listed on the trip's ideas page and offered by the plus in a gap of the timeline. Times are local to the activity's location: the device stores the time zone of the place it found, falling back to the time zone determined by the trip's flights for that day. Gaps of 30 minutes or more show how long they are; overlapping entries show a warning. A trip can leave out single flights or stays inside its range (`excludedFlightIds`, `excludedStayIds`) and has its own emoji or cover photo. Check-in and check-out are shown at their times but do not block time: gaps, travel times and warnings only count flights and activities.

The device opens the activity page in a hidden web view so pages built with JavaScript work, then sends the HTML to the backend. The backend reads structured data first and sends the page title and text (at most 40,000 characters) to Google's Gemini API to extract the name, address, opening hours, duration, and dates. Any address or city containing words that do not appear in the page text is discarded. If a page is blocked or Gemini fails, only the data found otherwise is filled in. On save, the app checks the location against the trip. It asks for confirmation if an activity is more than 100 km from that day's stays and airports, or if a stay is more than 300 km from the last arrival airport up to two days earlier.

Travel times between consecutive entries come from Apple Maps on the device (`MKDirections` ETA: walking below 1.5 km, public transport or else car below 40 km, car beyond) using the coordinates of activities, stays and airports (`ios/App/airports.json` carries the OpenFlights coordinates). Estimates are stored on the device, so the timeline still shows them offline. A gap shows its travel time and turns amber when the way is longer than the gap; back-to-back entries that are too far apart get a warning. The plus in a gap sorts the trip's ideas into those that fit, checking travel there and onward, duration and opening hours on that weekday, and suggests the earliest start.

Every person has their own account with their own flights, stays, trips and devices; all accounts share the owner's AeroAPI budget. A trip can be shared from its title menu. The backend creates an invite link (`/join/<token>`, a small page that opens `gatesparrow://join?server=…&token=…`); the token is stored only as a SHA-256 hash. Opening the link in an app that is not set up yet creates an account and adds the trip to it. The link's token becomes that account's key, so the link must be treated like a password and sent to one person only. Opening it in an app that already has an account on the same server adds the trip to that account (`POST /shares/accept`); the link is then used up and works for nobody else.

Members see the trip with its activities, stays and flights and can change them, including adding and deleting flights; they cannot change the trip's dates or exclusions, delete it or share it, and they can leave it. Members get alerts and Live Activities (push-to-start and manual) for the trip's flights. Seats, boarding group and checked bags are stored per person, so everyone enters their own, and baggage alerts follow each person's own setting. The trip's flights, stays and activities belong to the trip owner's account. Flights and stays a member adds from inside the shared trip go into that trip; items added anywhere else go into the member's own account. Every change by anyone sends a silent push (`content-available`) to the other devices, which refresh in the background. Revoking a link or leaving removes access immediately while the person keeps their account, and their running Live Activity for the trip's flights ends with the flight's next update. Push to another device uses the same APNs environment as the owner's, so the apps must be built the same way (from Xcode for sandbox, or via TestFlight for production).

A followed flight is someone else's flight. It does not belong to a trip, is excluded from statistics, and is visible only to the account that added it (not to members of a shared trip). By default it is polled about eight times (when added, 24 h, 3 h, and 45 min before departure, 20 min after departure, 40 min before and 3 min after landing, and once when it ends), costing roughly $0.04. Alerts cover takeoff, landing, delays of 30 min or more, cancellation, and diversion. With `pickup` enabled, it is polled every 5 min starting 60 min before landing, reads the arrival airport's board, and starts a Live Activity 45 min before landing.

Links shared to the share extension that are not from Airbnb or Booking.com can be saved as an activity idea for the current trip or as a stay.

## Known limits

- iOS ends a Live Activity after 8 hours. With the default start 4 h before departure, flights longer than about 4 h lose the Live Activity before landing.
- AeroAPI's `cancelled` means FlightAware stopped tracking the flight, which is nearly always but not strictly an airline cancellation.
- The static Live Activity attributes cannot change, so a diversion shows the original destination code with the status "Diverted".
- Apple does not guarantee delivery of priority 10 pushes beyond a per-device budget; most updates go out with priority 5.
