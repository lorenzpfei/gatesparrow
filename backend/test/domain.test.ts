import { describe, expect, it } from "vitest";
import { deliverUntilMs, expectedOutMs, normalize, delayMinutes, displayIdent, type AeroFlight } from "../src/domain/snapshot.ts";
import { currentBoardingAt, deriveState } from "../src/domain/state.ts";
import { nextPollAt, pollInterval, shouldPollInbound } from "../src/domain/pollingPlan.ts";
import { predictedDelayMinutes, withPreviousLeg } from "../src/domain/inbound.ts";
import { followedPollAt } from "../src/domain/followed.ts";
import { aircraftLegs } from "../src/domain/aircraft.ts";
import { estimateFor } from "../src/airlabs.ts";
import { withAirLabsTimes } from "../src/tracker.ts";
import { alertFor, diff, type Observation } from "../src/domain/diff.ts";
import { loadScenario, materialize } from "../src/replay.ts";

const MINUTE = 60_000;
const HOUR = 60 * MINUTE;
const at = (iso: string) => Date.parse(iso);

const frames = (name: string) => [...materialize(loadScenario(new URL(`../fixtures/scenarios/${name}.json`, import.meta.url).pathname))];
const gateChange = frames("gate-change");
const base = gateChange[0]!.flight;
const snap = (overrides: Partial<AeroFlight> = {}) => normalize({ ...base, ...overrides });

const observe = (flight: AeroFlight, now: number, inbound: AeroFlight | null = null): Observation => {
  const snapshot = normalize(flight);
  return {
    snapshot,
    state: deriveState(snapshot, now),
    gateStatus: null,
    delayMinutes: delayMinutes(snapshot),
    predictedDelayMinutes: predictedDelayMinutes(snapshot, inbound ? normalize(inbound) : null, 35, now),
    delayExpected: false, hasUntimedDelay: false, boardingAt: null, boardingStarted: false,
  };
};

describe("normalize", () => {
  it("keeps times in UTC and the airports' time zones for display", () => {
    const s = normalize({ ...base, scheduled_out: "2026-06-15T10:00:00+02:00" });
    expect(s.scheduledOut).toBe("2026-06-15T08:00:00.000Z");
    expect(s.origin).toMatchObject({ iata: "FRA", timeZone: "Europe/Berlin" });
    expect(s.destination).toMatchObject({ iata: "PMI", timeZone: "Europe/Madrid" });
  });

  it("treats missing and blank optional fields as null", () => {
    const s = normalize({ ident: "DLH1", fa_flight_id: "x", gate_origin: "  ", origin: null });
    expect(s.gateOrigin).toBeNull();
    expect(s.origin).toBeNull();
    expect(s.cancelled).toBe(false);
    expect(s.scheduledOut).toBeNull();
  });

  it("falls back to runway times when gate times are missing", () => {
    const s = normalize({ ident: "DLH1", fa_flight_id: "x", scheduled_off: "2026-06-15T08:15:00Z", scheduled_on: "2026-06-15T09:55:00Z" });
    expect(s.scheduledOut).toBe("2026-06-15T08:15:00.000Z");
    expect(s.scheduledIn).toBe("2026-06-15T09:55:00.000Z");
  });
});

describe("arrival gate", () => {
  it("drops an arrival gate that only repeats the departure gate before departure", () => {
    expect(normalize({ ...base, gate_origin: "H1", gate_destination: "H1" }).gateDestination).toBeNull();
    expect(normalize({ ...base, gate_origin: "H1", gate_destination: "G28" }).gateDestination).toBe("G28");
    expect(normalize({ ...base, gate_origin: "H1", gate_destination: "H1", actual_off: "2026-06-15T08:10:00Z" }).gateDestination).toBe("H1");
  });
});

describe("displayIdent", () => {
  const operated = normalize({ ...base, ident: "DLA186", ident_iata: "EN186", codeshares_iata: ["AC9543", "LH186"] });

  it("keeps the marketing flight number the traveller entered", () => {
    expect(displayIdent("lh186", operated)).toBe("LH186");
  });

  it("falls back to the operating flight number", () => {
    expect(displayIdent("DLA186", operated)).toBe("EN186");
  });
});

