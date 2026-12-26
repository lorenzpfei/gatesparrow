import { afterEach, expect, it, vi } from "vitest";
import { gateStatus, hongKong } from "../src/airports/boards.ts";
import type { FlightSnapshot } from "../src/domain/snapshot.ts";

afterEach(() => vi.unstubAllGlobals());

it("tells closed and departed flights from boarding ones", () => {
  expect(["Boarding Soon", "Go to Gate", "gate open"].map(gateStatus)).toEqual(["gate_open", "gate_open", "gate_open"]);
  expect(["Now Boarding", "Final Call", "Last Call"].map(gateStatus)).toEqual(["boarding", "boarding", "boarding"]);
  expect(["Gate Closed", "BoardingComplete"].map(gateStatus)).toEqual(["gate_closed", "gate_closed"]);
  expect(["Dep 00:04 (26/12/2026)", "airborne", "Departed"].map(gateStatus)).toEqual(["departed", "departed", "departed"]);
  expect(["", "Scheduled", "Est at 10:20", "Delayed"].map(gateStatus)).toEqual([null, null, null, null]);
});

it("finds a codeshare with a zero-padded number on the right day", async () => {
  const day = (date: string, gate: string) => ({ date, list: [{ time: "10:00", flight: [{ no: "HX 017" }, { no: "TK 9226" }], status: "", gate }] });
  vi.stubGlobal("fetch", async () => Response.json([day("2026-12-26", "1"), day("2026-12-27", "2")]));
  const flight = { ident: "CRK17", scheduledOut: "2026-12-27T02:00:00Z" } as FlightSnapshot;
  expect((await hongKong.departure!(["HX17"], null, flight))?.gate).toBe("2");
  expect((await hongKong.departure!(["TK9226"], null, flight))?.gate).toBe("2");
});
