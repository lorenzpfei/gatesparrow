import { describe, expect, it } from "vitest";
import { scopeFor } from "../src/sharing.ts";

describe("shared trip scope", () => {
  const scope = scopeFor(1, { start: "2027-03-03", end: "2027-03-08", excludedFlightIds: [7], excludedStayIds: [9] });

  it("shows a member only the flights inside the shared trip that the owner did not leave out", () => {
    expect(scope.flightVisible(1, "2027-03-03")).toBe(true);
    expect(scope.flightVisible(1, "2027-03-09")).toBe(false);
    expect(scope.flightVisible(7, "2027-03-05")).toBe(false);
  });

  it("shows a member stays that overlap the shared trip unless they were left out", () => {
    expect(scope.stayVisible(2, "2027-03-01", "2027-03-03")).toBe(true);
    expect(scope.stayVisible(2, "2027-02-20", "2027-03-02")).toBe(false);
    expect(scope.stayVisible(9, "2027-03-04", "2027-03-06")).toBe(false);
  });
});
