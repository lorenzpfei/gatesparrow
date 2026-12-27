import { afterEach, expect, it, vi } from "vitest";
import { AeroApi } from "../src/aeroapi.ts";
import type { Sql } from "../src/db.ts";

afterEach(() => vi.unstubAllGlobals());

it("sends time bounds without fractional seconds, which AeroAPI rejects", async () => {
  const fetched = vi.fn(async (_url: string) => Response.json({ flights: [] }));
  vi.stubGlobal("fetch", fetched);
  const sql = (async () => []) as unknown as Sql;

  await new AeroApi(sql, "key", 5).flightsByIdent("LH400", new Date("2026-12-25T10:00:00.123Z"), new Date("2026-12-27T08:26:13.507Z"));

  const params = new URL(fetched.mock.calls[0]![0]).searchParams;
  expect(params.get("start")).toBe("2026-12-25T10:00:00Z");
  expect(params.get("end")).toBe("2026-12-27T08:26:13Z");
});

it("does not charge the budget for failed calls, which FlightAware does not bill", async () => {
  vi.stubGlobal("fetch", async () => Response.json({ title: "Bad Request" }, { status: 400 }));
  const logged: unknown[][] = [];
  const sql = (async (query: TemplateStringsArray, ...values: unknown[]) => {
    if (query.join("").includes("insert into api_usage")) logged.push(values);
    return [];
  }) as unknown as Sql;

  await expect(new AeroApi(sql, "key", 5).flightsByIdent("LH400", new Date(), new Date())).rejects.toThrow("400");

  expect(logged).toEqual([["/flights/{ident}", 400, 0]]);
});
