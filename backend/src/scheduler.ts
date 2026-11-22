import type { Tracker, FlightRow } from "./tracker.ts";

const TICK_MS = 15_000;
const ERROR_RETRY_MS = 5 * 60_000;

export function startScheduler(tracker: Tracker): () => void {
  let stopped = false;
  let timer: NodeJS.Timeout | undefined;

  const tick = async () => {
    try {
      await runDuePolls(tracker);
    } catch (error) {
      tracker.log.error({ err: error }, "scheduler tick failed");
    }
    if (!stopped) timer = setTimeout(tick, TICK_MS);
  };
  timer = setTimeout(tick, 1_000);

  return () => {
    stopped = true;
    clearTimeout(timer);
  };
}

export async function runDuePolls(tracker: Tracker): Promise<void> {
  const { sql } = tracker;
  const { level } = await tracker.budget();
  if (level === "exhausted") {
    await tracker.notifyBudgetExhausted();
    return;
  }
  await sql`update flights set next_poll_at = now() where not archived and not replay and next_poll_at is null`;

  const due = await sql<FlightRow[]>`
    select * from flights where not archived and not replay and next_poll_at <= now()
    order by next_poll_at limit 5`;
  for (const flight of due) {
    try {
      await tracker.poll(flight, Date.now());
    } catch (error) {
      tracker.log.error({ err: error, flightId: flight.id }, "poll failed");
      await sql`update flights set next_poll_at = ${new Date(Date.now() + ERROR_RETRY_MS)} where id = ${flight.id}`;
    }
  }
}
