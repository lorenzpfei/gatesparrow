import { expect, it } from "vitest";
import { withManualGate } from "../src/tracker.ts";
import type { FlightSnapshot } from "../src/domain/snapshot.ts";

const shown = (official: string | null, manual: string | null, over: string | null) =>
  withManualGate({ gateOrigin: official } as FlightSnapshot, { manual_gate: manual, manual_gate_over: over }).gateOrigin;

it("shows the gate entered by hand until an official source reports a new one", () => {
  expect(shown(null, "7", null)).toBe("7");
  expect(shown("A1", "7", "A1")).toBe("7");
  expect(shown("9", "7", null)).toBe("9");
  expect(shown("B2", "7", "A1")).toBe("B2");
  expect(shown("A1", null, null)).toBe("A1");
});
