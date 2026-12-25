import { getCache } from "@vercel/functions";
import type { Tracker, FlightRow } from "./tracker.ts";

const LOCK_SECONDS = 280;
const WORK_BUDGET_MS = 200_000;
const ERROR_RETRY_MS = 5 * 60_000;
const MAX_ERROR_RETRY_MS = 6 * 3600_000;
const MAX_GATE_TTL_SECONDS = 6 * 3600;
const GATE_KEY = "next-due-at";

const cache = () => getCache({ namespace: "gatesparrow" });

async function nothingDueYet(now: number): Promise<boolean> {
  try {
    const nextDueAt = await cache().get(GATE_KEY);
    return typeof nextDueAt === "number" && nextDueAt > now;
  } catch {
    return false;
  }
}

async function rememberNextDue(nextDueAt: number | null, now: number): Promise<void> {
  const value = nextDueAt ?? now + MAX_GATE_TTL_SECONDS * 1000;
  const ttl = Math.min(MAX_GATE_TTL_SECONDS, Math.max(60, Math.floor((value - now) / 1000)));
  try {
    await cache().set(GATE_KEY, value, { ttl });
  } catch {}
}

export async function invalidateSchedule(): Promise<void> {
  try {
    await cache().delete(GATE_KEY);
  } catch {}
}

export const errorRetryDelayMs = (failures: number): number => Math.min(MAX_ERROR_RETRY_MS, ERROR_RETRY_MS * 2 ** (failures - 1));

export type TickResult = { status: "idle" | "locked" | "budget_exhausted" | "done"; polled: number };

export async function tick(tracker: Tracker, startedAt = Date.now()): Promise<TickResult> {
  if (await nothingDueYet(startedAt)) return { status: "idle", polled: 0 };
  const { sql } = tracker;

  const [lock] = await sql`
    update scheduler_lock set locked_until = now() + make_interval(secs => ${LOCK_SECONDS})
    where id = 1 and locked_until < now() returning id`;
  if (!lock) return { status: "locked", polled: 0 };

  try {
    const { level } = await tracker.budget();
    if (level === "exhausted") {
      await tracker.notifyBudgetExhausted();
      await rememberNextDue(null, Date.now());
      return { status: "budget_exhausted", polled: 0 };
    }
    await sql`update flights set next_poll_at = now() where not archived and not replay and next_poll_at is null`;

    let polled = 0;
    while (Date.now() - startedAt < WORK_BUDGET_MS) {
      const [flight] = await sql<FlightRow[]>`
        select * from flights where not archived and not replay and next_poll_at <= now()
        order by next_poll_at limit 1`;
      if (!flight) break;
      polled++;
      try {
        await tracker.poll(flight, Date.now());
        if (flight.poll_failures > 0) await sql`update flights set poll_failures = 0 where id = ${flight.id}`;
      } catch (error) {
        tracker.log.error({ err: error, flightId: flight.id }, "poll failed");
        const failures = flight.poll_failures + 1;
        await sql`update flights set poll_failures = ${failures}, next_poll_at = ${new Date(Date.now() + errorRetryDelayMs(failures))} where id = ${flight.id}`;
      }
    }

    const [next] = await sql<{ at: Date | null }[]>`
      select min(next_poll_at) as at from flights where not archived and not replay`;
    await rememberNextDue(next?.at ? next.at.getTime() : null, Date.now());
    return { status: "done", polled };
  } finally {
    await sql`update scheduler_lock set locked_until = 'epoch' where id = 1`;
  }
}
