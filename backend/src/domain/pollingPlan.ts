import { DONE_AFTER_IN_MS, type FlightState } from "./state.ts";
import { expectedOutMs, isoToMs, type FlightSnapshot } from "./snapshot.ts";

const MINUTE = 60_000;
const HOUR = 60 * MINUTE;

export const POLL_INTERVALS = {
  farOut: 24 * HOUR,
  dayBefore: 60 * MINUTE,
  hoursBefore: 10 * MINUTE,
  finalHour: 3 * MINUTE,
  airborne: 15 * MINUTE,
  approach: 5 * MINUTE,
  afterLanding: 5 * MINUTE,
  unresolved: 24 * HOUR,
};

export const INBOUND_WINDOW_MS = 6 * HOUR;
const APPROACH_WINDOW_MS = 45 * MINUTE;
const MIN_INTERVAL_MS = MINUTE;

export type BudgetLevel = "ok" | "throttled" | "exhausted";

type Step = { interval: number; boundary: number | null };

function step(s: FlightSnapshot, state: FlightState, now: number): Step | null {
  if (state === "done" || state === "cancelled") return null;

  if (state === "landed" || state === "at_gate" || s.actualOn) {
    const actualIn = isoToMs(s.actualIn);
    return { interval: POLL_INTERVALS.afterLanding, boundary: actualIn === null ? null : actualIn + DONE_AFTER_IN_MS };
  }

  if (s.actualOff) {
    const on = isoToMs(s.estimatedOn) ?? isoToMs(s.scheduledOn);
    if (on === null) return { interval: POLL_INTERVALS.airborne, boundary: null };
    const approachStart = on - APPROACH_WINDOW_MS;
    return now >= approachStart
      ? { interval: POLL_INTERVALS.approach, boundary: null }
      : { interval: POLL_INTERVALS.airborne, boundary: approachStart };
  }

  const out = expectedOutMs(s);
  if (out === null || s.actualOut) return { interval: POLL_INTERVALS.finalHour, boundary: null };

  const untilOut = out - now;
  if (untilOut > 24 * HOUR) return { interval: POLL_INTERVALS.farOut, boundary: out - 24 * HOUR };
  if (untilOut > 4 * HOUR) return { interval: POLL_INTERVALS.dayBefore, boundary: out - 4 * HOUR };
  if (untilOut > HOUR) return { interval: POLL_INTERVALS.hoursBefore, boundary: out - HOUR };
  return { interval: POLL_INTERVALS.finalHour, boundary: null };
}

export function pollInterval(s: FlightSnapshot, state: FlightState, now: number, budget: BudgetLevel): number | null {
  if (budget === "exhausted") return null;
  const next = step(s, state, now);
  if (!next) return null;
  const interval = budget === "throttled" ? next.interval * 2 : next.interval;
  const untilBoundary = next.boundary === null ? Infinity : next.boundary - now;
  return Math.max(MIN_INTERVAL_MS, Math.min(interval, untilBoundary));
}

export function nextPollAt(s: FlightSnapshot, state: FlightState, now: number, budget: BudgetLevel): Date | null {
  const interval = pollInterval(s, state, now, budget);
  return interval === null ? null : new Date(now + interval);
}

export function shouldPollInbound(s: FlightSnapshot, inbound: FlightSnapshot | null, now: number): boolean {
  if (!s.inboundFaFlightId || s.actualOut || s.cancelled) return false;
  if (inbound?.faFlightId === s.inboundFaFlightId && inbound.actualIn) return false;
  const out = expectedOutMs(s);
  return out !== null && out - now <= INBOUND_WINDOW_MS;
}
