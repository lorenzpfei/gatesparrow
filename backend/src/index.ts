import Fastify from "fastify";
import { createTracker } from "./bootstrap.ts";
import { migrate } from "./db.ts";
import { registerRoutes } from "./routes.ts";

const tracker = createTracker();
const applied = await migrate(tracker.sql);
if (applied.length > 0) tracker.log.info({ applied }, "migrations applied");

const app = Fastify({ loggerInstance: tracker.log });
registerRoutes(app, tracker);
app.listen({ host: "0.0.0.0", port: tracker.config.port }).catch((error: unknown) => {
  tracker.log.fatal({ err: error }, "server failed to start");
  process.exit(1);
});
