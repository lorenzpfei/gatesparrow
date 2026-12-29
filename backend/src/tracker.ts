import type { FastifyBaseLogger } from "fastify";
import type postgres from "postgres";
import type { Sql } from "./db.ts";
import type { Config } from "./config.ts";
import { flightWatchers } from "./sharing.ts";
import { AeroApi, BudgetExhaustedError, monthSpendUsd, budgetLevel, type ScheduleQuery } from "./aeroapi.ts";
import { Apns, isDeadToken, type PushRequest } from "./push/apns.ts";
import { endPayload, notificationPayload, startPayload, updatePayload } from "./push/payloads.ts";
import { normalize, delayMinutes, deliverUntilMs, departed, displayIdent, expectedOutMs, isoToMs, type AeroFlight, type FlightSnapshot } from "./domain/snapshot.ts";
import { deriveState, isTerminal, GATE_STATUS_MAX_AGE_MS, type FlightState, type GateStatus, currentBoardingAt, isEstimatedBoarding } from "./domain/state.ts";
import { airportArrival, airportDeparture, airportTerminal, inArrivalWindow, inDepartureWindow, inEarlyDepartureWindow } from "./airports/index.ts";
import { splitIdent } from "./airports/shared.ts";
import { scheduledAsFlight, scheduleWindow } from "./domain/schedule.ts";
import { nextPollAt, pollInterval, shouldPollInbound, POLL_INTERVALS, type BudgetLevel } from "./domain/pollingPlan.ts";
import { aircraftLegs, type AircraftLeg } from "./domain/aircraft.ts";
import { followedAlertFor, followedPollAt } from "./domain/followed.ts";
import { fetchEstimate } from "./airlabs.ts";
import { predictedDelayMinutes, withPreviousLeg } from "./domain/inbound.ts";
import { alertFor, DELAY_ALERT_THRESHOLD_MINUTES, diff, isDelayExpected, type Alert, type FlightEvent, type Observation } from "./domain/diff.ts";
import { buildAttributes, buildContentState, sameDisplay, NO_TRAVEL_DETAILS, type ContentState, type TravelDetails } from "./domain/contentState.ts";

export type FlightRow = {
  id: number;
  user_id: number;
  ident: string;
  flight_date: Date;
  fa_flight_id: string | null;
  inbound_fa_flight_id: string | null;
  state: FlightState;
  next_poll_at: Date | null;
  poll_failures: number;
  archived: boolean;
  replay: boolean;
  alerted_delay_minutes: number;
  predicted_delay_minutes: number | null;
  airport_delayed: boolean;
  delay_expected: boolean;
  airport_flight_id: string | null;
  gate_status: GateStatus | null;
  gate_status_at: Date | null;
  airport_gate: string | null;
  manual_gate: string | null;
  manual_gate_over: string | null;
  manual_boarding_at: Date | null;
  boarding_alerted: boolean;
  airlabs_out: Date | null;
  airlabs_in: Date | null;
  airlabs_at: Date | null;
  followed: boolean;
  traveler_name: string | null;
  pickup: boolean;
  airport_terminal: string | null;
  arrival_airport_flight_id: string | null;
  arrival_belt: string | null;
  arrival_exit: string | null;
  baggage_delivering: boolean;
  arrival_data_at: Date | null;
  schedule: AeroFlight | null;
};

type ActivityRow = {
  id: number;
  user_id: number;
  activity_id: string;
  push_token: string;
  last_content_state: ContentState | null;
  last_push_timestamp: string;
  started_at: Date;
};

const MINUTE = 60_000;
const ACTIVITY_MAX_AGE_MS = 450 * MINUTE;
const ARRIVAL_START_BEFORE_LANDING_MS = 45 * MINUTE;
const GATE_STATUS_INTERVAL_MS = MINUTE;
const SHARED_RESOLUTION_MS = 10 * MINUTE;
const AIRLABS_WINDOW_MS = 6 * 60 * MINUTE;
const AIRLABS_INTERVAL_MS = 9 * MINUTE;
const START_RETRY_AFTER_MS = 30 * MINUTE;

export const hasLiveAirportData = (flight: FlightRow, now: number): boolean =>
  flight.gate_status_at !== null && now - flight.gate_status_at.getTime() <= GATE_STATUS_MAX_AGE_MS;

const liveGateStatus = (flight: FlightRow, now: number): GateStatus | null => (hasLiveAirportData(flight, now) ? flight.gate_status : null);

const hasLiveArrivalData = (flight: FlightRow, now: number): boolean =>
  flight.arrival_data_at !== null && now - flight.arrival_data_at.getTime() <= GATE_STATUS_MAX_AGE_MS;

// A Live Activity re-renders without a push only once, at its stale date. The app then shows the flight as airborne.
export const staleAt = (s: FlightSnapshot, now: number, interval: number): number => {
  const out = expectedOutMs(s);
  return s.actualOff || out === null ? now + 2 * interval : Math.max(out, now) + 16 * MINUTE;
};

const inAirportWindow = (s: FlightSnapshot, flight: FlightRow, now: number): boolean =>
  (!flight.followed && inDepartureWindow(s, now)) || ((!flight.followed || flight.pickup) && inArrivalWindow(s, now));

