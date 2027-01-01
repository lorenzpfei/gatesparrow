# GateSparrow

A self-hosted flight and trip tracker for iPhone with Live Activities.

GateSparrow pairs a SwiftUI app for iOS 18 or later with a small Node.js backend that you host yourself. There is no App Store build and no public server. The app is available in English and German, was built for the author and a few friends, and is used on real trips.

<p align="center">
  <img src="docs/images/hero.webp" width="100%" alt="Trip timeline for today, Live Activity on the lock screen, flights list with friends">
</p>

## What it does

- **Live Activities:** Shows gate, boarding status, countdown, delay, and baggage belt on the lock screen, in the Dynamic Island, and in the Apple Watch Smart Stack. They start automatically 4 hours before departure.
- **Flight alerts:** Sends notifications for gate assignments and changes, boarding, delays, cancellations, diversions, and baggage belts.
- **Early delay warnings:** Follows the aircraft that will fly your flight up to two flights back. It shows where the plane is now and why you will be late, often before the airline announces a new time.
- **Airport boards:** Reads the airport's own flight board for 29 airports: 22 in Mexico (Mexico City plus 21 more), plus Frankfurt, Hong Kong, Doha, Vienna, Tokyo Haneda, Taipei, and Kingston. These boards often know gates or boarding earlier than flight data providers.
- **Trip timelines:** Puts flights, hotels, and activities in one timeline with free time, travel times between places, and local time zones. It opens at the current moment, and you can share a link from Airbnb, Booking.com, or an activity page to add an entry.
- **Friends' flights:** Follow someone else's flight by name, and turn on airport pickup to get a Live Activity for the landing. This costs about $0.04 per flight.
- **Offline flight map:** Shows day and night along the route and works offline. It displays your GPS position while on board, and that position never leaves the device.
- **Shared trips:** Invite others with a link to share a trip. Everyone gets their own account and seat.
- **Flight history:** Shows past flights on a globe with total distance and time on board.
- **Offline support:** Works offline using the last known data.
- **Monthly budget:** Caps spending on the FlightAware API. A typical flight of your own costs about $0.55, so FlightAware's $5 monthly credit covers about eight flights.

<table>
  <tr>
    <td width="33%" align="center"><img src="docs/images/detail.webp" alt="Flight map with day and night"><br><sub>Flight map with day and night</sub></td>
    <td width="33%" align="center"><img src="docs/images/delay.webp" alt="Delay reason and aircraft route"><br><sub>Delay reason and aircraft route</sub></td>
    <td width="33%" align="center"><img src="docs/images/past.webp" alt="History with globe"><br><sub>History with globe</sub></td>
  </tr>
</table>

## How it works

A Node.js backend (Fastify and Postgres, running on Vercel) polls flight data and pushes gate, status, and time updates to the iOS Live Activity via APNs. The iPhone app is built with SwiftUI for iOS 18 or later.

```text
backend/  Fastify, Postgres, scheduler, APNs client, CLI
ios/      SwiftUI app, widget, and share extension
docs/     Setup and reference details
```

## Set it up

What you need:

- A FlightAware AeroAPI key
- A Vercel project with a Neon Postgres database
- A paid Apple Developer membership for push notifications (an APNs key)
- A Mac with Xcode 26 and XcodeGen
- An iPhone with iOS 18 or later
- Optional: a Gemini API key (reads activity pages) and an AirLabs key (second source for delays)

Steps:

1. Deploy `backend/` to Vercel with the root directory set to `backend`, add a Neon database from the Vercel Marketplace, and set the variables from `backend/.env.example`. See `docs/backend.md` for details. Migrations run on the first request, and the per-minute cron requires a Vercel Pro plan.
2. Replace the author's identifiers `com.pfeitec` and team ID `M697FU479Y` with your own in `ios/project.yml`, `ios/Shared/FlightComponents.swift`, and `ios/Shared/SharedStayLink.swift`.
3. Replace the contact URL in the User-Agent in `backend/src/airports/shared.ts` and `ios/App/Aircraft.swift` with your own, so airports and Planespotters.net contact you instead of the author.
4. Run `brew install xcodegen`, run `cd ios && xcodegen`, open `GateSparrow.xcodeproj`, and run the app on your iPhone. Enter your backend URL and token in the app's settings.

To try it without spending API credit, run this in `backend/` to play a made-up sample scenario (a gate change through to arrival) through the real pipeline:

```sh
node --env-file=.env.local src/cli.ts replay fixtures/scenarios/gate-change.json --interval 20
```

## Good to know

- The airport boards and the Airbnb and Booking.com pages are not official APIs. They can change or stop working at any time, in which case the app falls back to FlightAware or to what you type in. Check the terms of each source before you use it, and keep request rates low.
- GateSparrow is not affiliated with any airline, airport, FlightAware, Airbnb, or Booking.com. Names and logos belong to their owners.
- Do not rely on this app alone to catch a flight; the airport's screens are what counts.
- This is a personal project. Issues are welcome, though answers may take a while.

## Documentation

- [docs/backend.md](docs/backend.md): running, scheduling, polling, and costs
- [docs/airports.md](docs/airports.md): airport boards
- [docs/api.md](docs/api.md): HTTP API
- [docs/ios.md](docs/ios.md): app, trips, and sharing

## Credits and license

Airport, airline, and aircraft data come from OpenFlights (Open Database License), map data from Natural Earth (public domain), flags from circle-flags (MIT), and aircraft photos at runtime from Planespotters.net with photographer credit. Details are in `THIRD_PARTY_NOTICES.md`.

The code is licensed under the MIT License; see `LICENSE`.
