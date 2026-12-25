import { existsSync, readFileSync, writeFileSync } from "node:fs";
import { parseArgs } from "node:util";
import { createTracker } from "./bootstrap.ts";
import { tick } from "./scheduler.ts";
import { migrate } from "./db.ts";
import { loadScenario, replay, type Scenario } from "./replay.ts";
import type { FlightRow } from "./tracker.ts";
import { createUser } from "./sharing.ts";

const USAGE = `usage:
  cli migrate
  cli tick
  cli send-test-push <flightId> [--start]
  cli replay <scenario.json> [--interval <seconds>]
  cli usage
  cli record <faFlightId> <scenario.json>
  cli invite <name> <serverUrl>`;

const { positionals, values } = parseArgs({
  allowPositionals: true,
  options: { interval: { type: "string", default: "20" }, start: { type: "boolean", default: false } },
});
const [command, ...args] = positionals;
const tracker = createTracker();
const print = (line: string) => process.stdout.write(`${line}\n`);

async function sendTestPush(flightId: number, start: boolean) {
  const [flight] = await tracker.sql<FlightRow[]>`select * from flights where id = ${flightId}`;
  if (!flight) throw new Error(`Flight ${flightId} not found`);
  const now = Date.now();
  const observation = await tracker.observe(flight, now);
  if (!observation) throw new Error(`Flight ${flightId} has no snapshot yet`);

  if (start) {
    const [device] = await tracker.sql<{ push_to_start_token: string | null }[]>`select push_to_start_token from devices where user_id = ${flight.user_id}`;
    if (!device?.push_to_start_token) throw new Error("No push-to-start token registered");
    await tracker.startLiveActivity(flight, flight.user_id, observation, device.push_to_start_token, now);
    return;
  }
  if ((await tracker.activeActivities(flight.id)).length === 0) throw new Error("No active live activity for this flight");
  await tracker.sql`update live_activities set last_content_state = null where flight_id = ${flight.id} and ended_at is null`;
  const sent = await tracker.syncLiveActivity(flight, observation, () => ({ key: "alert.test", args: [observation.snapshot.identIata ?? observation.snapshot.ident] }), false, now);
  print(sent ? "push sent" : "push failed, see log");
}

async function usage() {
  const rows = await tracker.sql<{ endpoint: string; calls: number; cost: string }[]>`
    select endpoint, count(*)::int as calls, sum(cost_usd) as cost from api_usage
    where called_at >= date_trunc('month', now() at time zone 'utc') at time zone 'utc'
    group by endpoint order by endpoint`;
  for (const row of rows) print(`${row.endpoint.padEnd(28)} ${String(row.calls).padStart(5)} calls  $${Number(row.cost).toFixed(3)}`);
  const { spentUsd, level } = await tracker.budget();
  print(`month total $${spentUsd.toFixed(3)} of $${tracker.config.aeroApiMonthlyBudgetUsd.toFixed(2)} (${level})`);
  const perFlight = await tracker.sql<{ id: number; ident: string; calls: number }[]>`
    select f.id, f.ident, count(s.id)::int as calls from flights f join flight_snapshots s on s.flight_id = f.id
    where not f.replay group by f.id order by f.id desc limit 10`;
  for (const row of perFlight) print(`flight ${row.id} ${row.ident}: ${row.calls} snapshots`);
}

async function record(faFlightId: string, path: string) {
  if (!tracker.aero) throw new Error("AEROAPI_KEY is not configured");
  const flight = await tracker.aero.flightById(faFlightId);
  if (!flight) throw new Error(`AeroAPI returned no flight for ${faFlightId}`);
  const scenario: Scenario = existsSync(path)
    ? (JSON.parse(readFileSync(path, "utf8")) as Scenario)
    : { description: `Recorded ${faFlightId}`, frames: [] };
  scenario.frames.push({ at: new Date().toISOString(), flight });
  writeFileSync(path, `${JSON.stringify(scenario, null, 2)}\n`);
  print(`frame ${scenario.frames.length} recorded to ${path}`);
}

try {
  switch (command) {
    case "migrate":
      print(`applied: ${(await migrate(tracker.sql)).join(", ") || "nothing"}`);
      break;
    case "tick":
      print(JSON.stringify(await tick(tracker)));
      break;
    case "invite": {
      if (!args[0] || !args[1]) throw new Error(USAGE);
      print(`${args[1].replace(/\/$/, "")}/join/${await createUser(tracker.sql, args[0])}`);
      break;
    }
    case "send-test-push":
      await sendTestPush(Number(args[0]), values.start);
      break;
    case "replay":
      if (!args[0]) throw new Error(USAGE);
      await replay(tracker, loadScenario(args[0]), Number(values.interval) * 1000, print);
      break;
    case "usage":
      await usage();
      break;
    case "record":
      if (!args[0] || !args[1]) throw new Error(USAGE);
      await record(args[0], args[1]);
      break;
    default:
      print(USAGE);
      process.exitCode = 1;
  }
} finally {
  tracker.apns?.close();
  await tracker.sql.end();
}