const needsAirportRefresh = (s: FlightSnapshot, flight: FlightRow, now: number): boolean =>
  flight.followed ? inAirportWindow(s, flight, now) && !hasLiveArrivalData(flight, now) : ((inDepartureWindow(s, now) || inEarlyDepartureWindow(s, now)) && !hasLiveAirportData(flight, now)) || (inArrivalWindow(s, now) && !hasLiveArrivalData(flight, now));

export function withManualGate(s: FlightSnapshot, flight: Pick<FlightRow, "manual_gate" | "manual_gate_over">): FlightSnapshot {
  const hasNewerOfficialGate = s.gateOrigin !== null && s.gateOrigin !== flight.manual_gate_over;
  return flight.manual_gate === null || hasNewerOfficialGate ? s : { ...s, gateOrigin: flight.manual_gate };
}

const needsAirLabs = (s: FlightSnapshot, flight: FlightRow, now: number): boolean => {
  const out = expectedOutMs(s);
  return s.identIata !== null && !departed(s) && !s.cancelled && out !== null && Math.abs(out - now) <= AIRLABS_WINDOW_MS
    && (flight.airlabs_at === null || now - flight.airlabs_at.getTime() >= AIRLABS_INTERVAL_MS);
};

export function withAirLabsTimes(s: FlightSnapshot, flight: Pick<FlightRow, "airlabs_out" | "airlabs_in">): FlightSnapshot {
  const scheduledOut = isoToMs(s.scheduledOut);
  const hasOwnEstimate = s.estimatedOut !== null && isoToMs(s.estimatedOut) !== scheduledOut;
  if (flight.airlabs_out === null || scheduledOut === null || hasOwnEstimate || departed(s) || s.cancelled) return s;
  const delay = flight.airlabs_out.getTime() - scheduledOut;
  if (delay <= 0) return s;
  const shift = (iso: string | null) => (iso ? new Date(Date.parse(iso) + delay).toISOString() : null);
  return {
    ...s,
    estimatedOut: flight.airlabs_out.toISOString(),
    estimatedOff: shift(s.scheduledOff),
    estimatedOn: shift(s.scheduledOn),
    estimatedIn: flight.airlabs_in?.toISOString() ?? shift(s.scheduledIn),
  };
}

function withAirportData(s: FlightSnapshot, flight: FlightRow, now: number): FlightSnapshot {
  let result = { ...withAirLabsTimes(s, flight), terminalOrigin: s.terminalOrigin ?? flight.airport_terminal };
  if (flight.airport_gate && !s.actualOut && (hasLiveAirportData(flight, now) || !s.gateOrigin)) result = { ...result, gateOrigin: flight.airport_gate };
  if (hasLiveArrivalData(flight, now)) {
    result = { ...result, baggageClaim: flight.arrival_belt ?? result.baggageClaim, arrivalExit: flight.arrival_exit, baggageDelivering: flight.baggage_delivering };
  }
  return result;
}

export class Tracker {
  readonly sql: Sql;
  readonly config: Config;
  readonly aero: AeroApi | null;
  readonly apns: Apns | null;
  readonly log: FastifyBaseLogger;

  constructor(sql: Sql, config: Config, aero: AeroApi | null, apns: Apns | null, log: FastifyBaseLogger) {
    this.sql = sql;
    this.config = config;
    this.aero = aero;
    this.apns = apns;
    this.log = log;
  }

  async budget(): Promise<{ level: BudgetLevel; spentUsd: number }> {
    const spentUsd = await monthSpendUsd(this.sql);
    return { level: budgetLevel(spentUsd, this.config.aeroApiMonthlyBudgetUsd), spentUsd };
  }

  async latestSnapshot(flightId: number, kind: "flight" | "inbound"): Promise<FlightSnapshot | null> {
    const [row] = await this.sql<{ normalized: FlightSnapshot }[]>`
      select normalized from flight_snapshots where flight_id = ${flightId} and kind = ${kind}
      order by fetched_at desc, id desc limit 1`;
    return row?.normalized ?? null;
  }

  async observe(flight: FlightRow, now: number): Promise<Observation | null> {
    const stored = await this.latestSnapshot(flight.id, "flight");
    if (!stored) return null;
    const snapshot = withManualGate(withAirportData(stored, flight, now), flight);
    const inbound = await this.latestSnapshot(flight.id, "inbound");
    return this.observation(flight, snapshot, inbound, now);
  }

  async aircraftLegs(flight: FlightRow, s: FlightSnapshot, now: number): Promise<AircraftLeg[]> {
    if (departed(s) || !s.inboundFaFlightId) return [];
    const inbound = await this.latestSnapshot(flight.id, "inbound");
    const [previous] = inbound?.inboundFaFlightId
      ? await this.sql<{ payload: AeroFlight }[]>`select payload from lookup_cache where fa_flight_id = ${inbound.inboundFaFlightId}`
      : [];
    return aircraftLegs(s, inbound, previous ? normalize(previous.payload) : null, this.config.minTurnaroundMinutes, now);
  }

  async officialGate(flight: FlightRow, now: number): Promise<string | null> {
    const stored = await this.latestSnapshot(flight.id, "flight");
    return stored && withAirportData(stored, flight, now).gateOrigin;
  }

