import type { FlightSnapshot } from "../domain/snapshot.ts";
import type { GateStatus } from "../domain/state.ts";
import { fetchText, localParts, minutesApart, splitIdent, type AirportSource } from "./shared.ts";

const ENDPOINT = "https://www.aeropuertosgap.com.mx/es/?option=com_infovuelo&Itemid=746";
const MAX_MINUTES_APART = 180;

const gateStatuses: Record<string, GateStatus> = {
  BRD: "boarding",
  LSC: "boarding",
  OPE: "departed",
};

type Row = { number: string; date: string; minutes: number; gate: string | null; belt: string | null; remark: string };

const decode = (text: string) => text.replace(/&oacute;/g, "ó").replace(/&amp;/g, "&").trim();

function parseRows(html: string): Row[] {
  return html.split('class="togagent').slice(1).flatMap((block) => {
    const number = /class="bullet-td1"[^>]*>([^<]*)</.exec(block)?.[1]?.trim();
    const date = /class="td2 lineview">(\d{2})\/(\d{2})\/(\d{4})</.exec(block);
    const time = /class="td3 lineview">(\d{2}):(\d{2})/.exec(block);
    if (!number || !date || !time) return [];
    const field = (label: string) => decode(new RegExp(`${label}:</span>([^<]*)</td>`).exec(block)?.[1] ?? "") || null;
    return [{
      number,
      date: `${date[3]}-${date[2]}-${date[1]}`,
      minutes: Number(time[1]) * 60 + Number(time[2]),
      gate: field("puerta"),
      belt: field("cinta"),
      remark: field("Observaci&oacute;n") ?? "",
    }];
  });
}

async function findRow(iata: string, direction: "S" | "L", idents: string[], knownId: string | null, s: FlightSnapshot) {
  const departs = s.scheduledOut && s.origin?.timeZone ? localParts(s.scheduledOut, s.origin.timeZone) : null;
  const arrives = s.scheduledIn && s.destination?.timeZone ? localParts(s.scheduledIn, s.destination.timeZone) : null;
  const [local, opposite] = direction === "S" ? [departs, arrives] : [arrives, departs];
  if (!local) return null;
  const queries = knownId ? [knownId] : idents.flatMap((ident) => {
    const parts = splitIdent(ident);
    return parts ? [`${parts.airline} ${parts.number}`] : [];
  });
  for (const query of [...new Set(queries)]) {
    const body = new URLSearchParams({ codvuelo: query, MM_s_l: direction, MM_numero: "numero", iata });
    const rows = parseRows(await fetchText(ENDPOINT, { method: "POST", body }));
    // Between two GAP airports the site may return the other airport's entry, with that airport's gate, belt and time.
    const row = rows.find((r) => {
      const apart = minutesApart(r.minutes, local.minutes);
      return r.number === query && r.date === local.date && apart <= MAX_MINUTES_APART && (!opposite || apart <= minutesApart(r.minutes, opposite.minutes));
    });
    if (row) return { id: query, row };
  }
  return null;
}

export function gap(iata: string): AirportSource {
  return {
    async departure(idents: string[], knownId: string | null, s: FlightSnapshot) {
      const found = await findRow(iata, "S", idents, knownId, s);
      return found && { id: found.id, status: gateStatuses[found.row.remark] ?? null, gate: found.row.gate };
    },
    async arrival(idents: string[], knownId: string | null, s: FlightSnapshot) {
      const found = await findRow(iata, "L", idents, knownId, s);
      return found && { id: found.id, belt: found.row.belt, exit: null, baggageDelivering: false };
    },
  };
}
