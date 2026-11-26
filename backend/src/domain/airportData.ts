import { AIRPORT_ROWS } from "../data/airportRows.ts";
import type { Airport, FlightSnapshot } from "./snapshot.ts";

export type AirportInfo = { iata: string; icao: string | null; city: string; name: string; timeZone: string; lat: number; lon: number };

const byCode = new Map<string, AirportInfo>();
for (const [iata, icao, city, name, timeZone, lat, lon] of AIRPORT_ROWS) {
  const info = { iata, icao, city, name, timeZone, lat, lon };
  byCode.set(iata, info);
  if (icao && !byCode.has(icao)) byCode.set(icao, info);
}

export const airportInfo = (...codes: (string | null | undefined)[]): AirportInfo | null => {
  for (const code of codes) {
    const info = code ? byCode.get(code.toUpperCase()) : undefined;
    if (info) return info;
  }
  return null;
};

const EARTH_RADIUS_KM = 6371.0088;
const radians = (degrees: number) => (degrees * Math.PI) / 180;

export function greatCircleKm(a: { lat: number; lon: number }, b: { lat: number; lon: number }): number {
  const h = Math.sin(radians(b.lat - a.lat) / 2) ** 2 + Math.cos(radians(a.lat)) * Math.cos(radians(b.lat)) * Math.sin(radians(b.lon - a.lon) / 2) ** 2;
  return 2 * EARTH_RADIUS_KM * Math.asin(Math.sqrt(h));
}

const infoFor = (airport: Airport | null) => (airport ? airportInfo(airport.iata, airport.icao, airport.code) : null);

export function flightDistanceKm(s: FlightSnapshot): number | null {
  const from = infoFor(s.origin);
  const to = infoFor(s.destination);
  return from && to ? Math.round(greatCircleKm(from, to)) : null;
}