  async setManualGate(flight: FlightRow, gate: string | null, now: number): Promise<FlightRow> {
    const [updated] = await this.sql<FlightRow[]>`
      update flights set manual_gate = ${gate}, manual_gate_over = ${gate && (await this.officialGate(flight, now))} where id = ${flight.id} returning *`;
    const observation = await this.observe(updated!, now);
    if (observation) await this.syncLiveActivity(updated!, observation, () => null, false, now);
    return updated!;
  }

  async setFollowing(flight: FlightRow, name: string | null, pickup: boolean, now: number): Promise<FlightRow> {
    const stored = await this.latestSnapshot(flight.id, "flight");
    const nextPoll = stored && !flight.archived ? followedPollAt(stored, flight.state, now, pickup) : null;
    const [updated] = await this.sql<FlightRow[]>`
      update flights set traveler_name = ${name}, pickup = ${pickup}, next_poll_at = least(next_poll_at, ${nextPoll}) where id = ${flight.id} returning *`;
    return updated!;
  }

  async setManualBoarding(flight: FlightRow, boardingAt: Date | null, now: number): Promise<FlightRow> {
    const isAhead = boardingAt !== null && boardingAt.getTime() > now;
    const [updated] = await this.sql<FlightRow[]>`
      update flights set manual_boarding_at = ${boardingAt}, boarding_alerted = boarding_alerted and not ${isAhead},
        next_poll_at = least(next_poll_at, ${boardingAt}) where id = ${flight.id} returning *`;
    const observation = await this.observe(updated!, now);
    if (observation) await this.syncLiveActivity(updated!, observation, () => null, false, now);
    return updated!;
  }

  async travelers(flightId: number): Promise<Map<number, TravelDetails>> {
    const rows = await this.sql<(TravelDetails & { user_id: number })[]>`select user_id, seats, boarding_group, checked_bags from flight_travelers where flight_id = ${flightId}`;
    return new Map(rows.map((row) => [row.user_id, row]));
  }

  async previousGate(flightId: number): Promise<string | null> {
    const [change] = await this.sql<{ old_value: string }[]>`
      select old_value from flight_events where flight_id = ${flightId} and type = 'gate_origin_changed' and old_value <> 'null'::jsonb
      order by id desc limit 1`;
    return change?.old_value ?? null;
  }

  private observation(flight: FlightRow, snapshot: FlightSnapshot, inbound: FlightSnapshot | null, now: number): Observation {
    const gateStatus = liveGateStatus(flight, now);
    const delay = delayMinutes(snapshot);
    const predicted = predictedDelayMinutes(snapshot, inbound, this.config.minTurnaroundMinutes, now);
    const expectsDelay = isDelayExpected(flight.airport_delayed, predicted);
    const boardingAt = currentBoardingAt(snapshot, flight.manual_boarding_at);
    const state = deriveState(snapshot, now, gateStatus, flight.airport_delayed && delay <= 0, boardingAt);
    return {
      snapshot,
      state,
      gateStatus,
      delayMinutes: delay,
      predictedDelayMinutes: predicted,
      delayExpected: flight.delay_expected || expectsDelay,
      hasUntimedDelay: expectsDelay && delay < DELAY_ALERT_THRESHOLD_MINUTES,
      boardingAt,
      boardingStarted: flight.boarding_alerted || (state === "boarding" && !isEstimatedBoarding(state, gateStatus, boardingAt)),
    };
  }