describe("deriveState", () => {
  const out = at("2026-06-15T08:00:00Z");

  it("walks through the flight phases", () => {
    expect(deriveState(snap(), out - 2 * HOUR)).toBe("scheduled");
    expect(deriveState(snap(), out - 44 * MINUTE)).toBe("boarding_window");
    expect(deriveState(snap(), out - 30 * MINUTE)).toBe("boarding");
    expect(deriveState(snap(), out - 15 * MINUTE)).toBe("gate_closed");
    expect(deriveState(snap(), out + 5 * MINUTE)).toBe("gate_closed");
    expect(deriveState(snap({ actual_out: "2026-06-15T08:01:00Z" }), out)).toBe("departed");
    expect(deriveState(snap({ actual_out: "2026-06-15T08:01:00Z", actual_off: "2026-06-15T08:10:00Z" }), out)).toBe("airborne");
    expect(deriveState(snap({ actual_off: "2026-06-15T08:10:00Z", actual_on: "2026-06-15T09:50:00Z" }), out)).toBe("landed");
    const arrived = snap({ actual_off: "2026-06-15T08:10:00Z", actual_on: "2026-06-15T09:50:00Z", actual_in: "2026-06-15T10:00:00Z" });
    expect(deriveState(arrived, at("2026-06-15T10:29:00Z"))).toBe("at_gate");
    expect(deriveState(arrived, at("2026-06-15T10:30:00Z"))).toBe("done");
  });

  it("measures the boarding window from the estimated departure, not the scheduled one", () => {
    const delayed = snap({ estimated_out: "2026-06-15T09:00:00Z" });
    expect(deriveState(delayed, out - 30 * MINUTE)).toBe("scheduled");
    expect(deriveState(delayed, out + 20 * MINUTE)).toBe("boarding_window");
    expect(deriveState(delayed, out + 50 * MINUTE)).toBe("gate_closed");
  });

  it("prefers the airport's gate status over the time based estimate", () => {
    expect(deriveState(snap(), out - 50 * MINUTE, "boarding")).toBe("boarding");
    expect(deriveState(snap(), out - 20 * MINUTE, "gate_open")).toBe("gate_open");
    expect(deriveState(snap({ actual_out: "2026-06-15T08:01:00Z" }), out, "gate_closed")).toBe("departed");
  });

  it("reports cancellation and diversion over the time based phases", () => {
    expect(deriveState(snap({ cancelled: true }), out - 30 * MINUTE)).toBe("cancelled");
    expect(deriveState(snap({ actual_off: "2026-06-15T08:10:00Z", diverted: true }), out)).toBe("diverted");
  });
});

