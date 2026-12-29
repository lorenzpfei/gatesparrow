import { departed, expectedInMs, expectedOutMs, isoToMs, type FlightSnapshot } from "./snapshot.ts";

const MINUTE = 60_000;

export function arrivalMs(leg: FlightSnapshot, now: number): number | null {
  const expectedIn = expectedInMs(leg);
  if (expectedIn === null || leg.actualIn) return expectedIn;
  if (departed(leg)) return Math.max(expectedIn, now);
  const expectedOut = expectedOutMs(leg);
  return expectedOut === null ? expectedIn : Math.max(expectedIn, now + expectedIn - expectedOut);
}

export function withPreviousLeg(inbound: FlightSnapshot, previousLeg: FlightSnapshot | null, minTurnaroundMinutes: number, now: number): FlightSnapshot {
  if (!previousLeg || previousLeg.faFlightId !== inbound.inboundFaFlightId || previousLeg.cancelled || departed(inbound)) return inbound;
  const arrival = arrivalMs(previousLeg, now);
  const out = expectedOutMs(inbound);
  const expectedIn = expectedInMs(inbound);
  if (arrival === null || out === null || expectedIn === null) return inbound;
  const ready = arrival + minTurnaroundMinutes * MINUTE;
  if (ready <= out) return inbound;
  return { ...inbound, estimatedOut: new Date(ready).toISOString(), estimatedIn: new Date(expectedIn + ready - out).toISOString() };
}

export function predictedDelayMinutes(
  s: FlightSnapshot,
  inbound: FlightSnapshot | null,
  minTurnaroundMinutes: number,
  now: number,
): number | null {
  if (!inbound || inbound.faFlightId !== s.inboundFaFlightId) return null;
  if (s.actualOut || s.actualOff || s.cancelled || inbound.cancelled) return null;

  const inboundIn = arrivalMs(inbound, now);
  const scheduledOut = isoToMs(s.scheduledOut);
  const expectedOut = isoToMs(s.estimatedOut) ?? scheduledOut;
  if (inboundIn === null || scheduledOut === null || expectedOut === null) return null;

  const ready = inboundIn + minTurnaroundMinutes * MINUTE;
  if (ready <= expectedOut) return null;
  return Math.ceil((ready - scheduledOut) / MINUTE);
}