  async ingest(flight: FlightRow, raw: AeroFlight, inboundRaw: AeroFlight | null, now: number, previousLegRaw: AeroFlight | null = null): Promise<void> {
    const fetched = normalize(raw);
    if (needsAirportRefresh(fetched, flight, now)) flight = await this.refreshAirportData(flight, fetched, now);
    if (!flight.followed && !fetched.terminalOrigin && !flight.airport_terminal && !fetched.actualOut && !fetched.cancelled) flight = await this.fetchAirportTerminal(flight, fetched);
    if (needsAirLabs(fetched, flight, now)) flight = await this.refreshAirLabs(flight, fetched, now);
    const official = withAirportData(fetched, flight, now);
    const snapshot = withManualGate(official, flight);
    const storedSnapshot = await this.latestSnapshot(flight.id, "flight");
    const previousSnapshot = storedSnapshot && withManualGate(storedSnapshot, flight);
    const inbound = inboundRaw
      ? withPreviousLeg(normalize(inboundRaw), previousLegRaw && normalize(previousLegRaw), this.config.minTurnaroundMinutes, now)
      : await this.latestSnapshot(flight.id, "inbound");

    const next = this.observation(flight, snapshot, inbound, now);
    const previous: Observation | null = previousSnapshot && {
      snapshot: previousSnapshot,
      state: flight.state,
      gateStatus: next.gateStatus,
      delayMinutes: delayMinutes(previousSnapshot),
      predictedDelayMinutes: flight.predicted_delay_minutes,
      delayExpected: flight.delay_expected,
      hasUntimedDelay: next.hasUntimedDelay,
      boardingAt: next.boardingAt,
      boardingStarted: flight.boarding_alerted,
    };

    const events = diff(previous, next);
    const alerts = (checkedBags: boolean | null) => alertsFor(flight, events, next, checkedBags);
    const { alertedEvents, alertedDelayMinutes } = previous ? alerts(null) : { alertedEvents: [], alertedDelayMinutes: next.delayMinutes };

    const { level } = await this.budget();
    const plannedAt = flight.replay || level === "exhausted" ? null
      : flight.followed ? followedPollAt(snapshot, next.state, now, flight.pickup) : nextPollAt(snapshot, next.state, now, level);
    const pollAt = plannedAt && new Date(Math.min(
      plannedAt.getTime(),
      inAirportWindow(snapshot, flight, now) ? now + GATE_STATUS_INTERVAL_MS : Infinity,
      next.boardingAt !== null && next.boardingAt > now ? next.boardingAt : Infinity,
    ));

    const eventIds = await this.sql.begin(async (tx) => {
      await tx`insert into flight_snapshots (flight_id, kind, payload, normalized)
        values (${flight.id}, 'flight', ${tx.json(raw as never)}, ${tx.json(official as never)})`;
      if (inboundRaw && inbound) {
        await tx`insert into flight_snapshots (flight_id, kind, payload, normalized)
          values (${flight.id}, 'inbound', ${tx.json(inboundRaw as never)}, ${tx.json(inbound as never)})`;
      }
      const ids = await insertEvents(tx, flight.id, events, alertedEvents);
      await tx`update flights set
        state = ${next.state},
        inbound_fa_flight_id = ${snapshot.inboundFaFlightId},
        predicted_delay_minutes = ${next.predictedDelayMinutes},
        delay_expected = ${next.delayExpected},
        boarding_alerted = ${next.boardingStarted},
        alerted_delay_minutes = ${alertedDelayMinutes},
        next_poll_at = ${pollAt},
        archived = ${isTerminal(next.state)}
        where id = ${flight.id}`;
      return ids;
    });

    const updated = { ...flight, state: next.state };
    const alertSent = await this.syncLiveActivity(updated, next, (checkedBags) => (previous ? alerts(checkedBags).alert : null), previous?.state !== next.state, now);
    if (alertSent && eventIds.length > 0) {
      await this.sql`update flight_events set pushed = true where id in ${this.sql(eventIds)}`;
    }
    if (!isTerminal(next.state)) await this.maybeStartLiveActivity(updated, next, now);
  }

  async syncLiveActivity(flight: FlightRow, observation: Observation, alertWith: (checkedBags: boolean | null) => Alert | null, stateChanged: boolean, now: number): Promise<boolean> {
    const activities = await this.activeActivities(flight.id);
    const travelers = await this.travelers(flight.id);
    const watchers = await flightWatchers(this.sql, flight);
    const previousGate = await this.previousGate(flight.id);
    const interval = await this.pushInterval(observation, now);
    const expiresAt = deliverUntilMs(observation.snapshot, now);
    let sent = false;
    for (const activity of activities) {
      if (!watchers.includes(activity.user_id)) await this.endActivity(activity, now);
    }
    for (const userId of watchers) {
      const traveler = travelers.get(userId) ?? NO_TRAVEL_DETAILS;
      const alert = alertWith(traveler.checked_bags);
      const own = activities.filter((activity) => activity.user_id === userId);
      const notified = alert !== null && (await this.notify(userId, alert, expiresAt));
      const activityAlert = notified ? null : alert;
      sent = notified || sent;
      const state = buildContentState(observation, previousGate, now, traveler);
      for (const activity of own) {
        if (isTerminal(observation.state)) {
          const dismissAt = observation.state === "done" ? now : null;
          sent = (await this.pushToActivity(activity, endPayload(this.timestamp(activity, now), state, dismissAt, activityAlert), 10, state, expiresAt)) || sent;
          await this.sql`update live_activities set ended_at = now() where id = ${activity.id}`;
          continue;
        }
        const refreshDue = now - Number(activity.last_push_timestamp) * 1000 >= interval;
        if (!alert && !refreshDue && sameDisplay(activity.last_content_state, state)) continue;
        const payload = updatePayload(this.timestamp(activity, now), state, staleAt(observation.snapshot, now, interval), activityAlert);
        sent = (await this.pushToActivity(activity, payload, alert || stateChanged ? 10 : 5, state, expiresAt)) || sent;
      }
    }
    return sent;
  }

  async maybeStartLiveActivity(flight: FlightRow, observation: Observation, now: number): Promise<void> {
    if (!this.apns) return;
    const s = observation.snapshot;
    const landing = isoToMs(s.estimatedOn) ?? isoToMs(s.scheduledOn);
    const arrival = s.actualOn !== null || (s.actualOff !== null && landing !== null && now >= landing - ARRIVAL_START_BEFORE_LANDING_MS);
    if (flight.followed ? !flight.pickup || !arrival : !arrival && !this.inDepartureWindow(s, now)) return;
    for (const userId of await flightWatchers(this.sql, flight)) {
      await this.maybeStartLiveActivityFor(userId, flight, observation, now, arrival ? "arrival" : "departure");
    }
  }

  private inDepartureWindow(snapshot: FlightSnapshot, now: number): boolean {
    const out = expectedOutMs(snapshot);
    return out !== null && now >= out - this.config.liveActivityStartHoursBefore * 60 * MINUTE;
  }

  async claimDepartureStart(flightId: number, userId: number, now: number): Promise<void> {
    const snapshot = await this.latestSnapshot(flightId, "flight");
    if (!snapshot || !this.inDepartureWindow(snapshot, now)) return;
    await this.sql`insert into live_activity_starts (flight_id, user_id, phase, settled) values (${flightId}, ${userId}, 'departure', true)
      on conflict (flight_id, user_id, phase) do update set settled = true`;
  }

