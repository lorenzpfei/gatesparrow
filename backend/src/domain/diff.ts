import type { FlightSnapshot } from "./snapshot.ts";
import type { FlightState, GateStatus } from "./state.ts";

export type Observation = {
  snapshot: FlightSnapshot;
  state: FlightState;
  gateStatus: GateStatus | null;
  delayMinutes: number;
  predictedDelayMinutes: number | null;
  delayExpected: boolean;
  hasUntimedDelay: boolean;
  boardingAt: number | null;
  boardingStarted: boolean;
};

export type EventType =
  | "tracking_started"
  | "status_changed"
  | "gate_origin_changed"
  | "terminal_origin_changed"
  | "gate_destination_changed"
  | "terminal_destination_changed"
  | "baggage_claim_set"
  | "baggage_delivery_started"
  | "delay_changed"
  | "predicted_delay_changed"
  | "delay_expected"
  | "boarding_started"
  | "inbound_changed"
  | "cancelled"
  | "diverted";

export type FlightEvent = {
  type: EventType;
  oldValue: unknown;
  newValue: unknown;
};

const snapshotFields: [EventType, keyof FlightSnapshot][] = [
  ["gate_origin_changed", "gateOrigin"],
  ["terminal_origin_changed", "terminalOrigin"],
  ["gate_destination_changed", "gateDestination"],
  ["terminal_destination_changed", "terminalDestination"],
  ["baggage_claim_set", "baggageClaim"],
  ["inbound_changed", "inboundFaFlightId"],
];

export function diff(prev: Observation | null, next: Observation): FlightEvent[] {
  if (!prev) return [{ type: "tracking_started", oldValue: null, newValue: null }];
  const events: FlightEvent[] = [];
  const push = (type: EventType, oldValue: unknown, newValue: unknown) => {
    if (oldValue !== newValue) events.push({ type, oldValue, newValue });
  };

  push("status_changed", prev.state, next.state);
  for (const [type, key] of snapshotFields) {
    const newValue = next.snapshot[key];
    if (newValue !== null) push(type, prev.snapshot[key], newValue);
  }
  push("delay_changed", prev.delayMinutes, next.delayMinutes);
  push("predicted_delay_changed", prev.predictedDelayMinutes, next.predictedDelayMinutes);
  if (next.boardingStarted && !prev.boardingStarted) push("boarding_started", false, true);
  if (next.delayExpected && !prev.delayExpected) push("delay_expected", false, true);
  if (next.snapshot.baggageDelivering && !prev.snapshot.baggageDelivering) push("baggage_delivery_started", false, true);
  if (next.snapshot.cancelled && !prev.snapshot.cancelled) push("cancelled", false, true);
  if (next.snapshot.diverted && !prev.snapshot.diverted) push("diverted", false, true);
  return events;
}

export const DELAY_ALERT_THRESHOLD_MINUTES = 15;

export const isDelayExpected = (airportDelayed: boolean, predictedDelayMinutes: number | null): boolean =>
  airportDelayed || (predictedDelayMinutes ?? 0) >= DELAY_ALERT_THRESHOLD_MINUTES;

export type Alert = { key: string; args: string[]; titleKey?: string; bodyKey?: string | null };

export function alertFor(
  events: FlightEvent[],
  next: Observation,
  alertedDelayMinutes: number,
  ident: string,
  checkedBags: boolean | null = null,
): { alert: Alert | null; alertedEvents: FlightEvent[]; alertedDelayMinutes: number } {
  const candidates: { event: FlightEvent; alert: Alert }[] = [];
  let delayBaseline = alertedDelayMinutes;

  for (const event of events) {
    switch (event.type) {
      case "cancelled":
        candidates.push({ event, alert: { key: "alert.cancelled", args: [ident] } });
        break;
      case "diverted":
        candidates.push({ event, alert: { key: "alert.diverted", args: [ident] } });
        break;
      case "gate_origin_changed":
      case "gate_destination_changed":
        if (event.type === "gate_origin_changed" && event.oldValue === null && event.newValue !== null && !next.snapshot.actualOut) {
          candidates.push({ event, alert: { key: "alert.gate_origin_assigned", args: [ident, String(event.newValue)] } });
          break;
        }
        if (event.oldValue !== null && (event.type === "gate_destination_changed" || !next.snapshot.actualOut)) {
          const key = event.type === "gate_origin_changed" ? "alert.gate_origin_changed" : "alert.gate_destination_changed";
          candidates.push({ event, alert: { key, args: [ident, String(event.oldValue), String(event.newValue)] } });
        }
        break;
      case "baggage_claim_set":
        if (checkedBags !== false) candidates.push({ event, alert: { key: "alert.baggage_claim", args: [ident, String(event.newValue)] } });
        break;
      case "baggage_delivery_started":
        if (checkedBags !== false && next.snapshot.baggageClaim) {
          candidates.push({ event, alert: { key: "alert.baggage_delivery", args: [ident, next.snapshot.baggageClaim] } });
        }
        break;
      case "delay_changed":
        if (Math.abs(next.delayMinutes - alertedDelayMinutes) >= DELAY_ALERT_THRESHOLD_MINUTES) {
          delayBaseline = next.delayMinutes;
          const key = next.delayMinutes >= DELAY_ALERT_THRESHOLD_MINUTES ? "alert.delayed" : "alert.delay_recovered";
          candidates.push({ event, alert: { key, args: [ident, String(next.delayMinutes)] } });
        }
        break;
      case "boarding_started": {
        const gate = next.snapshot.gateOrigin;
        const bodyKey = gate ? "alert.gate_origin_assigned.body" : null;
        if (!next.snapshot.actualOut) candidates.push({ event, alert: { key: "alert.boarding", args: [ident, gate ?? ""], titleKey: "status.boarding", bodyKey } });
        break;
      }
      case "delay_expected":
        if (Math.max(next.delayMinutes, alertedDelayMinutes) < DELAY_ALERT_THRESHOLD_MINUTES) {
          candidates.push({ event, alert: { key: "alert.delayed", args: [ident], bodyKey: null } });
        }
        break;
      default:
        break;
    }
  }

  const priority = ["alert.cancelled", "alert.diverted", "alert.boarding", "alert.gate_origin_changed", "alert.gate_origin_assigned", "alert.delayed", "alert.delay_recovered", "alert.gate_destination_changed", "alert.baggage_delivery", "alert.baggage_claim"];
  candidates.sort((a, b) => priority.indexOf(a.alert.key) - priority.indexOf(b.alert.key));
  return {
    alert: candidates[0]?.alert ?? null,
    alertedEvents: candidates.map((c) => c.event),
    alertedDelayMinutes: delayBaseline,
  };
}
