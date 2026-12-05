import { readFileSync } from "node:fs";
import { setTimeout as sleep } from "node:timers/promises";
import type { AeroFlight } from "./domain/snapshot.ts";
import { localDate, type FlightRow, type Tracker } from "./tracker.ts";

export type Frame = { at: string; flight: Partial<AeroFlight>; inbound?: Partial<AeroFlight> | null };
export type Scenario = { description: string; frames: Frame[] };

const TIME_FIELDS = [
  "scheduled_out", "estimated_out", "actual_out",
  "scheduled_off", "estimated_off", "actual_off",
  "scheduled_on", "estimated_on", "actual_on",
  "scheduled_in", "estimated_in", "actual_in",
] as const;

export const loadScenario = (path: string): Scenario => JSON.parse(readFileSync(path, "utf8")) as Scenario;

export function shiftTimes<T extends Partial<AeroFlight>>(flight: T, offsetMs: number): T {
  const shifted = { ...flight };
  for (const field of TIME_FIELDS) {
    const value = shifted[field];
    if (typeof value === "string") shifted[field] = new Date(Date.parse(value) + offsetMs).toISOString();
  }
  return shifted;
}

export function* materialize(scenario: Scenario): Generator<{ at: number; flight: AeroFlight; inbound: AeroFlight | null }> {
  let flight = {} as AeroFlight;
  let inbound: AeroFlight | null = null;
  for (const frame of scenario.frames) {
    flight = { ...flight, ...frame.flight };
    if (frame.inbound) inbound = { ...(inbound ?? ({} as AeroFlight)), ...frame.inbound };
    yield { at: Date.parse(frame.at), flight, inbound };
  }
}

export async function replay(tracker: Tracker, scenario: Scenario, intervalMs: number, print: (line: string) => void): Promise<number> {
  const frames = [...materialize(scenario)];
  const first = frames[0];
  if (!first) throw new Error("Scenario has no frames");

  const out = first.flight.scheduled_out ?? new Date(first.at).toISOString();
  const offset = Date.now() - first.at;
  const date = localDate(new Date(Date.parse(out) + offset).toISOString(), first.flight.origin?.timezone ?? "UTC");
  const [created] = await tracker.sql<FlightRow[]>`
    insert into flights (user_id, ident, flight_date, replay) values (1, ${first.flight.ident_iata ?? first.flight.ident}, ${date}, true) returning *`;
  print(`replay flight ${created!.id}: ${scenario.description}`);

  let lastEventId = 0;
  for (const [index, frame] of frames.entries()) {
    if (index > 0) await sleep(intervalMs);
    const now = Date.now();
    const shift = now - frame.at;
    const [flight] = await tracker.sql<FlightRow[]>`select * from flights where id = ${created!.id}`;
    await tracker.ingest(flight!, shiftTimes(frame.flight, shift), frame.inbound ? shiftTimes(frame.inbound, shift) : null, now);
    const events = await tracker.sql<{ id: number; type: string; new_value: unknown; alert: boolean; pushed: boolean }[]>`
      select id, type, new_value, alert, pushed from flight_events where flight_id = ${created!.id} and id > ${lastEventId} order by id`;
    lastEventId = events.at(-1)?.id ?? lastEventId;
    const [after] = await tracker.sql<FlightRow[]>`select * from flights where id = ${created!.id}`;
    print(`frame ${index + 1}/${frames.length} state=${after!.state}`);
    for (const e of events) print(`  ${e.alert ? "ALERT " : ""}${e.type} -> ${JSON.stringify(e.new_value)}${e.pushed ? " (pushed)" : ""}`);
  }
  return created!.id;
}
