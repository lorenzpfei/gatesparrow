import { afterEach, expect, it, vi } from "vitest";
import { gap } from "../src/airports/gap.ts";
import type { FlightSnapshot } from "../src/domain/snapshot.ts";

afterEach(() => vi.unstubAllGlobals());

const flight = {
  scheduledOut: "2026-11-10T16:40:00.000Z",
  scheduledIn: "2026-11-10T18:12:00.000Z",
  origin: { timeZone: "America/Hermosillo" },
  destination: { timeZone: "America/Mexico_City" },
} as FlightSnapshot;

const entry = (time: string, gate: string, belt: string) => `<tr class="togagent rowstyle1">
  <td class="bullet-td1">Y4 900</td><td class="td2 lineview">10/11/2026</td><td class="td3 lineview">${time}:00</td>
  <td><span>puerta:</span>${gate}</td><td><span>cinta:</span>${belt}</td></tr>`;

const respondWith = (html: string) => vi.stubGlobal("fetch", async () => new Response(html));

it("does not take the arrival airport's entry for the departure", async () => {
  respondWith(entry("12:12", "C31", "4"));
  expect(await gap("HMO").departure!(["Y4900"], null, flight)).toBeNull();
  expect((await gap("GDL").arrival!(["Y4900"], null, flight))?.belt).toBe("4");
});

it("reads the gate from the departure airport's own entry", async () => {
  respondWith(entry("09:40", "7", ""));
  expect((await gap("HMO").departure!(["Y4900"], null, flight))?.gate).toBe("7");
});
