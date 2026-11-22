import { expectedInMs, isoToMs, type FlightSnapshot } from "./snapshot.ts";

export function predictedDelayMinutes(
  s: FlightSnapshot,
  inbound: FlightSnapshot | null,
  minTurnaroundMinutes: number,
): number | null {
  if (!inbound || inbound.faFlightId !== s.inboundFaFlightId) return null;
  if (s.actualOut || s.actualOff || s.cancelled || inbound.cancelled) return null;

  const inboundIn = expectedInMs(inbound);
  const scheduledOut = isoToMs(s.scheduledOut);
  const expectedOut = isoToMs(s.estimatedOut) ?? scheduledOut;
  if (inboundIn === null || scheduledOut === null || expectedOut === null) return null;

  const ready = inboundIn + minTurnaroundMinutes * 60_000;
  if (ready <= expectedOut) return null;
  return Math.ceil((ready - scheduledOut) / 60_000);
}
