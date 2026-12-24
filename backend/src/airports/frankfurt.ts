import type { FlightSnapshot } from "../domain/snapshot.ts";
import type { GateStatus } from "../domain/state.ts";
import { fetchText, splitIdent, type AirportSource } from "./shared.ts";

const MINUTE = 60_000;

const gateStatuses: Record<string, GateStatus> = {
  "Gate offen": "gate_open",
  Boarding: "boarding",
  Geschlossen: "gate_closed",
  "Position verlassen": "departed",
  Gestartet: "departed",
};

type Direction = "departures" | "arrivals";
type Entry = { id?: string; status?: string; gate?: string; bag?: string[]; ausgang?: string; terminal?: string };

function airportFlightId(direction: Direction, ident: string, scheduled: string | null): string | null {
  const parts = splitIdent(ident);
  if (!parts || !scheduled) return null;
  const day = new Intl.DateTimeFormat("en-CA", { timeZone: "Europe/Berlin", year: "numeric", month: "2-digit", day: "2-digit" })
    .format(new Date(scheduled))
    .replaceAll("-", "");
  return `${direction === "departures" ? "d" : "a"}${day}${parts.airline.toLowerCase()}${parts.number.padStart(3, "0")}`;
}

async function fetchEntry(direction: Direction, id: string): Promise<Entry | null> {
  const endpoint = `https://www.frankfurt-airport.com/de/_jcr_content.${direction}.suffix.json/filter.json`;
  // The plain URL is served from an edge cache for several minutes; a per-minute parameter bypasses it.
  const entry = JSON.parse(await fetchText(`${endpoint}?lang=de&id=${id}&t=${Math.floor(Date.now() / MINUTE)}`)) as Entry;
  return entry.id ? entry : null;
}

async function findEntry(direction: Direction, idents: string[], knownId: string | null, scheduled: string | null) {
  const ids = knownId ? [knownId] : [...new Set(idents.map((ident) => airportFlightId(direction, ident, scheduled)))];
  for (const id of ids) {
    if (!id) continue;
    const entry = await fetchEntry(direction, id);
    if (entry) return { id, entry };
  }
  return null;
}

export const frankfurt: AirportSource = {
  gateDayAhead: true,
  async terminal(idents: string[], s: FlightSnapshot) {
    const found = await findEntry("departures", idents, null, s.scheduledOut);
    return found?.entry.terminal?.trim() || null;
  },
  async departure(idents: string[], knownId: string | null, s: FlightSnapshot) {
    const found = await findEntry("departures", idents, knownId, s.scheduledOut);
    if (!found) return null;
    return { id: found.id, status: gateStatuses[found.entry.status ?? ""] ?? null, gate: found.entry.gate?.trim() || null };
  },
  async arrival(idents: string[], knownId: string | null, s: FlightSnapshot) {
    const found = await findEntry("arrivals", idents, knownId, s.scheduledIn);
    if (!found) return null;
    const belts = (found.entry.bag ?? []).map((belt) => belt.trim()).filter(Boolean);
    return {
      id: found.id,
      belt: belts.length > 0 ? belts.join("/") : null,
      exit: found.entry.ausgang?.trim() || null,
      baggageDelivering: found.entry.status === "Gepäckausgabe",
    };
  },
};
