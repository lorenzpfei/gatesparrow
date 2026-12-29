import type { FlightSnapshot } from "../domain/snapshot.ts";
import type { GateStatus } from "../domain/state.ts";
import { fetchText, localParts, minutesApart, splitIdent, type AirportSource } from "./shared.ts";

const ENDPOINT = "https://www.aicm.com.mx/pasajeros/vuelos";
const MAX_PAGES = 12;
const TIMEOUT_MS = 25_000;
const HOUR = 3600_000;
const MAX_MINUTES_APART = 180;

const gateStatuses: Record<string, GateStatus> = {
  CERRADO: "gate_closed",
};

const DELAYED = "DEMORADO";

const rowPattern = /<tr><td><img[^>]*\/><\/td><td>([^<]*)<\/td><td>\s*(\d{2}):(\d{2})<\/td><td[^>]*>[^<]*<\/td><td>[^<]*<\/td><td>([^<]*)<\/td><td><div[^>]*>([^<]*)<\/div><\/td><\/tr>/g;

async function fetchPages(query: string): Promise<string[]> {
  const page = (number: number) => fetchText(`${ENDPOINT}?da=d${query}&cpage=${number}`, {}, TIMEOUT_MS);
  const first = await page(1);
  const last = Math.min(MAX_PAGES, Math.max(1, ...[...first.matchAll(/cpage=(\d+)/g)].map((match) => Number(match[1]))));
  return [first, ...(await Promise.all(Array.from({ length: last - 1 }, (_, i) => page(i + 2))))];
}

export const aicm: AirportSource = {
  gateDayAhead: true,
  async departure(idents: string[], knownId: string | null, s: FlightSnapshot) {
    if (!s.scheduledOut || !s.origin?.timeZone) return null;
    const now = Date.now();
    const untilDeparture = Date.parse(s.scheduledOut) - now;
    const local = localParts(s.scheduledOut, s.origin.timeZone);
    // Rows carry no date, so a daily flight must not take over the gate of the same flight today.
    if (untilDeparture > 2 * HOUR && local.date !== localParts(new Date(now).toISOString(), s.origin.timeZone).date) return null;

    const wanted = new Set(knownId ? [knownId] : idents.filter((ident) => splitIdent(ident)));
    // The unfiltered board ends about an hour ahead. Filtered by airline it covers the whole day; a filter that matches a single flight is ignored by the site.
    const airlines = new Set([...wanted].slice(0, 2).map((ident) => splitIdent(ident)!.airline));
    const queries = untilDeparture < HOUR ? [""] : [...airlines].map((airline) => `&busca=${airline}`);
    for (const query of queries) {
      for (const html of await fetchPages(query)) {
        for (const [, code, hours, minutes, gate, status] of html.matchAll(rowPattern)) {
          const flight = code!.trim();
          if (!wanted.has(flight) || minutesApart(Number(hours) * 60 + Number(minutes), local.minutes) > MAX_MINUTES_APART) continue;
          return { id: flight, status: gateStatuses[status!.trim()] ?? null, gate: gate!.trim() || null, delayed: status!.trim() === DELAYED };
        }
      }
    }
    return null;
  },
};
