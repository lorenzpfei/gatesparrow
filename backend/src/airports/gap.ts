import type { FlightSnapshot } from "../domain/snapshot.ts";
import type { GateStatus } from "../domain/state.ts";
import { fetchText, localParts, minutesApart, splitIdent, type AirportSource } from "./shared.ts";

const ENDPOINT = "https://www.aeropuertosgap.com.mx/es/?option=com_infovuelo&Itemid=746";
const PAGE_SIZE = 20;
const MAX_PAGES = 15;
const MAX_MINUTES_APART = 180;

const gateStatuses: Record<string, GateStatus> = {
  BRD: "boarding",
  LSC: "boarding",
  CLS: "gate_closed",
  OPE: "departed",
};

const DELAYED = "RET";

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

// The search by flight number returns only one entry for a flight between two GAP airports, possibly the other airport's. The list per airport has both.
async function findRow(iata: string, direction: "S" | "L", idents: string[], knownId: string | null, scheduled: string | null, timeZone: string | null) {
  if (!scheduled || !timeZone) return null;
  const local = localParts(scheduled, timeZone);
  const numbers = knownId ? [knownId] : idents.flatMap((ident) => {
    const parts = splitIdent(ident);
    return parts ? [`${parts.airline} ${parts.number}`] : [];
  });
  const latest = `${local.date} ${String(local.minutes + MAX_MINUTES_APART).padStart(4, "0")}`;
  for (let page = 0; page < MAX_PAGES; page++) {
    const body = new URLSearchParams({ iata, MM_s_l: direction, MM_noNumero: "noNumero", compania_asoc: "", proc_dest: "", fecha_programada: "-1", orderBy: "fecha_programada" });
    const rows = parseRows(await fetchText(`${ENDPOINT}&task=2&initLimit=${page}`, { method: "POST", body }));
    const row = rows.find((r) => numbers.includes(r.number) && r.date === local.date && minutesApart(r.minutes, local.minutes) <= MAX_MINUTES_APART);
    if (row) return { id: row.number, row };
    const last = rows.at(-1);
    if (!last || rows.length < PAGE_SIZE || `${last.date} ${String(last.minutes).padStart(4, "0")}` > latest) return null;
  }
  return null;
}

export function gap(iata: string): AirportSource {
  return {
    gateDayAhead: true,
    async departure(idents: string[], knownId: string | null, s: FlightSnapshot) {
      const found = await findRow(iata, "S", idents, knownId, s.scheduledOut, s.origin?.timeZone ?? null);
      return found && { id: found.id, status: gateStatuses[found.row.remark] ?? null, gate: found.row.gate, delayed: found.row.remark === DELAYED };
    },
    async arrival(idents: string[], knownId: string | null, s: FlightSnapshot) {
      const found = await findRow(iata, "L", idents, knownId, s.scheduledIn, s.destination?.timeZone ?? null);
      return found && { id: found.id, belt: found.row.belt, exit: null, baggageDelivering: false };
    },
  };
}
