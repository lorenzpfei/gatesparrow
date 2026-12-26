import { afterEach, expect, it, vi } from "vitest";
import { aicm } from "../src/airports/aicm.ts";
import type { FlightSnapshot } from "../src/domain/snapshot.ts";

afterEach(() => {
  vi.useRealTimers();
  vi.unstubAllGlobals();
});

it("does not take today's gate for the same flight tomorrow", async () => {
  vi.useFakeTimers({ now: new Date("2026-12-26T18:00:00Z"), toFake: ["Date"] });
  vi.stubGlobal("fetch", async () => new Response(
    '<tr><td><img src="x"/></td><td>LH499</td><td>21:00</td><td>FRANKFURT</td><td>1</td><td>36</td><td><div class="x">A TIEMPO</div></td></tr>',
  ));
  const flight = (scheduledOut: string) => ({ scheduledOut, origin: { timeZone: "America/Mexico_City" } }) as FlightSnapshot;

  expect((await aicm.departure!(["LH499"], null, flight("2026-12-27T03:00:00Z")))?.gate).toBe("36");
  expect(await aicm.departure!(["LH499"], null, flight("2026-12-28T03:00:00Z"))).toBeNull();
});
