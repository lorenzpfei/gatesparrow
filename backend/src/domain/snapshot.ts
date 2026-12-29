export type AeroAirport = {
  code: string | null;
  code_icao?: string | null;
  code_iata?: string | null;
  code_lid?: string | null;
  timezone?: string | null;
  name?: string | null;
  city?: string | null;
};

export type AeroFlight = {
  ident: string;
  ident_icao?: string | null;
  ident_iata?: string | null;
  operator_iata?: string | null;
  codeshares_iata?: string[] | null;
  fa_flight_id: string;
  inbound_fa_flight_id?: string | null;
  origin?: AeroAirport | null;
  destination?: AeroAirport | null;
  gate_origin?: string | null;
  gate_destination?: string | null;
  terminal_origin?: string | null;
  terminal_destination?: string | null;
  baggage_claim?: string | null;
  scheduled_out?: string | null;
  estimated_out?: string | null;
  actual_out?: string | null;
  scheduled_off?: string | null;
  estimated_off?: string | null;
  actual_off?: string | null;
  scheduled_on?: string | null;
  estimated_on?: string | null;
  actual_on?: string | null;
  scheduled_in?: string | null;
  estimated_in?: string | null;
  actual_in?: string | null;
  departure_delay?: number | null;
  arrival_delay?: number | null;
  status?: string;
  cancelled?: boolean;
  diverted?: boolean;
  registration?: string | null;
  aircraft_type?: string | null;
  seats_cabin_first?: number | null;
  seats_cabin_business?: number | null;
  seats_cabin_coach?: number | null;
  route_distance?: number | null;
  filed_airspeed?: number | null;
  filed_altitude?: number | null;
};

export type Airport = {
  iata: string | null;
  icao: string | null;
  code: string | null;
  timeZone: string | null;
  name: string | null;
  city: string | null;
};

export type FlightSnapshot = {
  faFlightId: string;
  ident: string;
  identIata: string | null;
  operatorIata: string | null;
  codesharesIata: string[];
  inboundFaFlightId: string | null;
  origin: Airport | null;
  destination: Airport | null;
  gateOrigin: string | null;
  terminalOrigin: string | null;
  gateDestination: string | null;
  terminalDestination: string | null;
  baggageClaim: string | null;
  arrivalExit: string | null;
  baggageDelivering: boolean;
  scheduledOut: string | null;
  estimatedOut: string | null;
  actualOut: string | null;
  scheduledOff: string | null;
  estimatedOff: string | null;
  actualOff: string | null;
  scheduledOn: string | null;
  estimatedOn: string | null;
  actualOn: string | null;
  scheduledIn: string | null;
  estimatedIn: string | null;
  actualIn: string | null;
  statusText: string | null;
  cancelled: boolean;
  diverted: boolean;
  registration: string | null;
  aircraftType: string | null;
  seatsFirst: number | null;
  seatsBusiness: number | null;
  seatsCoach: number | null;
  routeDistanceMiles: number | null;
  filedAirspeedKnots: number | null;
  filedAltitudeFeet: number | null;
};

const ms = (iso: string | null): number | null => (iso ? Date.parse(iso) : null);

const toUtcIso = (value: string | null | undefined): string | null => {
  if (!value) return null;
  const parsed = Date.parse(value);
  return Number.isNaN(parsed) ? null : new Date(parsed).toISOString();
};

const blankToNull = (value: string | null | undefined): string | null => {
  const trimmed = value?.trim();
  return trimmed ? trimmed : null;
};

const positive = (value: number | null | undefined): number | null =>
  typeof value === "number" && Number.isFinite(value) && value > 0 ? value : null;

const normalizeAirport = (airport: AeroAirport | null | undefined): Airport | null =>
  airport
    ? {
        iata: blankToNull(airport.code_iata),
        icao: blankToNull(airport.code_icao),
        code: blankToNull(airport.code),
        timeZone: blankToNull(airport.timezone),
        name: blankToNull(airport.name),
        city: blankToNull(airport.city),
      }
    : null;

