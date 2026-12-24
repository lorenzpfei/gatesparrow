import { displayIdent, expectedOutMs, isoToMs, type FlightSnapshot } from "../domain/snapshot.ts";
import { aicm } from "./aicm.ts";
import { asur } from "./asur.ts";
import { frankfurt } from "./frankfurt.ts";
import { gap } from "./gap.ts";
import type { AirportSource, ArrivalData, DepartureData } from "./shared.ts";

export type { ArrivalData, DepartureData };

const MINUTE = 60_000;
const DEPARTURE_WINDOW_BEFORE_MS = 60 * MINUTE;
const EARLY_DEPARTURE_WINDOW_MS = 24 * 60 * MINUTE;
const DEPARTURE_WINDOW_AFTER_MS = 60 * MINUTE;
const ARRIVAL_WINDOW_BEFORE_MS = 60 * MINUTE;
const ARRIVAL_WINDOW_AFTER_IN_MS = 60 * MINUTE;
const ARRIVAL_WINDOW_WITHOUT_IN_MS = 3 * 60 * MINUTE;

const sources: Record<string, AirportSource> = {
  FRA: frankfurt,
  MEX: aicm,
  GDL: gap("GDL"),
  SJD: gap("SJD"),
  CUN: asur("Cancun"),
};

const departureSource = (s: FlightSnapshot) => sources[s.origin?.iata ?? ""]?.departure;
const arrivalSource = (s: FlightSnapshot) => sources[s.destination?.iata ?? ""]?.arrival;

const idents = (enteredIdent: string, s: FlightSnapshot): string[] =>
  [...new Set([displayIdent(enteredIdent, s), s.identIata, ...(s.codesharesIata ?? [])].filter((ident): ident is string => !!ident))];

export function inDepartureWindow(s: FlightSnapshot, now: number): boolean {
  const out = expectedOutMs(s);
  return !!departureSource(s) && !s.actualOut && !s.cancelled && out !== null
    && now >= out - DEPARTURE_WINDOW_BEFORE_MS && now <= out + DEPARTURE_WINDOW_AFTER_MS;
}

export function inEarlyDepartureWindow(s: FlightSnapshot, now: number): boolean {
  const out = expectedOutMs(s);
  return !!sources[s.origin?.iata ?? ""]?.gateDayAhead && !s.actualOut && !s.cancelled && out !== null
    && now >= out - EARLY_DEPARTURE_WINDOW_MS && now < out - DEPARTURE_WINDOW_BEFORE_MS;
}

export function inArrivalWindow(s: FlightSnapshot, now: number): boolean {
  const landing = isoToMs(s.actualOn) ?? isoToMs(s.estimatedOn) ?? isoToMs(s.scheduledOn) ?? isoToMs(s.scheduledIn);
  const actualIn = isoToMs(s.actualIn);
  if (!arrivalSource(s) || s.cancelled || s.diverted || landing === null || now < landing - ARRIVAL_WINDOW_BEFORE_MS) return false;
  return actualIn === null ? now <= landing + ARRIVAL_WINDOW_WITHOUT_IN_MS : now <= actualIn + ARRIVAL_WINDOW_AFTER_IN_MS;
}

export async function airportTerminal(enteredIdent: string, s: FlightSnapshot): Promise<string | null> {
  return (await sources[s.origin?.iata ?? ""]?.terminal?.(idents(enteredIdent, s), s)) ?? null;
}

export async function airportDeparture(knownId: string | null, enteredIdent: string, s: FlightSnapshot): Promise<DepartureData | null> {
  return (await departureSource(s)?.(idents(enteredIdent, s), knownId, s)) ?? null;
}

export async function airportArrival(knownId: string | null, enteredIdent: string, s: FlightSnapshot): Promise<ArrivalData | null> {
  return (await arrivalSource(s)?.(idents(enteredIdent, s), knownId, s)) ?? null;
}
