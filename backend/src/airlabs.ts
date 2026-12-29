import type { FlightSnapshot } from "./domain/snapshot.ts";

export type Estimate = { out: Date; in: Date | null };

type AirLabsFlight = { dep_iata?: string; arr_iata?: string; dep_time_ts?: number; dep_estimated_ts?: number | null; arr_estimated_ts?: number | null };

const ENDPOINT = "https://airlabs.co/api/v9/flight";
const TIMEOUT_MS = 8_000;
const MAX_SCHEDULE_DIFFERENCE_MS = 3 * 3600_000;

export function estimateFor(s: FlightSnapshot, flight: AirLabsFlight): Estimate | null {
  if (!s.scheduledOut || !flight.dep_time_ts || !flight.dep_estimated_ts) return null;
  if (flight.dep_iata !== s.origin?.iata || flight.arr_iata !== s.destination?.iata) return null;
  if (Math.abs(flight.dep_time_ts * 1000 - Date.parse(s.scheduledOut)) > MAX_SCHEDULE_DIFFERENCE_MS) return null;
  return { out: new Date(flight.dep_estimated_ts * 1000), in: flight.arr_estimated_ts ? new Date(flight.arr_estimated_ts * 1000) : null };
}

export async function fetchEstimate(apiKey: string, s: FlightSnapshot): Promise<Estimate | null> {
  const response = await fetch(ENDPOINT, {
    method: "POST",
    body: new URLSearchParams({ flight_iata: s.identIata!, api_key: apiKey }),
    signal: AbortSignal.timeout(TIMEOUT_MS),
  });
  const body = (await response.json()) as { response?: AirLabsFlight; error?: { code?: string } };
  if (body.error?.code === "not_found") return null;
  if (!body.response) throw new Error(`AirLabs ${response.status} ${body.error?.code ?? ""}`);
  return estimateFor(s, body.response);
}
