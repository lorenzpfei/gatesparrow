import type { FlightSnapshot } from "./snapshot.ts";
import type { FlightState } from "./state.ts";

export type Observation = {
  snapshot: FlightSnapshot;
  state: FlightState;
  delayMinutes: number;
  predictedDelayMinutes: number | null;
};

export type EventType =
  | "status_changed"
  | "gate_origin_changed"
  | "terminal_origin_changed"
  | "gate_destination_changed"
  | "terminal_destination_changed"
  | "baggage_claim_set"
  | "delay_changed"
  | "predicted_delay_changed"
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
  const events: FlightEvent[] = [];
  const push = (type: EventType, oldValue: unknown, newValue: unknown) => {
    if (oldValue !== newValue) events.push({ type, oldValue, newValue });
  };

  push("status_changed", prev?.state ?? null, next.state);
  for (const [type, key] of snapshotFields) {
    const newValue = next.snapshot[key];
    if (newValue !== null) push(type, prev?.snapshot[key] ?? null, newValue);
  }
  push("delay_changed", prev?.delayMinutes ?? 0, next.delayMinutes);
  push("predicted_delay_changed", prev?.predictedDelayMinutes ?? null, next.predictedDelayMinutes);
  if (next.snapshot.cancelled && !prev?.snapshot.cancelled) push("cancelled", false, true);
  if (next.snapshot.diverted && !prev?.snapshot.diverted) push("diverted", false, true);
  return events;
}

export const DELAY_ALERT_THRESHOLD_MINUTES = 15;

export type Alert = { key: string; args: string[] };

export function alertFor(
  events: FlightEvent[],
  next: Observation,
  alertedDelayMinutes: number,
): { alert: Alert | null; alertedEvents: FlightEvent[]; alertedDelayMinutes: number } {
  const ident = next.snapshot.identIata ?? next.snapshot.ident;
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
        if (event.oldValue !== null) {
          const key = event.type === "gate_origin_changed" ? "alert.gate_origin_changed" : "alert.gate_destination_changed";
          candidates.push({ event, alert: { key, args: [ident, String(event.oldValue), String(event.newValue)] } });
        }
        break;
      case "baggage_claim_set":
        candidates.push({ event, alert: { key: "alert.baggage_claim", args: [ident, String(event.newValue)] } });
        break;
      case "delay_changed":
        if (Math.abs(next.delayMinutes - alertedDelayMinutes) >= DELAY_ALERT_THRESHOLD_MINUTES) {
          delayBaseline = next.delayMinutes;
          const key = next.delayMinutes >= DELAY_ALERT_THRESHOLD_MINUTES ? "alert.delayed" : "alert.delay_recovered";
          candidates.push({ event, alert: { key, args: [ident, String(next.delayMinutes)] } });
        }
        break;
      default:
        break;
    }
  }

  const priority = ["alert.cancelled", "alert.diverted", "alert.gate_origin_changed", "alert.delayed", "alert.delay_recovered", "alert.gate_destination_changed", "alert.baggage_claim"];
  candidates.sort((a, b) => priority.indexOf(a.alert.key) - priority.indexOf(b.alert.key));
  return {
    alert: candidates[0]?.alert ?? null,
    alertedEvents: candidates.map((c) => c.event),
    alertedDelayMinutes: delayBaseline,
  };
}