describe("polling plan", () => {
  const out = at("2026-06-15T08:00:00Z");
  const interval = (s = snap(), now: number) => pollInterval(s, deriveState(s, now), now, "ok");

  it("polls more often as departure approaches", () => {
    expect(interval(snap(), out - 72 * HOUR)).toBe(24 * HOUR);
    expect(interval(snap(), out - 10 * HOUR)).toBe(60 * MINUTE);
    expect(interval(snap(), out - 3 * HOUR)).toBe(10 * MINUTE);
    expect(interval(snap(), out - 30 * MINUTE)).toBe(3 * MINUTE);
    expect(interval(snap(), out + 20 * MINUTE)).toBe(3 * MINUTE);
  });

  it("never sleeps past the start of a tighter window", () => {
    expect(interval(snap(), out - 30 * HOUR)).toBe(6 * HOUR);
    expect(interval(snap(), out - 4 * HOUR - 5 * MINUTE)).toBe(5 * MINUTE);
  });

  it("polls slowly en route and faster on approach", () => {
    const airborne = snap({ actual_out: "2026-06-15T08:00:00Z", actual_off: "2026-06-15T08:15:00Z", estimated_on: "2026-06-15T09:55:00Z" });
    expect(interval(airborne, at("2026-06-15T08:20:00Z"))).toBe(15 * MINUTE);
    expect(interval(airborne, at("2026-06-15T09:15:00Z"))).toBe(5 * MINUTE);
    expect(interval(airborne, at("2026-06-15T09:02:00Z"))).toBe(8 * MINUTE);
  });

  it("stops polling 30 minutes after gate arrival, or two hours after landing without a gate time", () => {
    const landed = snap({ actual_off: "2026-06-15T08:15:00Z", actual_on: "2026-06-15T09:50:00Z" });
    expect(interval(landed, at("2026-06-15T09:52:00Z"))).toBe(5 * MINUTE);
    expect(interval(landed, at("2026-06-15T11:49:00Z"))).toBe(MINUTE);
    expect(interval(landed, at("2026-06-15T11:50:00Z"))).toBeNull();
    const arrived = snap({ actual_off: "2026-06-15T08:15:00Z", actual_on: "2026-06-15T09:50:00Z", actual_in: "2026-06-15T10:00:00Z" });
    expect(interval(arrived, at("2026-06-15T10:28:00Z"))).toBe(2 * MINUTE);
    expect(interval(arrived, at("2026-06-15T10:30:00Z"))).toBeNull();
  });

  it("stops polling cancelled flights", () => {
    expect(interval(snap({ cancelled: true }), out - 3 * HOUR)).toBeNull();
  });

  it("throttles at 80 percent of the budget and stops when it is exhausted", () => {
    const s = snap();
    const now = out - 3 * HOUR;
    expect(pollInterval(s, deriveState(s, now), now, "throttled")).toBe(20 * MINUTE);
    expect(nextPollAt(s, deriveState(s, now), now, "exhausted")).toBeNull();
  });

  it("polls the inbound flight only from six hours before departure until it reaches the gate", () => {
    const inbound = normalize(gateChange[0]!.inbound!);
    expect(shouldPollInbound(snap(), null, out - 7 * HOUR)).toBe(false);
    expect(shouldPollInbound(snap(), null, out - 5 * HOUR)).toBe(true);
    expect(shouldPollInbound(snap(), inbound, out - 5 * HOUR)).toBe(true);
    const arrived = normalize(gateChange[1]!.inbound!);
    expect(shouldPollInbound(snap(), arrived, out - 60 * MINUTE)).toBe(false);
    expect(shouldPollInbound(snap({ inbound_fa_flight_id: "OTHER-1" }), arrived, out - 60 * MINUTE)).toBe(true);
  });
});

describe("delay without a new time", () => {
  it("does not claim boarding while the airport reports a delay the airline has not timed", () => {
    const almostOut = expectedOutMs(snap({ actual_out: null }))! - 10 * MINUTE;
    expect(deriveState(snap({ actual_out: null }), almostOut, null, true)).toBe("scheduled");
  });
});

describe("boarding time entered by hand", () => {
  const flight = snap({ actual_out: null });
  const out = expectedOutMs(flight)!;

  it("starts boarding at that time and never claims an estimated phase before it", () => {
    const boardingAt = currentBoardingAt(flight, new Date(out + 2 * HOUR));
    expect(boardingAt).toBe(out + 2 * HOUR);
    expect(deriveState(flight, out + HOUR, null, false, boardingAt)).toBe("scheduled");
    expect(deriveState(flight, out + 2 * HOUR, null, false, boardingAt)).toBe("boarding");
    expect(deriveState(flight, out + HOUR, "gate_closed", false, boardingAt)).toBe("gate_closed");
  });

  it("is dropped once a new delay leaves it far ahead of departure", () => {
    const entered = new Date(out - 45 * MINUTE);
    const delayed = snap({ actual_out: null, estimated_out: new Date(out + 2 * HOUR).toISOString() });
    expect(currentBoardingAt(flight, entered)).toBe(entered.getTime());
    expect(currentBoardingAt(delayed, entered)).toBeNull();
  });
});

