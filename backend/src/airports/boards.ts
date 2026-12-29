import type { FlightSnapshot } from "../domain/snapshot.ts";
import type { GateStatus } from "../domain/state.ts";
import { fetchText, localParts, type AirportSource } from "./shared.ts";

type Direction = "departures" | "arrivals";
type Entry = { flights: string[]; scheduled: number; status: string; gate?: string | null; belt?: string | null };
type Board = (direction: Direction, scheduled: string) => Promise<Entry[]>;

const HOUR = 3600_000;
const MAX_APART_MS = 3 * HOUR;
const SLOW_TIMEOUT_MS = 25_000;

const withoutLeadingZeros = (flight: string) => flight.replaceAll(" ", "").replace(/^([A-Z]{3}|[A-Z0-9]{2})0*(?=\d)/, "$1");

export function gateStatus(status: string): GateStatus | null {
  if (/(gate|boarding) ?(closed|complete)/i.test(status)) return "gate_closed";
  if (/\bdep|departed|airborne/i.test(status)) return "departed";
  if (/boarding soon|go to gate|gate open/i.test(status)) return "gate_open";
  return /boarding|(final|last) call/i.test(status) ? "boarding" : null;
}

function source(load: Board, directions: Direction[]): AirportSource {
  const find = async (direction: Direction, idents: string[], s: FlightSnapshot, scheduled: string | null) => {
    if (!scheduled) return null;
    const wanted = new Set([s.ident, ...idents].map(withoutLeadingZeros));
    const entry = (await load(direction, scheduled)).find((e) =>
      Math.abs(e.scheduled - Date.parse(scheduled)) <= MAX_APART_MS && e.flights.some((flight) => wanted.has(withoutLeadingZeros(flight))));
    return entry && { id: withoutLeadingZeros(entry.flights[0]!), entry };
  };
  return {
    gateDayAhead: true,
    async departure(idents, _knownId, s) {
      const found = await find("departures", idents, s, s.scheduledOut);
      return found ? { id: found.id, status: gateStatus(found.entry.status), gate: found.entry.gate?.trim() || null, delayed: /delay/i.test(found.entry.status) } : null;
    },
    ...(directions.includes("arrivals") && {
      async arrival(idents: string[], _knownId: string | null, s: FlightSnapshot) {
        const found = await find("arrivals", idents, s, s.scheduledIn);
        return found ? { id: found.id, belt: found.entry.belt?.trim() || null, exit: null, baggageDelivering: /(first|last) bag|bags delivered/i.test(found.entry.status) } : null;
      },
    }),
  };
}

type HongKongDay = { date: string; list: { time: string; flight: { no: string }[]; status: string; gate?: string; baggage?: string }[] };

export const hongKong = source(async (direction, scheduled) => {
  const { date } = localParts(scheduled, "Asia/Hong_Kong");
  const query = new URLSearchParams({ span: "1", date, lang: "en", cargo: "false", arrival: String(direction === "arrivals") });
  const days = JSON.parse(await fetchText(`https://www.hongkongairport.com/flightinfo-rest/rest/flights?${query}`)) as HongKongDay[];
  return days.flatMap((day) => day.list.map((row) => ({
    flights: row.flight.map((flight) => flight.no),
    scheduled: Date.parse(`${day.date}T${row.time}:00+08:00`),
    status: row.status,
    gate: row.gate,
    belt: row.baggage,
  })));
}, ["departures", "arrivals"]);

type DohaRow = { flightNumber: string; SharedFlightNumber: string | null; scheduledTime: string; gateNoGeneral?: string | null; BaggageBelt?: string | null; lang: { en: { flightStatus: string | null } } };
const known = (value: string | null | undefined) => (value === "NA" ? null : value);

export const doha = source(async (direction) => {
  const { flights } = JSON.parse(await fetchText(`https://dohahamadairport.com/webservices/fids?type=${direction}`, {}, SLOW_TIMEOUT_MS)) as { flights: DohaRow[] };
  return flights.map((row) => ({
    flights: [row.flightNumber, row.SharedFlightNumber ?? ""],
    scheduled: Number(row.scheduledTime) * 1000,
    status: row.lang.en.flightStatus ?? "",
    gate: known(row.gateNoGeneral),
    belt: known(row.BaggageBelt),
  }));
}, ["departures", "arrivals"]);

type ViennaRow = { fn: string; scheduledatetime: string; gate: string | null; status: { description: string | null } | null; codeshares: { fn: string }[] };

export const vienna = source(async () => {
  const { monitor } = JSON.parse(await fetchText("https://www.viennaairport.com/jart/prj3/va/data/flights/out.json")) as { monitor: { departure: ViennaRow[] } };
  return monitor.departure.map((row) => ({
    flights: [row.fn, ...row.codeshares.map((codeshare) => codeshare.fn)],
    scheduled: Date.parse(row.scheduledatetime),
    status: row.status?.description ?? "",
    gate: row.gate,
  }));
}, ["departures"]);

type HanedaRow = {
  航空会社: { ＡＬコード: string; 便名: string }[];
  定刻: string;
  ゲート英名称: string;
  ゲート番号コード: string;
  備考英名称: string;
  備考訳名称: { en: string };
};

export const haneda = source(async () => {
  const boards = await Promise.all(["dms", "int"].map((kind) => fetchText(`https://tokyo-haneda.com/app_resource/flight/data/${kind}/hdacfdep.json`)));
  return boards.flatMap((board) => (JSON.parse(board.replace(/^\uFEFF/, "")) as { flight_info: HanedaRow[] }).flight_info).map((row) => ({
    flights: row.航空会社.map((airline) => `${airline.ＡＬコード}${airline.便名}`),
    scheduled: Date.parse(`${row.定刻.replaceAll("/", "-").replace(" ", "T")}+09:00`),
    status: row.備考訳名称.en || row.備考英名称,
    gate: row.ゲート英名称 || row.ゲート番号コード,
  }));
}, ["departures"]);

export const taipei = source(async () => {
  const lines = (await fetchText("https://www.taoyuan-airport.com/uploads/flightx/a_flight_v4.txt")).split("\n").map((line) => line.split(","));
  return lines.filter((fields) => fields[1] === "D").map((fields) => ({
    flights: [`${fields[2]!.trim()}${fields[4]!.trim()}`],
    scheduled: Date.parse(`${fields[6]!.replaceAll("/", "-")}T${fields[7]}+08:00`),
    status: fields[13] ?? "",
    gate: fields[5],
  }));
}, ["departures"]);
