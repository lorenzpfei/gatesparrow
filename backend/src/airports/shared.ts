import type { FlightSnapshot } from "../domain/snapshot.ts";
import type { GateStatus } from "../domain/state.ts";

export type DepartureData = { id: string; status: GateStatus | null; gate: string | null; delayed?: boolean };
export type ArrivalData = { id: string; belt: string | null; exit: string | null; baggageDelivering: boolean };

export type AirportSource = {
  gateDayAhead?: boolean;
  terminal?: (idents: string[], s: FlightSnapshot) => Promise<string | null>;
  departure?: (idents: string[], knownId: string | null, s: FlightSnapshot) => Promise<DepartureData | null>;
  arrival?: (idents: string[], knownId: string | null, s: FlightSnapshot) => Promise<ArrivalData | null>;
};

const TIMEOUT_MS = 8_000;
export const USER_AGENT = "GateSparrow/1.0 (+https://github.com/lorenzpfei)";

export async function fetchText(url: string, init: RequestInit = {}, timeoutMs = TIMEOUT_MS): Promise<string> {
  const response = await fetch(url, {
    ...init,
    headers: { "user-agent": USER_AGENT, ...init.headers },
    signal: AbortSignal.timeout(timeoutMs),
  });
  if (!response.ok) throw new Error(`${new URL(url).hostname} responded ${response.status}`);
  return response.text();
}

export function splitIdent(ident: string): { airline: string; number: string } | null {
  const match = /^([A-Z0-9]{2})(\d{1,4})$/.exec(ident);
  return match ? { airline: match[1]!, number: match[2]! } : null;
}

export function localParts(iso: string, timeZone: string): { date: string; minutes: number } {
  const parts = Object.fromEntries(
    new Intl.DateTimeFormat("en-CA", { timeZone, year: "numeric", month: "2-digit", day: "2-digit", hour: "2-digit", minute: "2-digit", hourCycle: "h23" })
      .formatToParts(new Date(iso))
      .map((part) => [part.type, part.value]),
  );
  return { date: `${parts.year}-${parts.month}-${parts.day}`, minutes: Number(parts.hour) * 60 + Number(parts.minute) };
}

export function minutesApart(a: number, b: number): number {
  const diff = Math.abs(a - b) % (24 * 60);
  return Math.min(diff, 24 * 60 - diff);
}
