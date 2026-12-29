import { timingSafeEqual } from "node:crypto";
import type { FastifyInstance } from "fastify";
import { hasLiveAirportData, lookupSchedule, resolveRoute, searchWindow, withManualGate, type FlightRow, type Tracker } from "./tracker.ts";
import { BudgetExhaustedError } from "./aeroapi.ts";
import { buildAttributes, buildContentState, NO_TRAVEL_DETAILS, type TravelDetails } from "./domain/contentState.ts";
import { flightDistanceKm } from "./domain/airportData.ts";
import { isScheduleKey } from "./domain/schedule.ts";
import type { Observation } from "./domain/diff.ts";
import type { FlightState } from "./domain/state.ts";
import { invalidateSchedule, tick } from "./scheduler.ts";
import { registerStayRoutes } from "./stays.ts";
import { registerTripRoutes } from "./trips.ts";
import { ownAccess, registerSharing, tokenAccess, userId, viewerId, visibility } from "./sharing.ts";
import { delayMinutes, displayIdent, normalize, type AeroFlight, type FlightSnapshot } from "./domain/snapshot.ts";

const tokenMatches = (header: string | undefined, expected: string | undefined): boolean => {
  if (!expected) return false;
  const given = Buffer.from(header ?? "");
  const wanted = Buffer.from(`Bearer ${expected}`);
  return given.length === wanted.length && timingSafeEqual(given, wanted);
};

const idParam = { type: "object", required: ["id"], properties: { id: { type: "integer" } } } as const;
const tokenBody = { type: "object", required: ["token"], properties: { token: { type: "string", minLength: 1 } } } as const;

const LOOKUP_CACHE_MINUTES = 15;

const candidate = (entered: string) => (f: AeroFlight) => {
  const s = normalize(f);
  return {
    faFlightId: s.faFlightId,
    ident: displayIdent(entered, s),
    origin: s.origin?.iata ?? s.origin?.code ?? null,
    destination: s.destination?.iata ?? s.destination?.code ?? null,
    originCity: s.origin?.city ?? null,
    destinationCity: s.destination?.city ?? null,
    originTimeZone: s.origin?.timeZone ?? null,
    destinationTimeZone: s.destination?.timeZone ?? null,
    scheduledOut: s.scheduledOut,
    scheduledIn: s.scheduledIn,
    expectedOut: s.actualOut ?? s.estimatedOut,
    expectedIn: s.actualIn ?? s.estimatedIn ?? s.estimatedOn,
    cancelled: s.cancelled,
    departed: s.actualOut !== null || s.actualOff !== null,
    arrived: s.actualOn !== null || s.actualIn !== null,
    planned: isScheduleKey(s.faFlightId),
  };
};

const searchWindowTooEarly = (date: string, now: number) => searchWindow(date, now).kind === "too_early";

const travelerName = { type: ["string", "null"], maxLength: 60 } as const;

const plannedObservation = (snapshot: FlightSnapshot, state: FlightState): Observation => ({
  snapshot,
  state,
  gateStatus: null,
  delayMinutes: delayMinutes(snapshot),
  predictedDelayMinutes: null,
  delayExpected: false,
  hasUntimedDelay: false,
  boardingAt: null,
  boardingStarted: false,
});

const lookupQuery = {
  type: "object",
  required: ["ident", "date"],
  properties: { ident: { type: "string", pattern: "^[A-Za-z0-9]{2,8}$" }, date: { type: "string", format: "date" } },
} as const;

