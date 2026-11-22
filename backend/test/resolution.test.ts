import { describe, expect, it } from "vitest";
import { localDate, searchWindow } from "../src/tracker.ts";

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
