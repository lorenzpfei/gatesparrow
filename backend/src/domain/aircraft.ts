import { arrivalMs, withPreviousLeg } from "./inbound.ts";
import { departed, expectedOutMs, isoToMs, type FlightSnapshot } from "./snapshot.ts";

export type AircraftLeg = {
  ident: string;
  originCity: string;
  destinationCity: string;
  originTimeZone: string;
  destinationTimeZone: string;
  status: "waiting" | "airborne" | "landed";
  out: string;
  in: string;
};

const cityOf = (airport: FlightSnapshot["origin"]): string => airport?.city ?? airport?.iata ?? airport?.code ?? "???";

function leg(s: FlightSnapshot, now: number): AircraftLeg | null {
  const landedAt = isoToMs(s.actualIn) ?? isoToMs(s.actualOn);
  const expectedOut = expectedOutMs(s);
  const out = isoToMs(s.actualOut) ?? isoToMs(s.actualOff) ?? (expectedOut === null ? null : Math.max(expectedOut, now));
  const arrival = landedAt ?? arrivalMs(s, now);
  if (out === null || arrival === null) return null;
  return {
    ident: s.identIata ?? s.ident,
    originCity: cityOf(s.origin),
    destinationCity: cityOf(s.destination),
    originTimeZone: s.origin?.timeZone ?? "UTC",
    destinationTimeZone: s.destination?.timeZone ?? "UTC",
    status: landedAt !== null ? "landed" : s.actualOff ? "airborne" : "waiting",
    out: new Date(out).toISOString(),
    in: new Date(arrival).toISOString(),
  };
}

export function aircraftLegs(s: FlightSnapshot, inbound: FlightSnapshot | null, previousLeg: FlightSnapshot | null, minTurnaroundMinutes: number, now: number): AircraftLeg[] {
  if (!inbound || inbound.faFlightId !== s.inboundFaFlightId || inbound.cancelled || departed(s) || s.cancelled) return [];
  const isPreviousRelevant = previousLeg !== null && previousLeg.faFlightId === inbound.inboundFaFlightId && !previousLeg.cancelled && !departed(inbound);
  const legs = [isPreviousRelevant ? leg(previousLeg, now) : null, leg(withPreviousLeg(inbound, previousLeg, minTurnaroundMinutes, now), now)];
  return legs.filter((entry) => entry !== null);
}