  private async maybeStartLiveActivityFor(userId: number, flight: FlightRow, observation: Observation, now: number, phase: "departure" | "arrival"): Promise<void> {
    const traveler = (await this.travelers(flight.id)).get(userId);
    if (phase === "arrival" && traveler?.checked_bags === false) return;
    const [start] = await this.sql<{ sent_at: Date; settled: boolean }[]>`
      select sent_at, settled from live_activity_starts where flight_id = ${flight.id} and user_id = ${userId} and phase = ${phase}`;
    if (start) {
      const hasTakenOff = phase === "departure" && observation.snapshot.actualOff !== null;
      if (start.settled || hasTakenOff || now - start.sent_at.getTime() < START_RETRY_AFTER_MS) return;
      if ((await this.sql`select 1 from live_activities where flight_id = ${flight.id} and user_id = ${userId} and started_at >= ${start.sent_at}`).length > 0) return;
    }
    await this.sql`update live_activities set ended_at = now()
      where flight_id = ${flight.id} and user_id = ${userId} and ended_at is null and started_at < ${new Date(now - ACTIVITY_MAX_AGE_MS)}`;
    if ((await this.activeActivities(flight.id)).some((activity) => activity.user_id === userId)) return;
    const [device] = await this.sql<{ push_to_start_token: string | null }[]>`select push_to_start_token from devices where user_id = ${userId}`;
    if (!device?.push_to_start_token) return;
    await this.startLiveActivity(flight, userId, observation, device.push_to_start_token, now, phase);
  }

  async startLiveActivity(flight: FlightRow, userId: number, observation: Observation, token: string, now: number, phase: "departure" | "arrival" = "departure"): Promise<void> {
    if (!this.apns) throw new Error("APNs is not configured");
    const state = buildContentState(observation, await this.previousGate(flight.id), now, (await this.travelers(flight.id)).get(userId));
    const interval = await this.pushInterval(observation, now);
    const alertKey = phase === "arrival" ? "alert.live_activity_landing" : "alert.live_activity_started";
    const payload = startPayload(Math.floor(now / 1000), buildAttributes(flight.id, flight.ident, observation.snapshot), state, staleAt(observation.snapshot, now, interval), alertKey);
    const result = await this.apns.send({ token, pushType: "liveactivity", priority: 10, payload, expiresAtMs: now + START_RETRY_AFTER_MS });
    this.log.info({ flightId: flight.id, userId, phase, status: result.status, reason: result.reason }, "push-to-start sent");
    if (result.status === 200) {
      await this.sql`insert into live_activity_starts (flight_id, user_id, phase) values (${flight.id}, ${userId}, ${phase})
        on conflict (flight_id, user_id, phase) do update set sent_at = excluded.sent_at`;
    } else if (isDeadToken(result)) {
      await this.sql`update devices set push_to_start_token = null where user_id = ${userId}`;
    }
  }

  async endLiveActivities(flight: FlightRow, now: number): Promise<void> {
    for (const activity of await this.activeActivities(flight.id)) await this.endActivity(activity, now);
  }

  private async endActivity(activity: ActivityRow, now: number): Promise<void> {
    await this.pushToActivity(activity, endPayload(this.timestamp(activity, now), activity.last_content_state, now, null), 10, activity.last_content_state, now + ACTIVITY_MAX_AGE_MS);
    await this.sql`update live_activities set ended_at = now() where id = ${activity.id}`;
  }

  async notify(userId: number, alert: Alert, expiresAtMs: number): Promise<boolean> {
    if (!this.apns) return false;
    const [device] = await this.sql<{ device_token: string | null }[]>`select device_token from devices where user_id = ${userId}`;
    if (!device?.device_token) return false;
    const result = await this.apns.send({ token: device.device_token, pushType: "alert", priority: 10, payload: notificationPayload(alert), expiresAtMs });
    if (isDeadToken(result)) await this.sql`update devices set device_token = null where user_id = ${userId}`;
    if (result.status !== 200) this.log.warn({ alert: alert.key, ...result }, "notification push failed");
    return result.status === 200;
  }

  private async pushInterval(observation: Observation, now: number): Promise<number> {
    const { level } = await this.budget();
    return pollInterval(observation.snapshot, observation.state, now, level) ?? POLL_INTERVALS.finalHour;
  }

  async activeActivities(flightId: number): Promise<ActivityRow[]> {
    return this.sql<ActivityRow[]>`
      select id, user_id, activity_id, push_token, last_content_state, last_push_timestamp, started_at from live_activities
      where flight_id = ${flightId} and ended_at is null and push_token is not null`;
  }

  private timestamp(activity: ActivityRow, now: number): number {
    return Math.max(Math.floor(now / 1000), Number(activity.last_push_timestamp) + 1);
  }

