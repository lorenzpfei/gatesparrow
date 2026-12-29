import { readFileSync } from "node:fs";
import { describe, expect, it } from "vitest";
import { buildAttributes, buildContentState } from "../src/domain/contentState.ts";
import { normalize, delayMinutes } from "../src/domain/snapshot.ts";
import { deriveState } from "../src/domain/state.ts";
import { loadScenario, materialize } from "../src/replay.ts";

const swiftSource = readFileSync(new URL("../../ios/Shared/FlightActivityAttributes.swift", import.meta.url), "utf8");

function swiftProperties(indent: number): Record<string, string> {
  const pattern = new RegExp(`^ {${indent}}var (\\w+): ([\\w?]+)$`, "gm");
  return Object.fromEntries([...swiftSource.matchAll(pattern)].map((m) => [m[1]!, m[2]!]));
}

const swiftType = (value: unknown): string => {
  if (typeof value === "string") return "String";
  if (typeof value === "boolean") return "Bool";
  if (typeof value === "number") return Number.isInteger(value) ? "Int" : "Double";
  throw new Error(`unexpected value ${String(value)}`);
};

const frames = [...materialize(loadScenario(new URL("../fixtures/scenarios/gate-change.json", import.meta.url).pathname))];
const airborne = normalize(frames[4]!.flight);
const now = Date.parse("2026-06-15T09:00:00Z");
const state = buildContentState({ snapshot: airborne, state: deriveState(airborne, now), gateStatus: null, delayMinutes: delayMinutes(airborne), predictedDelayMinutes: null, delayExpected: false, hasUntimedDelay: false, boardingAt: null, boardingStarted: false }, "A26", now);

describe("live activity content-state", () => {
  it("encodes dates as integer Unix seconds, never as ActivityKit's 2001 reference date", () => {
    expect(state.scheduledOut).toBe(Date.parse("2026-06-15T08:00:00Z") / 1000);
    expect(state.actualOff).toBe(Date.parse("2026-06-15T08:16:00Z") / 1000);
    for (const key of ["scheduledOut", "estimatedOut", "actualOut", "actualOff", "estimatedOn", "scheduledIn", "estimatedIn"] as const) {
      expect(Number.isInteger(state[key])).toBe(true);
    }
  });

  it("derives flight progress from takeoff and estimated landing", () => {
    expect(state.progress).toBeCloseTo((now - Date.parse("2026-06-15T08:16:00Z")) / (Date.parse("2026-06-15T09:50:00Z") - Date.parse("2026-06-15T08:16:00Z")), 2);
  });

  it("matches the Swift ContentState keys and types exactly", () => {
    const swift = swiftProperties(8);
    const filled = { ...state, boardingAt: 1, actualOut: 1, actualIn: 1, baggageClaim: "14", gateDestination: "D72", terminalDestination: "A", predictedDelayMinutes: 5, progress: 0.5, seats: "12A 12B", boardingGroup: "3", arrivalExit: "B1", checkedBags: true };
    expect(Object.keys(swift).sort()).toEqual(Object.keys(filled).sort());
    for (const [key, value] of Object.entries(filled)) expect(swift[key]?.replace("?", ""), key).toBe(swiftType(value));

    const scheduled = normalize({ ident: "DLH1", fa_flight_id: "x" });
    const sparse = buildContentState({ snapshot: scheduled, state: "scheduled", gateStatus: null, delayMinutes: 0, predictedDelayMinutes: null, delayExpected: false, hasUntimedDelay: false, boardingAt: null, boardingStarted: false }, null, now);
    for (const [key, value] of Object.entries(sparse)) if (value === null) expect(swift[key], key).toMatch(/\?$/);
  });

  it("matches the Swift static attributes keys and types exactly", () => {
    const attributes = buildAttributes(42, "LH1234", airborne);
    const swift = swiftProperties(4);
    expect(Object.keys(swift).sort()).toEqual(Object.keys(attributes).sort());
    for (const [key, value] of Object.entries(attributes)) expect(swift[key], key).toBe(swiftType(value));
  });
});