describe("new times from AirLabs", () => {
  const scheduled = snap({ actual_out: null, estimated_out: base.scheduled_out });
  const late = new Date(Date.parse(scheduled.scheduledOut!) + 128 * MINUTE);

  it("fill in only while FlightAware still reports the scheduled departure", () => {
    expect(delayMinutes(withAirLabsTimes(scheduled, { airlabs_out: late, airlabs_in: null }))).toBe(128);
    const ownTime = snap({ actual_out: null, estimated_out: new Date(late.getTime() + 20 * MINUTE).toISOString() });
    expect(withAirLabsTimes(ownTime, { airlabs_out: late, airlabs_in: null })).toEqual(ownTime);
  });

  it("are ignored when they belong to the same flight number on another day or route", () => {
    const seconds = Date.parse(scheduled.scheduledOut!) / 1000;
    const flight = { dep_iata: scheduled.origin!.iata!, arr_iata: scheduled.destination!.iata!, dep_time_ts: seconds, dep_estimated_ts: seconds + 7680 };
    expect(estimateFor(scheduled, flight)?.out).toEqual(late);
    expect(estimateFor(scheduled, { ...flight, dep_time_ts: seconds - 86_400 })).toBeNull();
    expect(estimateFor(scheduled, { ...flight, arr_iata: "XXX" })).toBeNull();
  });
});

describe("flights of other people", () => {
  const planned = snap({ actual_out: null });
  const out = expectedOutMs(planned)!;

  it("are checked rarely and still caught when they run late", () => {
    const checks: number[] = [];
    for (let now = out - 30 * HOUR; now < out + HOUR; ) {
      now = followedPollAt(planned, "scheduled", now, false)!.getTime();
      checks.push((now - out) / MINUTE);
    }
    expect(checks).toEqual([-1440, -180, -45, 20, 40, 60]);
  });

  it("are checked every five minutes around landing only when picking someone up", () => {
    const flying = snap({ actual_out: null, actual_off: new Date(out + 10 * MINUTE).toISOString(), estimated_on: new Date(out + 3 * HOUR).toISOString(), actual_on: null, actual_in: null });
    const now = out + 130 * MINUTE;
    expect((followedPollAt(flying, "airborne", now, true)!.getTime() - now) / MINUTE).toBe(5);
    expect((followedPollAt(flying, "airborne", now, false)!.getTime() - now) / MINUTE).toBe(10);
  });
});

describe("push delivery", () => {
  it("keeps a push deliverable until departure for a phone that is offline overnight", () => {
    const flight = snap({ actual_out: null });
    const out = expectedOutMs(flight)!;
    expect(deliverUntilMs(flight, out - 12 * HOUR)).toBe(out);
    expect(deliverUntilMs(flight, out + HOUR)).toBeGreaterThan(out + HOUR);
  });
});

