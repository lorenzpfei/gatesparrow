# Airport data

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
