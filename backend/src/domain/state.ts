import { expectedOutMs, isoToMs, type FlightSnapshot } from "./snapshot.ts";

export type FlightState =
  | "scheduled"
  | "boarding_window"
  | "gate_open"
  | "boarding"
  | "gate_closed"
  | "departed"
  | "airborne"
  | "landed"
  | "at_gate"
  | "done"
  | "cancelled"
  | "diverted";

export type GateStatus = "gate_open" | "boarding" | "gate_closed" | "departed";

const MINUTE = 60_000;
export const BOARDING_WINDOW_MS = 45 * MINUTE;
export const BOARDING_STARTS_MS = 30 * MINUTE;
export const GATE_CLOSES_MS = 15 * MINUTE;
const DONE_AFTER_IN_MS = 30 * MINUTE;
const DONE_AFTER_ON_MS = 120 * MINUTE;
export const GATE_STATUS_MAX_AGE_MS = 10 * MINUTE;

export function doneAt(s: FlightSnapshot): number | null {
  const actualIn = isoToMs(s.actualIn);
  if (actualIn !== null) return actualIn + DONE_AFTER_IN_MS;
  const actualOn = isoToMs(s.actualOn);
  return actualOn === null ? null : actualOn + DONE_AFTER_ON_MS;
}

export function deriveState(s: FlightSnapshot, now: number, gateStatus: GateStatus | null = null, isDelayedWithoutTime = false, boardingAt: number | null = null): FlightState {
  const done = doneAt(s);
  if (done !== null && now >= done) return "done";
  if (s.cancelled) return "cancelled";
  if (s.diverted) return "diverted";
  if (s.actualIn) return "at_gate";
  if (s.actualOn) return "landed";
  if (s.actualOff) return "airborne";
  if (s.actualOut) return "departed";
  if (gateStatus) return gateStatus;
  if (boardingAt !== null) return now >= boardingAt ? "boarding" : "scheduled";
  if (isDelayedWithoutTime) return "scheduled";
  const out = expectedOutMs(s);
  if (out !== null && now >= out - GATE_CLOSES_MS) return "gate_closed";
  if (out !== null && now >= out - BOARDING_STARTS_MS) return "boarding";
  if (out !== null && now >= out - BOARDING_WINDOW_MS) return "boarding_window";
  return "scheduled";
}

const MAX_BOARDING_BEFORE_OUT_MS = 90 * MINUTE;

export function currentBoardingAt(s: FlightSnapshot, manualBoardingAt: Date | null): number | null {
  const out = expectedOutMs(s);
  if (manualBoardingAt === null || s.actualOut || s.actualOff || s.cancelled) return null;
  return out !== null && manualBoardingAt.getTime() < out - MAX_BOARDING_BEFORE_OUT_MS ? null : manualBoardingAt.getTime();
}

export const isEstimatedBoarding = (state: FlightState, gateStatus: GateStatus | null, boardingAt: number | null): boolean =>
  gateStatus === null && boardingAt === null && (state === "boarding_window" || state === "boarding" || state === "gate_closed");

export const isTerminal = (state: FlightState): boolean => state === "done" || state === "cancelled";
