import type { FlightSnapshot } from "../domain/snapshot.ts";
import type { GateStatus } from "../domain/state.ts";
import { fetchText, localParts, minutesApart, splitIdent, type AirportSource } from "./shared.ts";

const ENDPOINT = "https://www.asur.com.mx/api/flights";
const MAX_MINUTES_APART = 180;

const gateStatuses: Record<string, GateStatus> = {
  "Ir a puerta": "gate_open",
  Cerrando: "boarding",
  Despegado: "departed",
};

type Row = { NUMEROVUELO?: string; SCHEDULE?: string; ESTATUS?: string };

export function asur(airport: string): AirportSource {
  return {
    async departure(idents: string[], knownId: string | null, s: FlightSnapshot) {
      if (!s.scheduledOut || !s.origin?.timeZone) return null;
      const local = localParts(s.scheduledOut, s.origin.timeZone);
      const numbers = knownId ? [knownId] : idents.flatMap((ident) => splitIdent(ident)?.number ?? []);
      for (const number of [...new Set(numbers)]) {
        const query = new URLSearchParams({ sEcho: "1", iDisplayStart: "0", iDisplayLength: "50", Airport: airport, Flight: "salidas", FlightNumber: number });
        const { aaData } = JSON.parse(await fetchText(`${ENDPOINT}?${query}`)) as { aaData?: Row[] };
        const row = (aaData ?? []).find((r) => {
          const match = /^(\d{4}-\d{2}-\d{2})T(\d{2}):(\d{2})/.exec(r.SCHEDULE ?? "");
          return r.NUMEROVUELO?.trim() === number && match?.[1] === local.date
            && minutesApart(Number(match[2]) * 60 + Number(match[3]), local.minutes) <= MAX_MINUTES_APART;
        });
        if (row) return { id: number, status: gateStatuses[row.ESTATUS?.trim() ?? ""] ?? null, gate: null };
      }
      return null;
    },
  };
}
