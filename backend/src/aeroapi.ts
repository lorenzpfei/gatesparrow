import { setTimeout as sleep } from "node:timers/promises";
import type { Sql } from "./db.ts";
import type { AeroFlight } from "./domain/snapshot.ts";
import type { ScheduledFlight } from "./domain/schedule.ts";
import type { BudgetLevel } from "./domain/pollingPlan.ts";

const BASE_URL = "https://aeroapi.flightaware.com/aeroapi";
export const COST_PER_RESULT_SET_USD = 0.005;
const SCHEDULES_COST_PER_RESULT_SET_USD = 0.02;
const MIN_GAP_MS = 6_500;
const RETRY_DELAYS_MS = [10_000, 30_000];

// AeroAPI rejects fractional seconds with "Invalid end bound: type is incorrect".
const timestamp = (date: Date) => date.toISOString().replace(/\.\d+Z$/, "Z");

export class BudgetExhaustedError extends Error {
  constructor() {
    super("AeroAPI monthly budget exhausted");
  }
}

export async function monthSpendUsd(sql: Sql): Promise<number> {
  const [row] = await sql<{ total: string }[]>`
    select coalesce(sum(cost_usd), 0) as total from api_usage
    where called_at >= date_trunc('month', now() at time zone 'utc') at time zone 'utc'`;
  return Number(row?.total ?? 0);
}

export function budgetLevel(spentUsd: number, budgetUsd: number): BudgetLevel {
  if (spentUsd >= budgetUsd) return "exhausted";
  if (spentUsd >= budgetUsd * 0.8) return "throttled";
  return "ok";
}

type FlightsResponse = { flights: AeroFlight[]; num_pages?: number };
type RouteResponse = { flights: { segments: AeroFlight[] }[]; num_pages?: number };
type SchedulesResponse = { scheduled: ScheduledFlight[]; num_pages?: number };
export type ScheduleQuery = { airline: string; flightNumber: string } | { origin: string; destination: string };

export class AeroApi {
  private chain: Promise<unknown> = Promise.resolve();

  private readonly sql: Sql;
  private readonly apiKey: string;
  private readonly budgetUsd: number;

  constructor(sql: Sql, apiKey: string, budgetUsd: number) {
    this.sql = sql;
    this.apiKey = apiKey;
    this.budgetUsd = budgetUsd;
  }

  async budgetLevel(): Promise<BudgetLevel> {
    return budgetLevel(await monthSpendUsd(this.sql), this.budgetUsd);
  }

  flightsByIdent(ident: string, start: Date, end: Date): Promise<AeroFlight[]> {
    const params = new URLSearchParams({ ident_type: "designator", start: timestamp(start), end: timestamp(end), max_pages: "1" });
    return this.get<FlightsResponse>(`/flights/${encodeURIComponent(ident)}?${params}`, "/flights/{ident}").then((r) => r.flights);
  }

  async flightsBetween(origin: string, destination: string, start: Date, end: Date): Promise<AeroFlight[]> {
    const params = new URLSearchParams({ type: "Airline", connection: "nonstop", start: timestamp(start), end: timestamp(end), max_pages: "2" });
    const path = `/airports/${encodeURIComponent(origin)}/flights/to/${encodeURIComponent(destination)}?${params}`;
    const response = await this.get<RouteResponse>(path, "/airports/{id}/flights/to/{dest_id}");
    return response.flights.flatMap((flight) => (flight.segments.length === 1 ? flight.segments : []));
  }

  async flightById(faFlightId: string): Promise<AeroFlight | null> {
    const params = new URLSearchParams({ ident_type: "fa_flight_id", max_pages: "1" });
    const response = await this.get<FlightsResponse>(`/flights/${encodeURIComponent(faFlightId)}?${params}`, "/flights/{fa_flight_id}");
    return response.flights[0] ?? null;
  }

  async schedules(query: ScheduleQuery, start: Date, end: Date): Promise<ScheduledFlight[]> {
    const params = new URLSearchParams(
      "airline" in query
        ? { airline: query.airline, flight_number: query.flightNumber, max_pages: "1" }
        : { origin: query.origin, destination: query.destination, include_codeshares: "false", max_pages: "2" },
    );
    const path = `/schedules/${encodeURIComponent(timestamp(start))}/${encodeURIComponent(timestamp(end))}?${params}`;
    const response = await this.get<SchedulesResponse>(path, "/schedules/{date_start}/{date_end}", SCHEDULES_COST_PER_RESULT_SET_USD);
    return response.scheduled;
  }

  private get<T>(path: string, endpoint: string, costPerResultSet = COST_PER_RESULT_SET_USD): Promise<T> {
    const run = this.chain.then(() => this.request<T>(path, endpoint, costPerResultSet));
    this.chain = run.catch(() => {});
    return run;
  }

  private async request<T>(path: string, endpoint: string, costPerResultSet: number): Promise<T> {
    for (let attempt = 0; ; attempt++) {
      if ((await this.budgetLevel()) === "exhausted") throw new BudgetExhaustedError();
      const [last] = await this.sql<{ at: Date | null }[]>`select max(called_at) as at from api_usage`;
      const wait = (last?.at?.getTime() ?? 0) + MIN_GAP_MS - Date.now();
      if (wait > 0) await sleep(wait);

      const response = await fetch(BASE_URL + path, { headers: { "x-apikey": this.apiKey, accept: "application/json" } });
      const body = (await response.json().catch(() => null)) as (T & { num_pages?: number }) | null;
      const billable = response.status !== 429 && response.status < 500;
      const cost = billable ? costPerResultSet * (body?.num_pages ?? 1) : 0;
      await this.sql`insert into api_usage (endpoint, status, cost_usd) values (${endpoint}, ${response.status}, ${cost})`;

      if (response.ok && body) return body;
      const retryable = response.status === 429 || response.status >= 500;
      const delay = RETRY_DELAYS_MS[attempt];
      if (!retryable || delay === undefined) {
        throw new Error(`AeroAPI ${endpoint} failed with ${response.status}: ${JSON.stringify(body)}`);
      }
      await sleep(delay);
    }
  }
}