  private async pushToActivity(activity: ActivityRow, payload: { aps: { timestamp: number } }, priority: PushRequest["priority"], state: ContentState | null, expiresAtMs: number): Promise<boolean> {
    if (!this.apns) return false;
    const result = await this.apns.send({ token: activity.push_token, pushType: "liveactivity", priority, payload, expiresAtMs });
    if (result.status === 200) {
      activity.last_push_timestamp = String(payload.aps.timestamp);
      await this.sql`update live_activities set last_content_state = ${state ? this.sql.json(state as never) : null}, last_push_timestamp = ${payload.aps.timestamp} where id = ${activity.id}`;
      return true;
    }
    this.log.warn({ activityId: activity.activity_id, ...result }, "live activity push failed");
    if (isDeadToken(result)) await this.sql`update live_activities set ended_at = now() where id = ${activity.id}`;
    return false;
  }

  async poll(flight: FlightRow, now: number): Promise<void> {
    if (!this.aero) throw new Error("AEROAPI_KEY is not configured");
    try {
      const faFlightId = flight.fa_flight_id;
      if (!faFlightId) return await this.resolvePending(flight, now);
      const [latest] = await this.sql<{ id: number; normalized: FlightSnapshot; fetched_at: Date }[]>`
        select id, normalized, fetched_at from flight_snapshots where flight_id = ${flight.id} and kind = 'flight'
        order by fetched_at desc, id desc limit 1`;
      if (latest && inAirportWindow(latest.normalized, flight, now)) {
        const before = flight;
        flight = await this.refreshAirportData(flight, latest.normalized, now);
        const aeroInterval = pollInterval(latest.normalized, flight.state, now, "ok") ?? POLL_INTERVALS.finalHour;
        if (now - latest.fetched_at.getTime() < aeroInterval - 10_000) return await this.applyAirportData(before, flight, latest.id, now);
      }
      const raw = await this.sharedFlight(faFlightId, now);
      if (!raw) {
        this.log.warn({ flightId: flight.id }, "flight no longer returned by AeroAPI");
        await this.sql`update flights set next_poll_at = ${new Date(now + 60 * MINUTE)} where id = ${flight.id}`;
        return;
      }
      const snapshot = normalize(raw);
      const inbound = await this.latestSnapshot(flight.id, "inbound");
      const inboundRaw = !flight.followed && shouldPollInbound(snapshot, inbound, now) ? await this.sharedFlight(snapshot.inboundFaFlightId!, now) : null;
      const previousLegId = inboundRaw && !departed(normalize(inboundRaw)) ? inboundRaw.inbound_fa_flight_id : null;
      const previousLegRaw = previousLegId ? await this.sharedFlight(previousLegId, now) : null;
      await this.ingest(flight, raw, inboundRaw, now, previousLegRaw);
    } catch (error) {
      if (!(error instanceof BudgetExhaustedError)) throw error;
      await this.sql`update flights set next_poll_at = null where id = ${flight.id}`;
      await this.notifyBudgetExhausted();
    }
  }

  private async fetchAirportTerminal(flight: FlightRow, s: FlightSnapshot): Promise<FlightRow> {
    try {
      const terminal = await airportTerminal(flight.ident, s);
      if (!terminal) return flight;
      await this.sql`update flights set airport_terminal = ${terminal} where id = ${flight.id}`;
      return { ...flight, airport_terminal: terminal };
    } catch (error) {
      this.log.warn({ err: error, flightId: flight.id }, "airport terminal unavailable");
      return flight;
    }
  }

  private async refreshAirLabs(flight: FlightRow, s: FlightSnapshot, now: number): Promise<FlightRow> {
    if (!this.config.airLabsApiKey) return flight;
    try {
      const estimate = await fetchEstimate(this.config.airLabsApiKey, s);
      const [updated] = await this.sql<FlightRow[]>`
        update flights set airlabs_out = ${estimate?.out ?? null}, airlabs_in = ${estimate?.in ?? null}, airlabs_at = ${new Date(now)} where id = ${flight.id} returning *`;
      return updated!;
    } catch (error) {
      this.log.warn({ err: error, flightId: flight.id }, "AirLabs unavailable");
      return flight;
    }
  }

  private async refreshAirportData(flight: FlightRow, s: FlightSnapshot, now: number): Promise<FlightRow> {
    const at = new Date(now);
    let result = flight;
    try {
      if (inDepartureWindow(s, now) || inEarlyDepartureWindow(s, now)) {
        const departure = await airportDeparture(flight.airport_flight_id, flight.ident, s);
        if (departure) {
          await this.sql`update flights set airport_flight_id = ${departure.id}, gate_status = ${departure.status}, airport_gate = ${departure.gate},
            airport_delayed = ${departure.delayed ?? false}, gate_status_at = ${at} where id = ${flight.id}`;
          result = { ...result, airport_flight_id: departure.id, gate_status: departure.status, airport_gate: departure.gate, airport_delayed: departure.delayed ?? false, gate_status_at: at };
        }
      }
      if (inArrivalWindow(s, now)) {
        const arrival = await airportArrival(flight.arrival_airport_flight_id, flight.ident, s);
        if (arrival) {
          await this.sql`update flights set arrival_airport_flight_id = ${arrival.id}, arrival_belt = ${arrival.belt}, arrival_exit = ${arrival.exit},
            baggage_delivering = ${arrival.baggageDelivering}, arrival_data_at = ${at} where id = ${flight.id}`;
          result = {
            ...result,
            arrival_airport_flight_id: arrival.id,
            arrival_belt: arrival.belt,
            arrival_exit: arrival.exit,
            baggage_delivering: arrival.baggageDelivering,
            arrival_data_at: at,
          };
        }
      }
    } catch (error) {
      this.log.warn({ err: error, flightId: flight.id }, "airport data unavailable");
    }
    return result;
  }

