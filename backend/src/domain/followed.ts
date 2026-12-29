import type { Alert, FlightEvent, Observation } from "./diff.ts";
import { expectedInMs, expectedOutMs, isoToMs, type FlightSnapshot } from "./snapshot.ts";
import { doneAt, isTerminal, type FlightState } from "./state.ts";

const MINUTE = 60_000;
const HOUR = 60 * MINUTE;
const CHECKS_AROUND_DEPARTURE = [-24 * HOUR, -3 * HOUR, -45 * MINUTE, 20 * MINUTE];
const CHECKS_AROUND_LANDING = [-40 * MINUTE, 3 * MINUTE];
const OVERDUE_INTERVAL = 20 * MINUTE;
const PICKUP_WINDOW = 60 * MINUTE;
const PICKUP_INTERVAL = 5 * MINUTE;
const FOLLOWED_DELAY_THRESHOLD_MINUTES = 30;

const nextCheck = (anchor: number, offsets: number[], now: number): number =>
  offsets.map((offset) => anchor + offset).find((at) => at > now + MINUTE) ?? now + OVERDUE_INTERVAL;

export function followedPollAt(s: FlightSnapshot, state: FlightState, now: number, pickup: boolean): Date | null {
  if (isTerminal(state)) return null;
  const done = doneAt(s);
  if (done !== null) return new Date(pickup ? Math.min(done, now + PICKUP_INTERVAL) : Math.max(done, now + MINUTE));
  if (s.actualOff) {
    const landing = isoToMs(s.estimatedOn) ?? isoToMs(s.scheduledOn) ?? expectedInMs(s);
    if (landing === null) return new Date(now + OVERDUE_INTERVAL);
    if (!pickup) return new Date(nextCheck(landing, CHECKS_AROUND_LANDING, now));
    return new Date(Math.max(landing - PICKUP_WINDOW, now + PICKUP_INTERVAL));
  }
  const out = expectedOutMs(s);
  return new Date(out === null ? now + OVERDUE_INTERVAL : nextCheck(out, CHECKS_AROUND_DEPARTURE, now));
}

const HAS_LANDED: FlightState[] = ["landed", "at_gate", "done"];

const localClock = (iso: string | null, timeZone: string | null | undefined): string | null =>
  iso && new Date(iso).toLocaleTimeString("en-GB", { hour: "2-digit", minute: "2-digit", timeZone: timeZone ?? "UTC" });

export function followedAlertFor(events: FlightEvent[], next: Observation, alertedDelayMinutes: number, ident: string, name: string | null): { alert: Alert | null; alertedEvents: FlightEvent[]; alertedDelayMinutes: number } {
  const s = next.snapshot;
  const who = name ?? ident;
  const label = name ? `${name} · ${ident}` : ident;
  const city = s.destination?.city ?? s.destination?.iata ?? "";
  const arrival = (key: string, iso: string | null): Alert => {
    const time = localClock(iso, s.destination?.timeZone);
    return { key, args: [who, city, time ?? ""], ...(time ? {} : { bodyKey: null }) };
  };
  const candidates = events.flatMap((event): { event: FlightEvent; alert: Alert }[] => {
    if (event.type === "cancelled") return [{ event, alert: { key: "alert.cancelled", args: [label] } }];
    if (event.type === "diverted") return [{ event, alert: { key: "alert.diverted", args: [label] } }];
    if (event.type === "status_changed" && event.newValue === "airborne") return [{ event, alert: arrival("alert.took_off", s.estimatedOn ?? s.estimatedIn ?? s.scheduledIn) }];
    if (event.type === "status_changed" && HAS_LANDED.includes(event.newValue as FlightState) && !HAS_LANDED.includes(event.oldValue as FlightState)) {
      return [{ event, alert: arrival("alert.landed", s.actualOn ?? s.actualIn) }];
    }
    const isLongDelay = event.type === "delay_changed" && next.delayMinutes >= FOLLOWED_DELAY_THRESHOLD_MINUTES && next.delayMinutes - alertedDelayMinutes >= FOLLOWED_DELAY_THRESHOLD_MINUTES;
    return isLongDelay ? [{ event, alert: { key: "alert.delayed", args: [label, String(next.delayMinutes)] } }] : [];
  });
  const first = candidates.find(({ event }) => event.type !== "delay_changed") ?? candidates[0];
  return {
    alert: first?.alert ?? null,
    alertedEvents: candidates.map((candidate) => candidate.event),
    alertedDelayMinutes: candidates.some(({ event }) => event.type === "delay_changed") ? next.delayMinutes : alertedDelayMinutes,
  };
}
