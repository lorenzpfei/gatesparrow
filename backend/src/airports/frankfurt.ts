import { displayIdent, expectedOutMs, type FlightSnapshot } from "../domain/snapshot.ts";
import type { GateStatus } from "../domain/state.ts";

const ENDPOINT = "https://www.frankfurt-airport.com/de/_jcr_content.departures.suffix.json/filter.json";
const TIMEOUT_MS = 5_000;
const MINUTE = 60_000;
const WINDOW_BEFORE_OUT_MS = 60 * MINUTE;
const WINDOW_AFTER_OUT_MS = 60 * MINUTE;

const statuses: Record<string, GateStatus> = {
  "Gate offen": "gate_open",
  Boarding: "boarding",
  Geschlossen: "gate_closed",
  "Position verlassen": "departed",
  Gestartet: "departed",
};

export function inGateStatusWindow(s: FlightSnapshot, now: number): boolean {
  const out = expectedOutMs(s);
  return s.origin?.iata === "FRA" && !s.actualOut && !s.cancelled && out !== null
    && now >= out - WINDOW_BEFORE_OUT_MS && now <= out + WINDOW_AFTER_OUT_MS;
}

function airportFlightId(ident: string, scheduledOut: string | null): string | null {
  const match = /^([A-Z0-9]{2})(\d{1,4})$/.exec(ident);
  if (!match || !scheduledOut) return null;
  const day = new Intl.DateTimeFormat("en-CA", { timeZone: "Europe/Berlin", year: "numeric", month: "2-digit", day: "2-digit" })
    .format(new Date(scheduledOut))
    .replaceAll("-", "");
  return `d${day}${match[1]!.toLowerCase()}${match[2]!.padStart(3, "0")}`;
}

type Entry = { status: string; gate: string | null };

async function fetchEntry(id: string): Promise<Entry | null> {
  // The plain URL is served from an edge cache for several minutes; a per-minute parameter bypasses it.
  const response = await fetch(`${ENDPOINT}?lang=de&id=${id}&t=${Math.floor(Date.now() / MINUTE)}`, {
    headers: { accept: "application/json", "user-agent": "GateSparrow/1.0 (+https://github.com/lorenzpfei)" },
    signal: AbortSignal.timeout(TIMEOUT_MS),
  });
  if (!response.ok) throw new Error(`Frankfurt airport responded ${response.status}`);
  const entry = (await response.json()) as { id?: string; status?: string; gate?: string };
  return entry.id ? { status: entry.status ?? "", gate: entry.gate?.trim() || null } : null;
}

export async function frankfurtGateStatus(
  knownId: string | null,
  enteredIdent: string,
  s: FlightSnapshot,
): Promise<{ id: string; status: GateStatus | null; gate: string | null } | null> {
  const idents = [displayIdent(enteredIdent, s), s.identIata, ...(s.codesharesIata ?? [])];
  const ids = knownId ? [knownId] : [...new Set(idents.map((ident) => ident && airportFlightId(ident, s.scheduledOut)))];
  for (const id of ids) {
    if (!id) continue;
    const entry = await fetchEntry(id);
    if (entry) return { id, status: statuses[entry.status] ?? null, gate: entry.gate };
  }
  return null;
}
