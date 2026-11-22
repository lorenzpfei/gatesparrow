import { createTracker } from "./app.ts";
import { migrate } from "./db.ts";
import { buildServer } from "./server.ts";
import { startScheduler } from "./scheduler.ts";

const tracker = createTracker();
const applied = await migrate(tracker.sql);
if (applied.length > 0) tracker.log.info({ applied }, "migrations applied");
if (!tracker.aero) tracker.log.warn("AEROAPI_KEY missing, polling disabled");
if (!tracker.apns) tracker.log.warn("APNs not configured, pushes disabled");

const app = buildServer(tracker);
const stopScheduler = tracker.config.schedulerEnabled && tracker.aero ? startScheduler(tracker) : () => {};
await app.listen({ host: "0.0.0.0", port: tracker.config.port });

for (const signal of ["SIGINT", "SIGTERM"] as const) {
  process.once(signal, async () => {
    stopScheduler();
    await app.close();
    tracker.apns?.close();
    await tracker.sql.end();
    process.exit(0);
  });
}