// FlightAware sometimes fills the arrival gate with the departure gate before the flight leaves.
const copiedOriginGate = (raw: AeroFlight): boolean =>
  !raw.actual_out && !raw.actual_off && !!blankToNull(raw.gate_destination) && blankToNull(raw.gate_destination) === blankToNull(raw.gate_origin);

export function normalize(raw: AeroFlight): FlightSnapshot {
  return {
    faFlightId: raw.fa_flight_id,
    ident: raw.ident,
    identIata: blankToNull(raw.ident_iata),
    operatorIata: blankToNull(raw.operator_iata),
    codesharesIata: raw.codeshares_iata ?? [],
    inboundFaFlightId: blankToNull(raw.inbound_fa_flight_id),
    origin: normalizeAirport(raw.origin),
    destination: normalizeAirport(raw.destination),
    gateOrigin: blankToNull(raw.gate_origin),
    terminalOrigin: blankToNull(raw.terminal_origin),
    gateDestination: copiedOriginGate(raw) ? null : blankToNull(raw.gate_destination),
    terminalDestination: blankToNull(raw.terminal_destination),
    baggageClaim: blankToNull(raw.baggage_claim),
    arrivalExit: null,
    baggageDelivering: false,
    scheduledOut: toUtcIso(raw.scheduled_out ?? raw.scheduled_off),
    estimatedOut: toUtcIso(raw.estimated_out),
    actualOut: toUtcIso(raw.actual_out),
    scheduledOff: toUtcIso(raw.scheduled_off),
    estimatedOff: toUtcIso(raw.estimated_off),
    actualOff: toUtcIso(raw.actual_off),
    scheduledOn: toUtcIso(raw.scheduled_on),
    estimatedOn: toUtcIso(raw.estimated_on),
    actualOn: toUtcIso(raw.actual_on),
    scheduledIn: toUtcIso(raw.scheduled_in ?? raw.scheduled_on),
    estimatedIn: toUtcIso(raw.estimated_in),
    actualIn: toUtcIso(raw.actual_in),
    statusText: blankToNull(raw.status),
    cancelled: raw.cancelled === true,
    diverted: raw.diverted === true,
    registration: blankToNull(raw.registration),
    aircraftType: blankToNull(raw.aircraft_type),
    seatsFirst: positive(raw.seats_cabin_first),
    seatsBusiness: positive(raw.seats_cabin_business),
    seatsCoach: positive(raw.seats_cabin_coach),
    routeDistanceMiles: positive(raw.route_distance),
    filedAirspeedKnots: positive(raw.filed_airspeed),
    filedAltitudeFeet: positive(raw.filed_altitude) === null ? null : raw.filed_altitude! * 100,
  };
}

export const expectedOutMs = (s: FlightSnapshot): number | null =>
  ms(s.actualOut) ?? ms(s.estimatedOut) ?? ms(s.scheduledOut);

export const expectedInMs = (s: FlightSnapshot): number | null =>
  ms(s.actualIn) ?? ms(s.estimatedIn) ?? ms(s.estimatedOn) ?? ms(s.scheduledIn);

export const departed = (s: FlightSnapshot): boolean => s.actualOut !== null || s.actualOff !== null;

export function delayMinutes(s: FlightSnapshot): number {
  const [scheduled, expected] = departed(s)
    ? [ms(s.scheduledIn), ms(s.actualIn) ?? ms(s.estimatedIn)]
    : [ms(s.scheduledOut), ms(s.estimatedOut)];
  if (scheduled === null || expected === null) return 0;
  return Math.round((expected - scheduled) / 60_000);
}

export function displayIdent(entered: string, s: FlightSnapshot): string {
  const wanted = entered.toUpperCase();
  return (s.codesharesIata ?? []).includes(wanted) ? wanted : (s.identIata ?? s.ident);
}

export { ms as isoToMs };

const DELIVERABLE_AFTER_DEPARTURE_MS = 3 * 3600_000;

export function deliverUntilMs(s: FlightSnapshot, now: number): number {
  const out = expectedOutMs(s);
  return !s.actualOut && out !== null && out > now ? out : now + DELIVERABLE_AFTER_DEPARTURE_MS;
}
