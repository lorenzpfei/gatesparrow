import { readFileSync } from "node:fs";

const required = (name: string): string => {
  const value = process.env[name];
  if (!value) throw new Error(`Missing environment variable ${name}`);
  return value;
};

const optional = (name: string): string | undefined => process.env[name] || undefined;

const number = (name: string, fallback: number): number => {
  const value = process.env[name];
  if (!value) return fallback;
  const parsed = Number(value);
  if (!Number.isFinite(parsed)) throw new Error(`Environment variable ${name} must be a number`);
  return parsed;
};

const p8 = (value: string | undefined): string | undefined =>
  value && !value.includes("BEGIN PRIVATE KEY") ? readFileSync(value, "utf8") : value?.replace(/\\n/g, "\n");

export function loadConfig() {
  const apnsEnv = optional("APNS_ENV") ?? "sandbox";
  if (apnsEnv !== "sandbox" && apnsEnv !== "production") throw new Error("APNS_ENV must be sandbox or production");
  const keyId = optional("APNS_KEY_ID");
  const teamId = optional("APNS_TEAM_ID");
  const bundleId = optional("APNS_BUNDLE_ID");
  const privateKey = p8(optional("APNS_KEY_P8"));

  return {
    port: number("PORT", 3000),
    databaseUrl: required("DATABASE_URL"),
    apiBearerToken: required("API_BEARER_TOKEN"),
    aeroApiKey: optional("AEROAPI_KEY"),
    aeroApiMonthlyBudgetUsd: number("AEROAPI_MONTHLY_BUDGET_USD", 5),
    geminiApiKey: optional("GEMINI_API_KEY"),
    airLabsApiKey: optional("AIRLABS_API_KEY"),
    minTurnaroundMinutes: number("MIN_TURNAROUND_MINUTES", 35),
    liveActivityStartHoursBefore: number("LIVE_ACTIVITY_START_HOURS_BEFORE", 4),
    cronSecret: optional("CRON_SECRET"),
    apns:
      keyId && teamId && bundleId && privateKey
        ? { keyId, teamId, bundleId, privateKey, environment: apnsEnv as "sandbox" | "production" }
        : null,
  };
}

export type Config = ReturnType<typeof loadConfig>;
