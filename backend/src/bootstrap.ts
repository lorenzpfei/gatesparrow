import pino from "pino";
import { loadConfig } from "./config.ts";
import { connect } from "./db.ts";
import { AeroApi } from "./aeroapi.ts";
import { Apns } from "./push/apns.ts";
import { Tracker } from "./tracker.ts";

export function createTracker(): Tracker {
  const config = loadConfig();
  const sql = connect(config.databaseUrl);
  const aero = config.aeroApiKey ? new AeroApi(sql, config.aeroApiKey, config.aeroApiMonthlyBudgetUsd) : null;
  const apns = config.apns ? new Apns(config.apns) : null;
  return new Tracker(sql, config, aero, apns, pino({ level: process.env.LOG_LEVEL ?? "info" }));
}