export function registerRoutes(app: FastifyInstance, tracker: Tracker): void {
  const { sql, config } = tracker;

  app.get("/health", async () => ({ ok: true }));

  app.get("/internal/tick", async (request, reply) => {
    if (!tokenMatches(request.headers.authorization, config.cronSecret)) return reply.code(401).send({ error: "unauthorized" });
    if (!tracker.aero) return reply.code(503).send({ error: "aeroapi_not_configured" });
    return tick(tracker);
  });

  registerSharing(app, sql, tracker.apns);

  app.addHook("onRequest", async (request, reply) => {
    if (request.url === "/health" || request.url === "/internal/tick" || request.url.startsWith("/join/")) return;
    if (tokenMatches(request.headers.authorization, config.apiBearerToken)) {
      request.access = ownAccess(1);
      return;
    }
    request.access = await tokenAccess(sql, request.headers.authorization);
    if (!request.access) return reply.code(401).send({ error: "unauthorized" });
  });

  const cacheLookups = async (flights: AeroFlight[]) => {
    for (const flight of flights) {
      await sql`insert into lookup_cache (fa_flight_id, payload) values (${flight.fa_flight_id}, ${sql.json(flight as never)})
        on conflict (fa_flight_id) do update set payload = excluded.payload, cached_at = now()`;
    }
  };

  const withBudget = async <T>(run: () => Promise<T>): Promise<T | null> => {
    try {
      return await run();
    } catch (error) {
      if (error instanceof BudgetExhaustedError) return null;
      throw error;
    }
  };

  app.get<{ Querystring: { ident: string; date: string } }>("/flights/lookup", { schema: { querystring: lookupQuery } }, async (request, reply) => {
    if (!tracker.aero) return reply.code(503).send({ error: "aeroapi_not_configured" });
    let resolution;
    try {
      resolution = await tracker.sharedResolution(request.query.ident.toUpperCase(), request.query.date, Date.now());
    } catch (error) {
      if (error instanceof BudgetExhaustedError) return reply.code(503).send({ error: "budget_exhausted" });
      throw error;
    }
    if (resolution.kind === "too_late") return reply.code(422).send({ error: "flight_too_old" });
    await sql`delete from lookup_cache where cached_at < now() - interval '1 day'`;
    await sql`delete from resolution_cache where cached_at < now() - interval '1 day'`;
    if (resolution.kind === "too_early") {
      const planned = await withBudget(() => lookupSchedule(tracker.aero!, { ident: request.query.ident.toUpperCase() }, request.query.date, Date.now()));
      if (!planned) return reply.code(503).send({ error: "budget_exhausted" });
      await cacheLookups(planned);
      return { candidates: planned.map(candidate(request.query.ident)), searchableAt: new Date(resolution.searchableAt).toISOString() };
    }
    await cacheLookups(resolution.flights);
    return { candidates: resolution.flights.map(candidate(request.query.ident)), searchableAt: null };
  });

  const routeQuery = {
    type: "object",
    required: ["origin", "destination", "date"],
    properties: {
      origin: { type: "string", pattern: "^[A-Za-z0-9]{3,4}$" },
      destination: { type: "string", pattern: "^[A-Za-z0-9]{3,4}$" },
      date: { type: "string", format: "date" },
    },
  } as const;

  app.get<{ Querystring: { origin: string; destination: string; date: string } }>("/routes/lookup", { schema: { querystring: routeQuery } }, async (request, reply) => {
    if (!tracker.aero) return reply.code(503).send({ error: "aeroapi_not_configured" });
    const { origin, destination, date } = request.query;
    let resolution;
    try {
      resolution = await resolveRoute(tracker.aero, origin.toUpperCase(), destination.toUpperCase(), date, Date.now());
    } catch (error) {
      if (error instanceof BudgetExhaustedError) return reply.code(503).send({ error: "budget_exhausted" });
      throw error;
    }
    if (resolution.kind === "too_late") return reply.code(422).send({ error: "flight_too_old" });
    if (resolution.kind === "too_early") {
      const route = { origin: origin.toUpperCase(), destination: destination.toUpperCase() };
      const planned = await withBudget(() => lookupSchedule(tracker.aero!, route, date, Date.now()));
      if (!planned) return reply.code(503).send({ error: "budget_exhausted" });
      await cacheLookups(planned);
      return { candidates: planned.map(candidate("")), searchableAt: new Date(resolution.searchableAt).toISOString() };
    }
    await cacheLookups(resolution.flights);
    return { candidates: resolution.flights.map(candidate("")), searchableAt: null };
  });

  const findFlight = async (id: number, user: number) => (await sql<FlightRow[]>`select * from flights where id = ${id} and user_id = ${user}`)[0];

  const present = async (flight: FlightRow, viewer: number) => {
    const now = Date.now();
    const tracked = await tracker.observe(flight, now);
    const observation = tracked ?? (flight.schedule ? plannedObservation(normalize(flight.schedule), flight.state) : null);
    const traveler = (await tracker.travelers(flight.id)).get(viewer) ?? NO_TRAVEL_DETAILS;
    const isManualGate = tracked !== null && flight.manual_gate !== null && tracked.snapshot.gateOrigin !== (await tracker.officialGate(flight, now));
    const updatedAt = async () => (await sql<{ at: Date | null }[]>`select max(fetched_at) as at from flight_snapshots where flight_id = ${flight.id} and kind = 'flight'`)[0]?.at ?? null;
    return {
      id: flight.id,
      ownerId: flight.user_id,
      shared: flight.user_id !== viewer,
      ident: flight.ident,
      date: flight.flight_date.toISOString().slice(0, 10),
      faFlightId: flight.fa_flight_id,
      state: observation?.state ?? flight.state,
      archived: flight.archived,
      followed: flight.followed,
      travelerName: flight.traveler_name,
      pickup: flight.pickup,
      nextPollAt: flight.next_poll_at,
      snapshot: observation?.snapshot ?? null,
      attributes: observation ? buildAttributes(flight.id, flight.ident, observation.snapshot) : null,
      contentState: observation ? buildContentState(observation, await tracker.previousGate(flight.id), now, traveler) : null,
      aircraftLegs: tracked && !flight.archived ? await tracker.aircraftLegs(flight, tracked.snapshot, now) : [],
      liveActivityActive: (await tracker.activeActivities(flight.id)).some((activity) => activity.user_id === viewer),
      seats: traveler.seats,
      boardingGroup: traveler.boarding_group,
      checkedBags: traveler.checked_bags,
      distanceKm: observation ? flightDistanceKm(observation.snapshot) : null,
      source: !tracked
        ? (flight.schedule ? { provider: "schedule", updatedAt: null } : null)
        : isManualGate
        ? { provider: "manual", updatedAt: await updatedAt() }
        : hasLiveAirportData(flight, now) || (flight.airport_gate && !observation?.snapshot.actualOut && observation?.snapshot.gateOrigin === flight.airport_gate)
        ? { provider: "airport", updatedAt: flight.gate_status_at }
        : { provider: "flightaware", updatedAt: await updatedAt() },
    };
  };

  app.post<{ Body: { ident: string; date: string; faFlightId?: string; tripId?: number; following?: { name: string | null } } }>(
    "/flights",
    {
      schema: {
        body: {
          type: "object",
          required: ["ident", "date"],
          properties: {
            ident: { type: "string", pattern: "^[A-Za-z0-9]{2,8}$" },
            date: { type: "string", format: "date" },
            faFlightId: { type: "string" },
            tripId: { type: "integer" },
            following: { type: "object", required: ["name"], properties: { name: travelerName } },
          },
        },
      },
    },
    async (request, reply) => {
      if (!tracker.aero) return reply.code(503).send({ error: "aeroapi_not_configured" });
      const ident = request.body.ident.toUpperCase();
      const { date, faFlightId, following } = request.body;
      const user = userId(request);
      const name = following?.name?.trim() || null;
      const alreadyAdded = async (flight: FlightRow) => {
        if (!flight.followed || following) return present(flight, viewerId(request));
        const [own] = await sql<FlightRow[]>`
          update flights set followed = false, traveler_name = null, pickup = false, next_poll_at = least(next_poll_at, now()) where id = ${flight.id} returning *`;
        await invalidateSchedule();
        return present(own!, viewerId(request));
      };
      const now = Date.now();

      if (isScheduleKey(faFlightId) || searchWindowTooEarly(date, now)) {
        const [existing] = await sql<FlightRow[]>`select * from flights where ident = ${ident} and flight_date = ${date} and user_id = ${user}`;
        if (existing) return reply.code(200).send(await alreadyAdded(existing));
        const [cachedPlan] = isScheduleKey(faFlightId)
          ? await sql<{ payload: AeroFlight }[]>`select payload from lookup_cache where fa_flight_id = ${faFlightId!}`
          : [];
        const planned = cachedPlan ? [cachedPlan.payload] : await withBudget(() => lookupSchedule(tracker.aero!, { ident }, date, now));
        if (!planned) return reply.code(503).send({ error: "budget_exhausted" });
        const matches = faFlightId ? planned.filter((f) => f.fa_flight_id === faFlightId) : planned;
        if (matches.length > 1) {
          await cacheLookups(matches);
          return reply.code(300).send({ candidates: matches.map(candidate(ident)) });
        }
        const window = searchWindow(date, now);
        const searchableAt = window.kind === "too_early" ? window.searchableAt : now;
        const schedule = matches[0] ?? null;
        const [flight] = await sql<FlightRow[]>`
          insert into flights (user_id, ident, flight_date, next_poll_at, schedule, followed, traveler_name)
          values (${user}, ${ident}, ${date}, ${new Date(searchableAt)}, ${schedule ? sql.json(schedule as never) : null}, ${!!following}, ${name})
          returning *`;
        await invalidateSchedule();
        return reply.code(201).send(await present(flight!, viewerId(request)));
      }

      const [cached] = faFlightId
        ? await sql<{ payload: AeroFlight }[]>`
            select payload from lookup_cache
            where fa_flight_id = ${faFlightId} and cached_at > now() - make_interval(mins => ${LOOKUP_CACHE_MINUTES})`
        : [];
      let resolution;
      try {
        resolution = cached ? { kind: "found" as const, flights: [cached.payload] } : await tracker.sharedResolution(ident, date, now);
      } catch (error) {
        if (error instanceof BudgetExhaustedError) return reply.code(503).send({ error: "budget_exhausted" });
        throw error;
      }
      if (resolution.kind === "too_late") return reply.code(422).send({ error: "flight_too_old" });

      const matches = resolution.kind === "found" ? resolution.flights.filter((f) => !faFlightId || f.fa_flight_id === faFlightId) : [];
      if (matches.length > 1) return reply.code(300).send({ candidates: matches.map(candidate(ident)) });
      if (resolution.kind === "found" && matches.length === 0) return reply.code(404).send({ error: "flight_not_found" });

      const raw = matches[0] ?? null;
      if (raw) {
        const [existing] = await sql<FlightRow[]>`select * from flights where fa_flight_id = ${raw.fa_flight_id} and user_id = ${user}`;
        if (existing) return reply.code(200).send(await alreadyAdded(existing));
      }
      const [flight] = await sql<FlightRow[]>`
        insert into flights (user_id, ident, flight_date, fa_flight_id, next_poll_at, followed, traveler_name)
        values (${user}, ${ident}, ${date}, ${raw?.fa_flight_id ?? null}, ${new Date(resolution.kind === "too_early" ? resolution.searchableAt : now)}, ${!!following}, ${name})
        returning *`;
      if (raw) await tracker.ingest(flight!, raw, null, now);
      await invalidateSchedule();
      return reply.code(201).send(await present((await findFlight(flight!.id, user))!, viewerId(request)));
    },
  );

  app.get("/flights", async (request) => {
    const { owners, flightVisible } = await visibility(sql, viewerId(request));
    const flights = await sql<FlightRow[]>`
      select * from flights where user_id = any(${owners}) and (not followed or user_id = ${viewerId(request)}) and (not archived or flight_date >= current_date - 1)
      order by flight_date, id`;
    return Promise.all(flights.filter((f) => flightVisible(f.user_id, f.id, f.flight_date.toISOString().slice(0, 10))).map((f) => present(f, viewerId(request))));
  });

  app.get("/flights/past", async (request) => {
    const { owners, flightVisible } = await visibility(sql, viewerId(request));
    const now = Date.now();
    const rows = await sql<(FlightRow & TravelDetails & { normalized: FlightSnapshot | null })[]>`
      select f.*, s.normalized, coalesce(p.seats, '{}') as seats, p.boarding_group, p.checked_bags from flights f
      left join flight_travelers p on p.flight_id = f.id and p.user_id = ${viewerId(request)}
      left join lateral (
        select normalized from flight_snapshots where flight_id = f.id and kind = 'flight' order by fetched_at desc, id desc limit 1
      ) s on true
      where f.user_id = any(${owners}) and f.archived and not f.replay and not f.followed
      order by f.flight_date desc, f.id desc`;
    return rows.flatMap((row) => {
      if (!flightVisible(row.user_id, row.id, row.flight_date.toISOString().slice(0, 10))) return [];
      const snapshot = (row.normalized && withManualGate(row.normalized, row)) ?? (row.schedule ? normalize(row.schedule) : null);
      if (!snapshot) return [];
      const observation = plannedObservation(snapshot, row.state);
      return [{
        id: row.id,
        ownerId: row.user_id,
        shared: row.user_id !== viewerId(request),
        ident: row.ident,
        date: row.flight_date.toISOString().slice(0, 10),
        faFlightId: row.fa_flight_id,
        state: row.state,
        archived: true,
        snapshot,
        attributes: buildAttributes(row.id, row.ident, snapshot),
        contentState: buildContentState(observation, null, now, row),
        liveActivityActive: false,
        seats: row.seats,
        boardingGroup: row.boarding_group,
        checkedBags: row.checked_bags,
        distanceKm: flightDistanceKm(snapshot),
      }];
    });
  });

  app.get<{ Params: { id: number } }>("/flights/:id", { schema: { params: idParam } }, async (request, reply) => {
    const flight = await findFlight(request.params.id, userId(request));
    if (!flight) return reply.code(404).send({ error: "not_found" });
    const events = await sql`
      select type, old_value as "oldValue", new_value as "newValue", alert, pushed, created_at as "createdAt"
      from flight_events where flight_id = ${flight.id} order by created_at desc, id desc limit 100`;
    return { ...(await present(flight, viewerId(request))), events };
  });

  app.patch<{ Params: { id: number }; Body: { seats: string[]; boardingGroup?: string | null; checkedBags?: boolean | null } }>(
    "/flights/:id",
    {
      schema: {
        params: idParam,
        body: {
          type: "object",
          required: ["seats"],
          properties: {
            seats: { type: "array", maxItems: 9, items: { type: "string", pattern: "^[0-9]{1,3}[A-Za-z]$" } },
            boardingGroup: { type: ["string", "null"], maxLength: 20 },
            checkedBags: { type: ["boolean", "null"] },
          },
        },
      },
    },
    async (request, reply) => {
      const flight = await findFlight(request.params.id, userId(request));
      if (!flight) return reply.code(404).send({ error: "not_found" });
      const seats = [...new Set(request.body.seats.map((seat) => seat.toUpperCase()))];
      const boardingGroup = request.body.boardingGroup?.trim() || null;
      await sql`
        insert into flight_travelers (flight_id, user_id, seats, boarding_group, checked_bags)
        values (${flight.id}, ${viewerId(request)}, ${seats}, ${boardingGroup}, ${request.body.checkedBags ?? null})
        on conflict (flight_id, user_id) do update set seats = excluded.seats, boarding_group = excluded.boarding_group, checked_bags = excluded.checked_bags`;
      const now = Date.now();
      const observation = await tracker.observe(flight, now);
      if (observation) await tracker.syncLiveActivity(flight, observation, () => null, false, now);
      return present(flight, viewerId(request));
    },
  );

  app.put<{ Params: { id: number }; Body: { gate: string | null } }>(
    "/flights/:id/gate",
    {
      schema: {
        params: idParam,
        body: { type: "object", required: ["gate"], properties: { gate: { type: ["string", "null"], pattern: "^[A-Za-z0-9]{1,6}$" } } },
      },
    },
    async (request, reply) => {
      const flight = await findFlight(request.params.id, userId(request));
      if (!flight) return reply.code(404).send({ error: "not_found" });
      const updated = await tracker.setManualGate(flight, request.body.gate?.toUpperCase() ?? null, Date.now());
      return present(updated, viewerId(request));
    },
  );

  app.put<{ Params: { id: number }; Body: { boardingAt: string | null } }>(
    "/flights/:id/boarding",
    { schema: { params: idParam, body: { type: "object", required: ["boardingAt"], properties: { boardingAt: { type: ["string", "null"], format: "date-time" } } } } },
    async (request, reply) => {
      const flight = await findFlight(request.params.id, userId(request));
      if (!flight) return reply.code(404).send({ error: "not_found" });
      const updated = await tracker.setManualBoarding(flight, request.body.boardingAt === null ? null : new Date(request.body.boardingAt), Date.now());
      await invalidateSchedule();
      return present(updated, viewerId(request));
    },
  );

  app.put<{ Params: { id: number }; Body: { name: string | null; pickup: boolean } }>(
    "/flights/:id/following",
    { schema: { params: idParam, body: { type: "object", required: ["name", "pickup"], properties: { name: travelerName, pickup: { type: "boolean" } } } } },
    async (request, reply) => {
      const flight = await findFlight(request.params.id, userId(request));
      if (!flight?.followed) return reply.code(404).send({ error: "not_found" });
      const updated = await tracker.setFollowing(flight, request.body.name?.trim() || null, request.body.pickup, Date.now());
      await invalidateSchedule();
      return present(updated, viewerId(request));
    },
  );

  app.delete<{ Params: { id: number } }>("/flights/:id", { schema: { params: idParam } }, async (request, reply) => {
    const flight = await findFlight(request.params.id, userId(request));
    if (!flight) return reply.code(404).send({ error: "not_found" });
    await tracker.endLiveActivities(flight, Date.now());
    await sql`delete from flights where id = ${flight.id}`;
    await invalidateSchedule();
    return reply.code(204).send();
  });

  app.post<{ Body: { token: string } }>("/devices/push-to-start-token", { schema: { body: tokenBody } }, async (request) => {
    await sql`update devices set push_to_start_token = null where push_to_start_token = ${request.body.token} and user_id <> ${userId(request)}`;
    await sql`insert into devices (user_id, push_to_start_token) values (${userId(request)}, ${request.body.token})
      on conflict (user_id) do update set push_to_start_token = excluded.push_to_start_token, updated_at = now()`;
    return { ok: true };
  });

  app.post<{ Body: { token: string } }>("/devices/device-token", { schema: { body: tokenBody } }, async (request) => {
    await sql`update devices set device_token = null where device_token = ${request.body.token} and user_id <> ${userId(request)}`;
    await sql`insert into devices (user_id, device_token) values (${userId(request)}, ${request.body.token})
      on conflict (user_id) do update set device_token = excluded.device_token, updated_at = now()`;
    return { ok: true };
  });

  app.post<{ Params: { id: number }; Body: { activityId: string; pushToken: string } }>(
    "/flights/:id/live-activity",
    {
      schema: {
        params: idParam,
        body: {
          type: "object",
          required: ["activityId", "pushToken"],
          properties: { activityId: { type: "string", minLength: 1 }, pushToken: { type: "string", minLength: 1 } },
        },
      },
    },
    async (request, reply) => {
      const flight = await findFlight(request.params.id, userId(request));
      if (!flight) return reply.code(404).send({ error: "not_found" });
      const { activityId, pushToken } = request.body;
      await sql`insert into live_activities (flight_id, user_id, activity_id, push_token) values (${flight.id}, ${viewerId(request)}, ${activityId}, ${pushToken})
        on conflict (activity_id) do update set push_token = excluded.push_token, ended_at = null`;
      await tracker.claimDepartureStart(flight.id, viewerId(request), Date.now());
      return { ok: true };
    },
  );

  app.post<{ Params: { id: number }; Body: { activityId?: string } | undefined }>(
    "/flights/:id/live-activity/end",
    { schema: { params: idParam, body: { type: ["object", "null"], properties: { activityId: { type: "string", minLength: 1 } } } } },
    async (request, reply) => {
      const flight = await findFlight(request.params.id, userId(request));
      if (!flight) return reply.code(404).send({ error: "not_found" });
      const activityId = request.body?.activityId ?? null;
      await sql`update live_activities set ended_at = now()
        where flight_id = ${flight.id} and user_id = ${viewerId(request)} and ended_at is null and (${activityId}::text is null or activity_id = ${activityId})`;
      await tracker.claimDepartureStart(flight.id, viewerId(request), Date.now());
      return { ok: true };
    },
  );

  registerStayRoutes(app, sql);
  registerTripRoutes(app, sql, config.geminiApiKey);
}
