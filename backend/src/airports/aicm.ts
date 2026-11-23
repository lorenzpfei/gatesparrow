import type { FlightSnapshot } from "../domain/snapshot.ts";
import type { GateStatus } from "../domain/state.ts";
import { fetchText, localParts, minutesApart, splitIdent, type AirportSource } from "./shared.ts";

const ENDPOINT = "https://www.aicm.com.mx/pasajeros/vuelos";
const MAX_PAGES = 6;
const MAX_MINUTES_APART = 180;

const gateStatuses: Record<string, GateStatus> = {
  CERRADO: "gate_closed",
};

const rowPattern = /<tr><td><img[^>]*\/><\/td><td>([^<]*)<\/td><td>\s*(\d{2}):(\d{2})<\/td><td[^>]*>[^<]*<\/td><td>[^<]*<\/td><td>([^<]*)<\/td><td><div[^>]*>([^<]*)<\/div><\/td><\/tr>/g;

export const aicm: AirportSource = {
  async departure(idents: string[], knownId: string | null, s: FlightSnapshot) {
    if (!s.scheduledOut || !s.origin?.timeZone) return null;
    const local = localParts(s.scheduledOut, s.origin.timeZone);
    const wanted = new Set(knownId ? [knownId] : idents.filter((ident) => splitIdent(ident)));
    for (let page = 1; page <= MAX_PAGES; page++) {
      const html = await fetchText(`${ENDPOINT}?da=d&cpage=${page}`);
      for (const [, code, hours, minutes, gate, status] of html.matchAll(rowPattern)) {
        const flight = code!.trim();
        if (!wanted.has(flight) || minutesApart(Number(hours) * 60 + Number(minutes), local.minutes) > MAX_MINUTES_APART) continue;
        return { id: flight, status: gateStatuses[status!.trim()] ?? null, gate: gate!.trim() || null };
      }
      if (!html.includes(`cpage=${page + 1}`)) return null;
    }
    return null;
  },
};
