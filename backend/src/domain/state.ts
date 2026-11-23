import { expectedOutMs, isoToMs, type FlightSnapshot } from "./snapshot.ts";

export type FlightState =
  | "scheduled"
  | "boarding_window"
  | "boarding"
  | "gate_closed"
  | "departed"
  | "airborne"
  | "landed"
  | "at_gate"
  | "done"
  | "cancelled"
  | "diverted";

const MINUTE = 60_000;
export const BOARDING_WINDOW_MS = 45 * MINUTE;
export const BOARDING_STARTS_MS = 30 * MINUTE;
export const GATE_CLOSES_MS = 15 * MINUTE;
export const DONE_AFTER_IN_MS = 30 * MINUTE;

export function deriveState(s: FlightSnapshot, now: number): FlightState {
  const actualIn = isoToMs(s.actualIn);
  if (actualIn !== null && now >= actualIn + DONE_AFTER_IN_MS) return "done";
  if (s.cancelled) return "cancelled";
  if (s.diverted) return "diverted";
  if (actualIn !== null) return "at_gate";
  if (s.actualOn) return "landed";
  if (s.actualOff) return "airborne";
  if (s.actualOut) return "departed";
  const out = expectedOutMs(s);
  if (out !== null && now >= out - GATE_CLOSES_MS) return "gate_closed";
  if (out !== null && now >= out - BOARDING_STARTS_MS) return "boarding";
  if (out !== null && now >= out - BOARDING_WINDOW_MS) return "boarding_window";
  return "scheduled";
}

export const isTerminal = (state: FlightState): boolean => state === "done" || state === "cancelled";
