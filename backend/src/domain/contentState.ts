import { displayIdent, isoToMs, type FlightSnapshot } from "./snapshot.ts";
import type { Observation } from "./diff.ts";
import { isEstimatedBoarding } from "./state.ts";

export type ContentState = {
  status: string;
  boardingEstimated: boolean;
  boardingAt: number | null;
  gateOrigin: string | null;
  gateOriginChanged: boolean;
  gateOriginPrevious: string | null;
  terminalOrigin: string | null;
  gateDestination: string | null;
  terminalDestination: string | null;
  baggageClaim: string | null;
  baggageDelivering: boolean;
  arrivalExit: string | null;
  checkedBags: boolean | null;
  scheduledOut: number | null;
  estimatedOut: number | null;
  actualOut: number | null;
  actualOff: number | null;
  estimatedOn: number | null;
  scheduledIn: number | null;
  estimatedIn: number | null;
  actualIn: number | null;
  delayMinutes: number;
  predictedDelayMinutes: number | null;
  delayExpected: boolean;
  progress: number | null;
  seats: string | null;
  boardingGroup: string | null;
};

export type TravelDetails = { seats: string[]; boarding_group: string | null; checked_bags: boolean | null };
export const NO_TRAVEL_DETAILS: TravelDetails = { seats: [], boarding_group: null, checked_bags: null };

export type ActivityAttributes = {
  ident: string;
  originIata: string;
  destinationIata: string;
  originTimeZone: string;
  destinationTimeZone: string;
  flightId: number;
};

const unixSeconds = (iso: string | null): number | null => {
  const value = isoToMs(iso);
  return value === null ? null : Math.floor(value / 1000);
};

export function flightProgress(s: FlightSnapshot, now: number): number | null {
  const off = isoToMs(s.actualOff);
  if (off === null) return null;
  if (s.actualOn) return 1;
  const on = isoToMs(s.estimatedOn) ?? isoToMs(s.scheduledOn);
  if (on === null || on <= off) return null;
  return Math.round(Math.min(1, Math.max(0, (now - off) / (on - off))) * 100) / 100;
}

export function buildContentState(
  o: Observation,
  previousGateOrigin: string | null,
  now: number,
  traveler: TravelDetails = NO_TRAVEL_DETAILS,
): ContentState {
  const s = o.snapshot;
  return {
    status: o.state,
    boardingEstimated: isEstimatedBoarding(o.state, o.gateStatus, o.boardingAt),
    boardingAt: o.boardingAt === null ? null : Math.floor(o.boardingAt / 1000),
    gateOrigin: s.gateOrigin,
    gateOriginChanged: previousGateOrigin !== null,
    gateOriginPrevious: previousGateOrigin,
    terminalOrigin: s.terminalOrigin,
    gateDestination: s.gateDestination,
    terminalDestination: s.terminalDestination,
    baggageClaim: s.baggageClaim,
    baggageDelivering: s.baggageDelivering ?? false,
    arrivalExit: s.arrivalExit ?? null,
    checkedBags: traveler.checked_bags,
    scheduledOut: unixSeconds(s.scheduledOut),
    estimatedOut: unixSeconds(s.estimatedOut),
    actualOut: unixSeconds(s.actualOut),
    actualOff: unixSeconds(s.actualOff),
    estimatedOn: unixSeconds(s.estimatedOn),
    scheduledIn: unixSeconds(s.scheduledIn),
    estimatedIn: unixSeconds(s.estimatedIn),
    actualIn: unixSeconds(s.actualIn),
    delayMinutes: o.delayMinutes,
    predictedDelayMinutes: o.predictedDelayMinutes,
    delayExpected: o.hasUntimedDelay,
    progress: flightProgress(s, now),
    seats: traveler.seats.length > 0 ? traveler.seats.join(" ") : null,
    boardingGroup: traveler.boarding_group,
  };
}

export function buildAttributes(flightId: number, enteredIdent: string, s: FlightSnapshot): ActivityAttributes {
  const code = (a: FlightSnapshot["origin"]) => a?.iata ?? a?.code ?? "???";
  return {
    ident: displayIdent(enteredIdent, s),
    originIata: code(s.origin),
    destinationIata: code(s.destination),
    originTimeZone: s.origin?.timeZone ?? "UTC",
    destinationTimeZone: s.destination?.timeZone ?? "UTC",
    flightId,
  };
}

export function sameDisplay(a: ContentState | null, b: ContentState): boolean {
  if (!a) return false;
  return (Object.keys(b) as (keyof ContentState)[]).every((key) => key === "progress" || a[key] === b[key]);
}
