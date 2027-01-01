# API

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
