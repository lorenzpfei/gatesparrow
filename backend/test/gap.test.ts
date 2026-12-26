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

const entry = (number: string, time: string, gate: string, belt: string) => `<tr class="togagent rowstyle1">
  <td class="bullet-td1">${number}</td><td class="td2 lineview">10/11/2026</td><td class="td3 lineview">${time}:00</td>
  <td><span>puerta:</span>${gate}</td><td><span>cinta:</span>${belt}</td></tr>`;

it("reads a flight between two GAP airports from the list of the airport it is asked for", async () => {
  const earlier = Array.from({ length: 20 }, (_, i) => entry(`AM ${i + 1}`, "09:00", "6", "")).join("");
  vi.stubGlobal("fetch", async (url: string, init: { body: URLSearchParams }) => {
    const isDeparture = init.body.get("iata") === "HMO" && init.body.get("MM_s_l") === "S";
    if (new URL(url).searchParams.get("initLimit") === "0") return new Response(earlier);
    return new Response(isDeparture ? entry("Y4 900", "09:40", "5", "3") : entry("Y4 900", "12:12", "", "4"));
  });
  expect(await gap("HMO").departure!(["Y4900"], null, flight)).toMatchObject({ id: "Y4 900", gate: "5" });
  expect(await gap("GDL").arrival!(["Y4900"], null, flight)).toMatchObject({ belt: "4" });
});