describe("inbound forecast", () => {
  const flight = snap();
  const early = at("2026-06-15T04:00:00Z");
  const inbound = (estimatedIn: string) => normalize({ ...gateChange[0]!.inbound!, estimated_in: estimatedIn });

  it("predicts a delay when the inbound aircraft plus turnaround is later than our departure", () => {
    expect(predictedDelayMinutes(flight, inbound("2026-06-15T07:40:00Z"), 35, early)).toBe(15);
  });

  it("predicts nothing when the turnaround fits", () => {
    expect(predictedDelayMinutes(flight, inbound("2026-06-15T07:25:00Z"), 35, early)).toBeNull();
  });

  it("predicts nothing once the airline's own estimate already covers the late inbound", () => {
    const airlineDelayed = snap({ estimated_out: "2026-06-15T08:30:00Z" });
    expect(predictedDelayMinutes(airlineDelayed, inbound("2026-06-15T07:40:00Z"), 35, early)).toBeNull();
  });

  it("moves the forecast along while the aircraft is overdue at its origin", () => {
    const waiting = normalize({ ...gateChange[0]!.inbound!, scheduled_out: "2026-06-15T06:00:00Z", estimated_out: "2026-06-15T06:00:00Z", actual_out: null, actual_off: null, actual_on: null, actual_in: null, scheduled_in: "2026-06-15T07:00:00Z", estimated_in: "2026-06-15T07:00:00Z" });
    expect(predictedDelayMinutes(flight, waiting, 35, at("2026-06-15T05:50:00Z"))).toBeNull();
    expect(predictedDelayMinutes(flight, waiting, 35, at("2026-06-15T07:00:00Z"))).toBe(35);
  });

  it("carries a delay over from the flight before the inbound", () => {
    const leg = (id: string, previous: string, out: string, arrival: string) =>
      normalize({ ...gateChange[0]!.inbound!, fa_flight_id: id, inbound_fa_flight_id: previous, scheduled_out: out, estimated_out: out, actual_out: null, actual_off: null, actual_on: null, actual_in: null, scheduled_in: arrival, estimated_in: arrival });
    const next = leg(flight.inboundFaFlightId!, "FIRST", "2026-06-15T06:00:00Z", "2026-06-15T07:00:00Z");
    const first = leg("FIRST", "NONE", "2026-06-15T03:00:00Z", "2026-06-15T04:00:00Z");
    const now = at("2026-06-15T06:00:00Z");
    expect(predictedDelayMinutes(flight, withPreviousLeg(next, first, 35, now), 35, now)).toBe(70);
  });

  it("lists the flights the aircraft still has to do before ours", () => {
    const leg = (id: string, previous: string, out: string, arrival: string, off: string | null = null) =>
      normalize({ ...gateChange[0]!.inbound!, fa_flight_id: id, inbound_fa_flight_id: previous, scheduled_out: out, estimated_out: out, actual_out: null, actual_off: off, actual_on: null, actual_in: null, scheduled_in: arrival, estimated_in: arrival });
    const now = at("2026-06-15T06:00:00Z");
    const first = leg("FIRST", "NONE", "2026-06-15T05:30:00Z", "2026-06-15T06:30:00Z", "2026-06-15T05:40:00Z");
    const next = leg(flight.inboundFaFlightId!, "FIRST", "2026-06-15T06:10:00Z", "2026-06-15T07:10:00Z");
    expect(aircraftLegs(flight, next, first, 35, now).map((entry) => [entry.status, entry.out.slice(11, 16), entry.in.slice(11, 16)])).toEqual([["airborne", "05:40", "06:30"], ["waiting", "07:05", "08:05"]]);
    const flying = leg(flight.inboundFaFlightId!, "FIRST", "2026-06-15T06:10:00Z", "2026-06-15T07:10:00Z", "2026-06-15T06:12:00Z");
    expect(aircraftLegs(flight, flying, first, 35, now).map((entry) => entry.status)).toEqual(["airborne"]);
    expect(aircraftLegs(snap({ actual_out: "2026-06-15T08:05:00Z" }), next, first, 35, now)).toEqual([]);
  });

  it("ignores an inbound flight that is no longer the aircraft's previous leg", () => {
    expect(predictedDelayMinutes(snap({ inbound_fa_flight_id: "OTHER-1" }), inbound("2026-06-15T07:40:00Z"), 35, early)).toBeNull();
  });

  it("stops forecasting once we have left the gate", () => {
    expect(predictedDelayMinutes(snap({ actual_out: "2026-06-15T08:05:00Z" }), inbound("2026-06-15T07:40:00Z"), 35, early)).toBeNull();
  });
});