  private async applyAirportData(before: FlightRow, flight: FlightRow, snapshotId: number, now: number): Promise<void> {
    const previous = await this.observe(before, now);
    const next = await this.observe(flight, now);
    const stored = await this.latestSnapshot(flight.id, "flight");
    if (!previous || !next || !stored) return;
    const official = withAirportData(stored, flight, now);
    previous.state = before.state;
    previous.delayExpected = before.delay_expected;
    previous.boardingStarted = before.boarding_alerted;
    const events = diff(previous, next);
    const alerts = (checkedBags: boolean | null) => alertsFor(flight, events, next, checkedBags);
    const { alertedEvents, alertedDelayMinutes } = alerts(null);
    const eventIds = await this.sql.begin(async (tx) => {
      const ids = await insertEvents(tx, flight.id, events, alertedEvents);
      if (JSON.stringify(official) !== JSON.stringify(stored)) {
        await tx`update flight_snapshots set normalized = ${tx.json(official as never)} where id = ${snapshotId}`;
      }
      await tx`update flights set state = ${next.state}, delay_expected = ${next.delayExpected}, boarding_alerted = ${next.boardingStarted}, alerted_delay_minutes = ${alertedDelayMinutes},
        next_poll_at = ${new Date(now + GATE_STATUS_INTERVAL_MS)} where id = ${flight.id}`;
      return ids;
    });
    const sent = await this.syncLiveActivity({ ...flight, state: next.state }, next, (checkedBags) => alerts(checkedBags).alert, previous.state !== next.state, now);
    if (sent && eventIds.length > 0) await this.sql`update flight_events set pushed = true where id in ${this.sql(eventIds)}`;
  }

  private async sharedFlight(faFlightId: string, now: number): Promise<AeroFlight | null> {
    const [cached] = await this.sql<{ payload: AeroFlight; cached_at: Date }[]>`
      select payload, cached_at from lookup_cache where fa_flight_id = ${faFlightId}`;
    if (cached) {
      const snapshot = normalize(cached.payload);
      const interval = pollInterval(snapshot, deriveState(snapshot, now), now, "ok") ?? POLL_INTERVALS.finalHour;
      if (now - cached.cached_at.getTime() < interval - 10_000) return cached.payload;
    }
    const raw = await this.aero!.flightById(faFlightId);
    if (raw) {
      await this.sql`insert into lookup_cache (fa_flight_id, payload, cached_at) values (${faFlightId}, ${this.sql.json(raw as never)}, ${new Date(now)})
        on conflict (fa_flight_id) do update set payload = excluded.payload, cached_at = excluded.cached_at`;
    }
    return raw;
  }

  async sharedResolution(ident: string, date: string, now: number): Promise<Resolution> {
    if (searchWindow(date, now).kind !== "window") return resolveFlight(this.aero!, ident, date, now);
    const [cached] = await this.sql<{ flights: AeroFlight[] }[]>`
      select flights from resolution_cache where ident = ${ident} and flight_date = ${date} and cached_at > ${new Date(now - SHARED_RESOLUTION_MS)}`;
    if (cached) return { kind: "found", flights: cached.flights };
    const result = await resolveFlight(this.aero!, ident, date, now);
    if (result.kind === "found") {
      await this.sql`insert into resolution_cache (ident, flight_date, flights, cached_at) values (${ident}, ${date}, ${this.sql.json(result.flights as never)}, ${new Date(now)})
        on conflict (ident, flight_date) do update set flights = excluded.flights, cached_at = excluded.cached_at`;
    }
    return result;
  }

  private async resolvePending(flight: FlightRow, now: number): Promise<void> {
    const date = flight.flight_date.toISOString().slice(0, 10);
    const result = await this.sharedResolution(flight.ident, date, now);
    const plannedOut = isoToMs(flight.schedule?.scheduled_out ?? null);
    const raw =
      result.kind !== "found" ? undefined
      : result.flights.length === 1 ? result.flights[0]
      : result.flights.find((f) => plannedOut !== null && isoToMs(f.scheduled_out ?? f.scheduled_off ?? null) === plannedOut);
    if (raw) {
      await this.sql`update flights set fa_flight_id = ${raw.fa_flight_id} where id = ${flight.id}`;
      await this.ingest({ ...flight, fa_flight_id: raw.fa_flight_id }, raw, null, now);
      return;
    }
    if (result.kind === "too_late") {
      await this.sql`update flights set archived = true, next_poll_at = null where id = ${flight.id}`;
      return;
    }
    if (result.kind === "found" && result.flights.length > 1) {
      this.log.warn({ flightId: flight.id, candidates: result.flights.map((f) => f.fa_flight_id) }, "ambiguous flight, keeping pending");
    }
    const retryAt = result.kind === "too_early" ? Math.min(now + POLL_INTERVALS.unresolved, result.searchableAt) : now + POLL_INTERVALS.unresolved;
    await this.sql`update flights set next_poll_at = ${new Date(Math.max(retryAt, now + MINUTE))} where id = ${flight.id}`;
  }

