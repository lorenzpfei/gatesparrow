import { airportInfo } from "./airportData.ts";
import type { AeroAirport, AeroFlight } from "./snapshot.ts";

export type ScheduledFlight = {
  ident: string;
  ident_icao: string | null;
  ident_iata: string | null;
  actual_ident: string | null;
  actual_ident_icao: string | null;
  actual_ident_iata: string | null;
  aircraft_type: string | null;
  scheduled_out: string;
  scheduled_in: string;
  origin: string;
  origin_icao: string | null;
  origin_iata: string | null;
  destination: string;
  destination_icao: string | null;
  destination_iata: string | null;
  fa_flight_id: string | null;
  seats_cabin_first?: number | null;
  seats_cabin_business?: number | null;
  seats_cabin_coach?: number | null;
};

const SCHEDULE_PREFIX = "schedule:";
const MINUTE = 60_000;
const DAY = 24 * 60 * MINUTE;
const SCHEDULE_LOOKBACK_MS = 90 * DAY;
const SCHEDULE_LOOKAHEAD_MS = 365 * DAY;

export const isScheduleKey = (id: string | null | undefined): boolean => !!id?.startsWith(SCHEDULE_PREFIX);

export function scheduleWindow(date: string, now: number): { start: Date; end: Date } | null {
  const dayStart = Date.parse(`${date}T00:00:00Z`);
  const start = Math.max(dayStart - 14 * 60 * MINUTE, now - SCHEDULE_LOOKBACK_MS + DAY);
  const end = Math.min(dayStart + DAY + 14 * 60 * MINUTE, now + SCHEDULE_LOOKAHEAD_MS - DAY);
  return start < end ? { start: new Date(start), end: new Date(end) } : null;
}

const airport = (code: string, icao: string | null, iata: string | null): AeroAirport => {
  const info = airportInfo(iata, icao, code);
  return { code, code_icao: icao, code_iata: iata, timezone: info?.timeZone ?? null, name: info?.name ?? null, city: info?.city ?? null };
};

export function scheduledAsFlight(e: ScheduledFlight): AeroFlight {
  const codeshare = !!e.actual_ident;
  return {
    ident: e.actual_ident ?? e.ident,
    ident_icao: codeshare ? e.actual_ident_icao : e.ident_icao,
    ident_iata: codeshare ? e.actual_ident_iata : e.ident_iata,
    codeshares_iata: codeshare && e.ident_iata ? [e.ident_iata] : [],
    fa_flight_id: `${SCHEDULE_PREFIX}${e.ident}:${e.origin}:${e.scheduled_out}`,
    origin: airport(e.origin, e.origin_icao, e.origin_iata),
    destination: airport(e.destination, e.destination_icao, e.destination_iata),
    scheduled_out: e.scheduled_out,
    scheduled_in: e.scheduled_in,
    aircraft_type: e.aircraft_type,
    seats_cabin_first: e.seats_cabin_first ?? null,
    seats_cabin_business: e.seats_cabin_business ?? null,
    seats_cabin_coach: e.seats_cabin_coach ?? null,
  };
}
