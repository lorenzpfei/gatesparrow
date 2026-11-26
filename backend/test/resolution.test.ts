import { describe, expect, it } from "vitest";
import { localDate, searchWindow } from "../src/tracker.ts";
import { scheduleWindow, scheduledAsFlight } from "../src/domain/schedule.ts";
import { displayIdent, normalize } from "../src/domain/snapshot.ts";
import { flightDistanceKm } from "../src/domain/airportData.ts";

const DAY = 86_400_000;
const now = Date.parse("2026-11-22T12:00:00Z");

describe("flight search window", () => {
  it("stays inside AeroAPI's 10 days back and 2 days ahead", () => {
    for (const date of ["2026-11-13", "2026-11-22", "2026-11-24"]) {
      const window = searchWindow(date, now);
      if (window.kind !== "window") throw new Error(`expected a window for ${date}`);
      expect(window.start.getTime()).toBeGreaterThan(now - 10 * DAY);
      expect(window.end.getTime()).toBeLessThan(now + 2 * DAY);
      expect(window.end.getTime()).toBeGreaterThan(window.start.getTime());
    }
  });

  it("defers flights beyond the lookahead until they become searchable", () => {
    const window = searchWindow("2026-12-01", now);
    expect(window.kind).toBe("too_early");
    if (window.kind !== "too_early") return;
    expect(searchWindow("2026-12-01", window.searchableAt).kind).toBe("window");
  });

  it("rejects flights older than the lookback", () => {
    expect(searchWindow("2026-11-05", now).kind).toBe("too_late");
  });

  it("matches the flight date in the departure airport's local time", () => {
    expect(localDate("2026-06-14T22:30:00Z", "Europe/Berlin")).toBe("2026-06-15");
    expect(localDate("2026-06-15T03:30:00Z", "America/New_York")).toBe("2026-06-14");
  });
});

describe("schedule lookup", () => {
  it("stays inside AeroAPI's schedule range of 3 months back and 1 year ahead", () => {
    for (const date of ["2026-09-01", "2026-12-25", "2027-11-01"]) {
      const window = scheduleWindow(date, now);
      if (!window) throw new Error(`expected a window for ${date}`);
      expect(window.start.getTime()).toBeGreaterThan(now - 90 * DAY);
      expect(window.end.getTime()).toBeLessThan(now + 365 * DAY);
      expect(window.end.getTime() - window.start.getTime()).toBeLessThan(21 * DAY);
    }
    expect(scheduleWindow("2028-01-01", now)).toBeNull();
    expect(scheduleWindow("2026-06-01", now)).toBeNull();
  });

  it("keeps the entered codeshare number for scheduled flights", () => {
    const flight = scheduledAsFlight({
      ident: "DLA186", ident_icao: "DLA186", ident_iata: "EN186",
      actual_ident: "DLH186", actual_ident_icao: "DLH186", actual_ident_iata: "LH186",
      aircraft_type: "A20N", scheduled_out: "2026-12-25T06:30:00Z", scheduled_in: "2026-12-25T07:40:00Z",
      origin: "EDDF", origin_icao: "EDDF", origin_iata: "FRA", destination: "EDDB", destination_icao: "EDDB", destination_iata: "BER",
      fa_flight_id: null,
    });
    const snapshot = normalize(flight);
    expect(displayIdent("EN186", snapshot)).toBe("EN186");
    expect(displayIdent("LH186", snapshot)).toBe("LH186");
    expect(snapshot.origin?.timeZone).toBe("Europe/Berlin");
    expect(flightDistanceKm(snapshot)).toBeGreaterThan(400);
  });
});