describe("diff and alerts", () => {
  const now = at("2026-06-15T06:00:00Z");

  it("records the first observation as the start of tracking, not as changes", () => {
    expect(diff(null, observe(base, now))).toEqual([{ type: "tracking_started", oldValue: null, newValue: null }]);
  });

  it("produces no events when nothing changed, so repeated polls cannot push twice", () => {
    const o = observe(base, now);
    expect(diff(o, o)).toEqual([]);
    expect(alertFor(diff(o, o), o, 0, "LH1234").alert).toBeNull();
  });

  it("alerts on a departure gate change with old and new gate", () => {
    const prev = observe(base, now);
    const next = observe({ ...base, gate_origin: "A44" }, now);
    const events = diff(prev, next);
    expect(events).toContainEqual({ type: "gate_origin_changed", oldValue: "A26", newValue: "A44" });
    expect(alertFor(events, next, 0, "LH1234").alert).toEqual({ key: "alert.gate_origin_changed", args: ["LH1234", "A26", "A44"] });
  });

  it("does not alert on a departure gate change once the aircraft has left the gate", () => {
    const prev = observe({ ...base, actual_out: "2026-06-15T08:01:00Z" }, now);
    const next = observe({ ...base, actual_out: "2026-06-15T08:01:00Z", gate_origin: "A44" }, now);
    expect(alertFor(diff(prev, next), next, 0, "LH1234").alert).toBeNull();
  });

  it("announces the baggage belt and delivery only to travellers who may have checked bags", () => {
    const prev = observe({ ...base, baggage_claim: null }, now);
    const assigned = observe({ ...base, baggage_claim: "14" }, now);
    const delivering = { ...assigned, snapshot: { ...assigned.snapshot, baggageDelivering: true } };
    expect(alertFor(diff(prev, assigned), assigned, 0, "LH1234", null).alert?.key).toBe("alert.baggage_claim");
    expect(alertFor(diff(assigned, delivering), delivering, 0, "LH1234", true).alert).toEqual({ key: "alert.baggage_delivery", args: ["LH1234", "14"] });
    expect(alertFor(diff(prev, assigned), assigned, 0, "LH1234", false).alert).toBeNull();
    expect(alertFor(diff(assigned, delivering), delivering, 0, "LH1234", false).alert).toBeNull();
  });

  it("alerts when the departure gate is assigned for the first time", () => {
    const prev = observe({ ...base, gate_origin: null }, now);
    const next = observe(base, now);
    const events = diff(prev, next);
    expect(events.map((e) => e.type)).toContain("gate_origin_changed");
    expect(alertFor(events, next, 0, "LH1234").alert).toEqual({ key: "alert.gate_origin_assigned", args: ["LH1234", next.snapshot.gateOrigin] });
  });

  it("alerts once a delay reaches 15 minutes and again only after it moves by another 15", () => {
    const delayed = (minutes: number) => observe({ ...base, estimated_out: new Date(at("2026-06-15T08:00:00Z") + minutes * MINUTE).toISOString() }, now);
    const step = (from: number, to: number, alerted: number) => alertFor(diff(delayed(from), delayed(to)), delayed(to), alerted, "LH1234");

    expect(step(0, 10, 0).alert).toBeNull();
    const first = step(10, 20, 0);
    expect(first.alert).toEqual({ key: "alert.delayed", args: ["LH1234", "20"] });
    expect(first.alertedDelayMinutes).toBe(20);
    expect(step(20, 30, 20).alert).toBeNull();
    expect(step(30, 35, 20).alert?.key).toBe("alert.delayed");
    expect(step(35, 5, 35).alert?.key).toBe("alert.delay_recovered");
  });

  it("alerts on cancellation, diversion and a known baggage claim", () => {
    const prev = observe(base, now);
    for (const [change, key] of [
      [{ cancelled: true }, "alert.cancelled"],
      [{ diverted: true }, "alert.diverted"],
      [{ baggage_claim: "14" }, "alert.baggage_claim"],
    ] as const) {
      const next = observe({ ...base, ...change }, now);
      expect(alertFor(diff(prev, next), next, 0, "LH1234").alert?.key).toBe(key);
    }
  });

  it("emits a forecast event when the inbound forecast changes", () => {
    const lateInbound = { ...gateChange[0]!.inbound!, actual_out: "2026-06-15T06:00:00Z", estimated_in: "2026-06-15T07:50:00Z" };
    const events = diff(observe(base, now), observe(base, now, lateInbound));
    expect(events).toContainEqual({ type: "predicted_delay_changed", oldValue: null, newValue: 25 });
  });
});