  async notifyBudgetExhausted(): Promise<void> {
    const { spentUsd } = await this.budget();
    const key = `budget_exhausted:${new Date().toISOString().slice(0, 7)}`;
    const [inserted] = await this.sql`insert into notifications_sent (key) values (${key}) on conflict do nothing returning key`;
    if (!inserted) return;
    this.log.warn({ spentUsd }, "AeroAPI budget exhausted, polling stopped");
    const alert = { key: "alert.budget_exhausted", args: [spentUsd.toFixed(2), this.config.aeroApiMonthlyBudgetUsd.toFixed(2)] };
    for (const { user_id } of await this.sql<{ user_id: number }[]>`select user_id from devices where device_token is not null`) {
      await this.notify(user_id, alert, Date.now() + 24 * 60 * MINUTE);
    }
  }
}

const alertsFor = (flight: FlightRow, events: FlightEvent[], next: Observation, checkedBags: boolean | null) => {
  const ident = displayIdent(flight.ident, next.snapshot);
  return flight.followed
    ? followedAlertFor(events, next, flight.alerted_delay_minutes, ident, flight.traveler_name)
    : alertFor(events, next, flight.alerted_delay_minutes, ident, checkedBags);
};

async function insertEvents(sql: postgres.TransactionSql, flightId: number, events: FlightEvent[], alerted: FlightEvent[]): Promise<number[]> {
  const ids: number[] = [];
  for (const event of events) {
    const [row] = await sql<{ id: number }[]>`
      insert into flight_events (flight_id, type, old_value, new_value, alert)
      values (${flightId}, ${event.type}, ${sql.json(event.oldValue as never)}, ${sql.json(event.newValue as never)}, ${alerted.includes(event)})
      returning id`;
    if (row && alerted.includes(event)) ids.push(row.id);
  }
  return ids;
}

export type Resolution =
  | { kind: "found"; flights: AeroFlight[] }
  | { kind: "too_early"; searchableAt: number }
  | { kind: "too_late" };

const DAY = 24 * 60 * MINUTE;
const API_LOOKBACK_MS = 10 * DAY;
const API_LOOKAHEAD_MS = 2 * DAY;

export function localDate(iso: string, timeZone: string): string {
  return new Intl.DateTimeFormat("en-CA", { timeZone, year: "numeric", month: "2-digit", day: "2-digit" }).format(new Date(iso));
}

export function searchWindow(date: string, now: number): Resolution | { kind: "window"; start: Date; end: Date } {
  const dayStart = Date.parse(`${date}T00:00:00Z`);
  const start = Math.max(dayStart - 14 * 60 * MINUTE, now - API_LOOKBACK_MS + MINUTE);
  const end = Math.min(dayStart + DAY + 14 * 60 * MINUTE, now + API_LOOKAHEAD_MS - MINUTE);
  if (start >= end) {
    return dayStart > now ? { kind: "too_early", searchableAt: dayStart - 14 * 60 * MINUTE - API_LOOKAHEAD_MS + 2 * MINUTE } : { kind: "too_late" };
  }
  return { kind: "window", start: new Date(start), end: new Date(end) };
}

export async function resolveRoute(aero: AeroApi, origin: string, destination: string, date: string, now: number): Promise<Resolution> {
  const window = searchWindow(date, now);
  if (window.kind !== "window") return window;
  const flights = await aero.flightsBetween(origin, destination, window.start, window.end);
  const onDate = flights.filter((f) => {
    const out = f.scheduled_out ?? f.scheduled_off;
    return out && localDate(out, f.origin?.timezone ?? "UTC") === date;
  });
  return { kind: "found", flights: onDate.sort((a, b) => (a.scheduled_out ?? "").localeCompare(b.scheduled_out ?? "")) };
}

export async function lookupSchedule(aero: AeroApi, query: { ident: string } | { origin: string; destination: string }, date: string, now: number): Promise<AeroFlight[]> {
  const window = scheduleWindow(date, now);
  const parts = "ident" in query ? splitIdent(query.ident) : null;
  if (!window || ("ident" in query && !parts)) return [];
  const scheduleQuery: ScheduleQuery = parts ? { airline: parts.airline, flightNumber: parts.number } : (query as { origin: string; destination: string });
  const entries = await aero.schedules(scheduleQuery, window.start, window.end);
  const exact = "ident" in query ? entries.filter((e) => [e.ident, e.ident_iata, e.ident_icao].includes(query.ident)) : [];
  const seen = new Set<string>();
  return (exact.length > 0 ? exact : entries)
    .map(scheduledAsFlight)
    .filter((f) => localDate(f.scheduled_out!, f.origin?.timezone ?? "UTC") === date)
    .filter((f) => {
      const key = `${f.origin?.code}:${f.scheduled_out}`;
      return !seen.has(key) && !!seen.add(key);
    })
    .sort((a, b) => a.scheduled_out!.localeCompare(b.scheduled_out!));
}

export async function resolveFlight(aero: AeroApi, ident: string, date: string, now: number): Promise<Resolution> {
  const window = searchWindow(date, now);
  if (window.kind !== "window") return window;
  const flights = await aero.flightsByIdent(ident, window.start, window.end);
  const onDate = flights.filter((f) => {
    const out = f.scheduled_out ?? f.scheduled_off;
    return out && localDate(out, f.origin?.timezone ?? "UTC") === date;
  });
  return { kind: "found", flights: onDate };
}
