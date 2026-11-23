import { displayIdent, expectedOutMs, isoToMs, type FlightSnapshot } from "../domain/snapshot.ts";
import type { GateStatus } from "../domain/state.ts";

const TIMEOUT_MS = 5_000;
const MINUTE = 60_000;
const DEPARTURE_WINDOW_BEFORE_MS = 60 * MINUTE;
const DEPARTURE_WINDOW_AFTER_MS = 60 * MINUTE;
const ARRIVAL_WINDOW_BEFORE_MS = 60 * MINUTE;
const ARRIVAL_WINDOW_AFTER_IN_MS = 60 * MINUTE;
const ARRIVAL_WINDOW_WITHOUT_IN_MS = 3 * 60 * MINUTE;

const gateStatuses: Record<string, GateStatus> = {
  "Gate offen": "gate_open",
  Boarding: "boarding",
  Geschlossen: "gate_closed",
  "Position verlassen": "departed",
  Gestartet: "departed",
};

type Direction = "departures" | "arrivals";

type Entry = { status: string; gate: string | null; belts: string[]; exit: string | null };

export type DepartureData = { id: string; status: GateStatus | null; gate: string | null };
export type ArrivalData = { id: string; belt: string | null; exit: string | null; baggageDelivering: boolean };

export function inDepartureWindow(s: FlightSnapshot, now: number): boolean {
  const out = expectedOutMs(s);
  return s.origin?.iata === "FRA" && !s.actualOut && !s.cancelled && out !== null
    && now >= out - DEPARTURE_WINDOW_BEFORE_MS && now <= out + DEPARTURE_WINDOW_AFTER_MS;
}

export function inArrivalWindow(s: FlightSnapshot, now: number): boolean {
  const landing = isoToMs(s.actualOn) ?? isoToMs(s.estimatedOn) ?? isoToMs(s.scheduledOn) ?? isoToMs(s.scheduledIn);
  const actualIn = isoToMs(s.actualIn);
  if (s.destination?.iata !== "FRA" || s.cancelled || s.diverted || landing === null || now < landing - ARRIVAL_WINDOW_BEFORE_MS) return false;
  return actualIn === null ? now <= landing + ARRIVAL_WINDOW_WITHOUT_IN_MS : now <= actualIn + ARRIVAL_WINDOW_AFTER_IN_MS;
}

function airportFlightId(direction: Direction, ident: string, scheduled: string | null): string | null {
  const match = /^([A-Z0-9]{2})(\d{1,4})$/.exec(ident);
  if (!match || !scheduled) return null;
  const day = new Intl.DateTimeFormat("en-CA", { timeZone: "Europe/Berlin", year: "numeric", month: "2-digit", day: "2-digit" })
    .format(new Date(scheduled))
    .replaceAll("-", "");
  return `${direction === "departures" ? "d" : "a"}${day}${match[1]!.toLowerCase()}${match[2]!.padStart(3, "0")}`;
}

async function fetchEntry(direction: Direction, id: string): Promise<Entry | null> {
  const endpoint = `https://www.frankfurt-airport.com/de/_jcr_content.${direction}.suffix.json/filter.json`;
  // The plain URL is served from an edge cache for several minutes; a per-minute parameter bypasses it.
  const response = await fetch(`${endpoint}?lang=de&id=${id}&t=${Math.floor(Date.now() / MINUTE)}`, {
    headers: { accept: "application/json", "user-agent": "GateSparrow/1.0 (+https://github.com/lorenzpfei)" },
    signal: AbortSignal.timeout(TIMEOUT_MS),
  });
  if (!response.ok) throw new Error(`Frankfurt airport responded ${response.status}`);
  const entry = (await response.json()) as { id?: string; status?: string; gate?: string; bag?: string[]; ausgang?: string };
  if (!entry.id) return null;
  return {
    status: entry.status ?? "",
    gate: entry.gate?.trim() || null,
    belts: (entry.bag ?? []).map((belt) => belt.trim()).filter(Boolean),
    exit: entry.ausgang?.trim() || null,
  };
}

async function findEntry(direction: Direction, knownId: string | null, enteredIdent: string, s: FlightSnapshot, scheduled: string | null) {
  const idents = [displayIdent(enteredIdent, s), s.identIata, ...(s.codesharesIata ?? [])];
  const ids = knownId ? [knownId] : [...new Set(idents.map((ident) => ident && airportFlightId(direction, ident, scheduled)))];
  for (const id of ids) {
    if (!id) continue;
    const entry = await fetchEntry(direction, id);
    if (entry) return { id, entry };
  }
  return null;
}

export async function frankfurtDeparture(knownId: string | null, enteredIdent: string, s: FlightSnapshot): Promise<DepartureData | null> {
  const found = await findEntry("departures", knownId, enteredIdent, s, s.scheduledOut);
  return found && { id: found.id, status: gateStatuses[found.entry.status] ?? null, gate: found.entry.gate };
}

export async function frankfurtArrival(knownId: string | null, enteredIdent: string, s: FlightSnapshot): Promise<ArrivalData | null> {
  const found = await findEntry("arrivals", knownId, enteredIdent, s, s.scheduledIn);
  if (!found) return null;
  const { entry } = found;
  return {
    id: found.id,
    belt: entry.belts.length > 0 ? entry.belts.join("/") : null,
    exit: entry.exit,
    baggageDelivering: entry.status === "Gepäckausgabe",
  };
}
