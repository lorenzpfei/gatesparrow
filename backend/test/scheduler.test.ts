import { expect, it } from "vitest";
import { errorRetryDelayMs } from "../src/scheduler.ts";

const HOUR = 3600_000;

it("cannot burn the monthly budget by retrying a flight that keeps failing", () => {
  let elapsed = 0;
  let failures = 0;
  while (elapsed < 48 * HOUR) elapsed += errorRetryDelayMs(++failures);
  expect(failures).toBeLessThan(20);
  expect(errorRetryDelayMs(1)).toBeLessThanOrEqual(10 * 60_000);
});
