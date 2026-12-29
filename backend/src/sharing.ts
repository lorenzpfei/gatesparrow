import { createHash, randomBytes } from "node:crypto";
import { waitUntil } from "@vercel/functions";
import type { FastifyInstance, FastifyRequest } from "fastify";
import type { Sql } from "./db.ts";
import { isDeadToken, type Apns } from "./push/apns.ts";

export type Access = { userId: number; viewerId: number };

declare module "fastify" {
  interface FastifyRequest {
    access: Access | null;
  }
}

export type TripScope = {
  tripId: number;
  start: string;
  end: string;
  excludedFlightIds: number[];
  excludedStayIds: number[];
  flightVisible: (id: number, date: string) => boolean;
  stayVisible: (id: number, checkIn: string, checkOut: string) => boolean;
};

const day = (date: Date) => date.toISOString().slice(0, 10);
const hash = (token: string) => createHash("sha256").update(token).digest("hex");

export const userId = (request: FastifyRequest): number => request.access!.userId;

export const viewerId = (request: FastifyRequest): number => request.access!.viewerId;

export const ownAccess = (user: number): Access => ({ userId: user, viewerId: user });

export async function createUser(sql: Sql, name: string): Promise<string> {
  const token = randomBytes(24).toString("base64url");
  await sql`insert into users (name, token_hash) values (${name}, ${hash(token)})`;
  return token;
}

export async function tokenAccess(sql: Sql, header: string | undefined): Promise<Access | null> {
  const token = header?.match(/^Bearer (\S{20,200})$/)?.[1];
  if (!token) return null;
  const [user] = await sql<{ id: number }[]>`select id from users where token_hash = ${hash(token)}`;
  if (user) return ownAccess(user.id);
  const created = await createInvitedUser(sql, hash(token));
  return created === null ? null : ownAccess(created);
}

async function createInvitedUser(sql: Sql, tokenHash: string): Promise<number | null> {
  return sql.begin(async (tx) => {
    const [share] = await tx<{ id: number; label: string | null; member_user_id: number | null }[]>`
      select s.id, s.label, s.member_user_id from trip_shares s join trips t on t.id = s.trip_id
      where s.token_hash = ${tokenHash} and s.revoked_at is null and t.deleted_at is null for update of s`;
    if (!share) return null;
    if (share.member_user_id !== null) return (await tx<{ id: number }[]>`select id from users where token_hash = ${tokenHash}`)[0]?.id ?? null;
    const [user] = await tx<{ id: number }[]>`insert into users (name, token_hash) values (${share.label ?? "Invited"}, ${tokenHash}) returning id`;
    await tx`update trip_shares set member_user_id = ${user!.id}, last_seen_at = now() where id = ${share.id}`;
    return user!.id;
  });
}

type SharedTrip = { access: Access; scope: TripScope };

async function sharedTrips(sql: Sql, viewer: number): Promise<SharedTrip[]> {
  const rows = await sql<{ trip_id: number; user_id: number; start_date: Date; end_date: Date; excluded_flight_ids: number[]; excluded_stay_ids: number[] }[]>`
    update trip_shares s set last_seen_at = now()
    from trips t
    where s.member_user_id = ${viewer} and s.revoked_at is null and t.id = s.trip_id and t.deleted_at is null
    returning t.id as trip_id, t.user_id, t.start_date, t.end_date, t.excluded_flight_ids, t.excluded_stay_ids`;
  return rows.map((row) => ({
    access: { userId: row.user_id, viewerId: viewer },
    scope: scopeFor(row.trip_id, { start: day(row.start_date), end: day(row.end_date), excludedFlightIds: row.excluded_flight_ids, excludedStayIds: row.excluded_stay_ids }),
  }));
}

export type Visibility = {
  owners: number[];
  tripIds: number[];
  flightVisible: (ownerId: number, id: number, date: string) => boolean;
  stayVisible: (ownerId: number, id: number, checkIn: string, checkOut: string) => boolean;
};

export async function visibility(sql: Sql, viewer: number): Promise<Visibility> {
  const shared = await sharedTrips(sql, viewer);
  const reaches = (ownerId: number, visible: (scope: TripScope) => boolean) =>
    ownerId === viewer || shared.some((trip) => trip.access.userId === ownerId && visible(trip.scope));
  return {
    owners: [...new Set([viewer, ...shared.map((trip) => trip.access.userId)])],
    tripIds: shared.map((trip) => trip.scope.tripId),
    flightVisible: (ownerId, id, date) => reaches(ownerId, (scope) => scope.flightVisible(id, date)),
    stayVisible: (ownerId, id, checkIn, checkOut) => reaches(ownerId, (scope) => scope.stayVisible(id, checkIn, checkOut)),
  };
}

export async function flightWatchers(sql: Sql, flight: { id: number; user_id: number }): Promise<number[]> {
  const members = await sql<{ id: number }[]>`
    select distinct s.member_user_id as id from trip_shares s
    join trips t on t.id = s.trip_id and t.deleted_at is null
    join flights f on f.user_id = t.user_id and f.flight_date between t.start_date and t.end_date and f.id <> all (t.excluded_flight_ids)
    where f.id = ${flight.id} and not f.replay and not f.followed and s.revoked_at is null and s.member_user_id is not null`;
  return [flight.user_id, ...members.map((member) => member.id)];
}

export function scopeFor(tripId: number, trip: { start: string; end: string; excludedFlightIds: number[]; excludedStayIds: number[] }): TripScope {
  const { start, end } = trip;
  const excludedFlights = new Set(trip.excludedFlightIds);
  const excludedStays = new Set(trip.excludedStayIds);
  return {
    tripId,
    start,
    end,
    excludedFlightIds: [...excludedFlights].sort((a, b) => a - b),
    excludedStayIds: [...excludedStays].sort((a, b) => a - b),
    flightVisible: (id, date) => !excludedFlights.has(id) && start <= date && date <= end,
    stayVisible: (id, checkIn, checkOut) => !excludedStays.has(id) && checkIn <= end && checkOut >= start,
  };
}

type Body = Record<string, unknown> | undefined;
type Params = { id?: number } | undefined;

const sameIds = (given: unknown, current: number[]) =>
  JSON.stringify(Array.isArray(given) ? [...(given as number[])].sort((a, b) => a - b) : []) === JSON.stringify(current);

async function memberMayCall(sql: Sql, route: string, request: FastifyRequest, { access: { userId: owner }, scope }: SharedTrip): Promise<boolean> {
  const id = (request.params as Params)?.id;
  const body = request.body as Body;
  const activityInTrip = async () =>
    (await sql`select 1 from activities where id = ${id ?? 0} and trip_id = ${scope.tripId}`).length > 0;
  const stayInTrip = async () => {
    const [stay] = await sql<{ check_in: Date; check_out: Date }[]>`select check_in, check_out from stays where id = ${id ?? 0} and user_id = ${owner}`;
    return !!stay && scope.stayVisible(id!, day(stay.check_in), day(stay.check_out));
  };
  const flightInTrip = async () => {
    const [flight] = await sql<{ flight_date: Date }[]>`select flight_date from flights where id = ${id ?? 0} and user_id = ${owner} and not followed`;
    return !!flight && scope.flightVisible(id!, day(flight.flight_date));
  };
  const staysInRange = () => typeof body?.checkIn === "string" && typeof body.checkOut === "string" && body.checkIn <= scope.end && body.checkOut >= scope.start;
  switch (route) {
    case "PATCH /trips/:id":
      return id === scope.tripId && body?.startDate === scope.start && body?.endDate === scope.end &&
        sameIds(body?.excludedFlightIds, scope.excludedFlightIds) && sameIds(body?.excludedStayIds, scope.excludedStayIds);
    case "GET /trips/:id/image":
      return id === scope.tripId;
    case "POST /activities":
      return body?.tripId === scope.tripId;
    case "PATCH /activities/:id":
      return body?.tripId === scope.tripId && (await activityInTrip());
    case "DELETE /activities/:id":
    case "GET /activities/:id/image":
      return activityInTrip();
    case "POST /stays":
      return body?.tripId === scope.tripId && staysInRange();
    case "PATCH /stays/:id":
      return staysInRange() && (await stayInTrip());
    case "DELETE /stays/:id":
    case "GET /stays/:id/image":
      return stayInTrip();
    case "POST /flights":
      return body?.tripId === scope.tripId && typeof body?.date === "string" && scope.start <= body.date && body.date <= scope.end;
    case "GET /flights/:id":
    case "PATCH /flights/:id":
    case "PUT /flights/:id/gate":
    case "PUT /flights/:id/boarding":
    case "DELETE /flights/:id":
    case "POST /flights/:id/live-activity":
    case "POST /flights/:id/live-activity/end":
      return flightInTrip();
    default:
      return false;
  }
}

const CHANGES = /^\/(trips|activities|stays|flights)(\/|$)/;
const NOT_CHANGES = /\/(preview|lookup|live-activity|shares)(\/|$)/;

async function notifyOthers(sql: Sql, apns: Apns, access: Access): Promise<void> {
  const targets = await sql<{ user_id: number; device_token: string }[]>`
    select d.user_id, d.device_token from devices d
    where d.device_token is not null and d.user_id <> ${access.viewerId} and (d.user_id = ${access.userId} or d.user_id in (
      select s.member_user_id from trip_shares s join trips t on t.id = s.trip_id where t.user_id = ${access.userId} and s.revoked_at is null))`;
  await Promise.all(
    targets.map(async (target) => {
      const result = await apns.send({ token: target.device_token, pushType: "background", priority: 5, payload: { aps: { "content-available": 1 } } }).catch(() => null);
      if (result && isDeadToken(result)) await sql`update devices set device_token = null where user_id = ${target.user_id}`;
    }),
  );
}

const JOIN_TEXT = {
  en: { title: "Join trip", body: "Open this link on an iPhone with GateSparrow installed.", button: "Open in GateSparrow" },
  de: { title: "Reise beitreten", body: "Öffne diesen Link auf einem iPhone mit GateSparrow.", button: "In GateSparrow öffnen" },
};

const ACCOUNT_TEXT = {
  en: { ...JOIN_TEXT.en, title: "Set up GateSparrow" },
  de: { ...JOIN_TEXT.de, title: "GateSparrow einrichten" },
};

const origin = (request: FastifyRequest) => `${request.headers["x-forwarded-proto"] ?? request.protocol}://${request.headers["x-forwarded-host"] ?? request.headers.host}`;

export function registerSharing(app: FastifyInstance, sql: Sql, apns: Apns | null): void {
  app.decorateRequest("access", null);

  app.addHook("preHandler", async (request) => {
    if (!request.access || ((request.params as Params)?.id === undefined && (request.body as Body)?.tripId === undefined)) return;
    const route = `${request.method} ${request.routeOptions.url}`;
    for (const trip of await sharedTrips(sql, request.access.viewerId)) {
      if (!(await memberMayCall(sql, route, request, trip))) continue;
      request.access = trip.access;
      return;
    }
  });

  app.addHook("onResponse", async (request, reply) => {
    const access = request.access;
    if (!apns || !access || request.method === "GET" || reply.statusCode >= 400) return;
    const path = request.routeOptions.url ?? "";
    if (!CHANGES.test(path) || NOT_CHANGES.test(path)) return;
    waitUntil(notifyOthers(sql, apns, access).catch((error: unknown) => request.log.warn({ err: error }, "change push failed")));
  });

  app.get("/me", async () => ({ role: "owner", tripId: null }));

  const idParam = { type: "object", required: ["id"], properties: { id: { type: "integer" } } } as const;

  app.get<{ Params: { id: number } }>("/trips/:id/shares", { schema: { params: idParam } }, async (request) => {
    const rows = await sql<{ id: number; label: string | null; created_at: Date; last_seen_at: Date | null }[]>`
      select s.id, s.label, s.created_at, s.last_seen_at from trip_shares s join trips t on t.id = s.trip_id
      where s.trip_id = ${request.params.id} and t.user_id = ${userId(request)} and s.revoked_at is null order by s.created_at`;
    return rows.map((row) => ({ id: row.id, label: row.label, createdAt: row.created_at, lastSeenAt: row.last_seen_at }));
  });

  app.post<{ Params: { id: number }; Body: { label?: string | null } }>(
    "/trips/:id/shares",
    { schema: { params: idParam, body: { type: "object", properties: { label: { type: ["string", "null"], maxLength: 100 } } } } },
    async (request, reply) => {
      const [trip] = await sql`select id from trips where id = ${request.params.id} and user_id = ${userId(request)} and deleted_at is null`;
      if (!trip) return reply.code(404).send({ error: "not_found" });
      const token = randomBytes(24).toString("base64url");
      const [row] = await sql<{ id: number; created_at: Date }[]>`
        insert into trip_shares (trip_id, label, token_hash) values (${request.params.id}, ${request.body.label?.trim() || null}, ${hash(token)})
        returning id, created_at`;
      return reply.code(201).send({ id: row!.id, label: request.body.label?.trim() || null, createdAt: row!.created_at, lastSeenAt: null, url: `${origin(request)}/join/${token}` });
    },
  );

  app.post<{ Body: { token: string } }>(
    "/shares/accept",
    { schema: { body: { type: "object", required: ["token"], properties: { token: { type: "string", minLength: 20, maxLength: 200 } } } } },
    async (request, reply) => {
      const member = userId(request);
      const [share] = await sql<{ id: number; trip_id: number; user_id: number }[]>`
        select s.id, s.trip_id, t.user_id from trip_shares s join trips t on t.id = s.trip_id
        where s.token_hash = ${hash(request.body.token)} and s.revoked_at is null and t.deleted_at is null`;
      if (!share) {
        const isAccount = (await sql`select 1 from users where token_hash = ${hash(request.body.token)}`).length > 0;
        return isAccount ? reply.code(422).send({ error: "account_link" }) : reply.code(404).send({ error: "invite_invalid" });
      }
      const joined = { tripId: share.trip_id };
      if (share.user_id === member) return joined;
      const existing = await sql`select 1 from trip_shares where trip_id = ${share.trip_id} and member_user_id = ${member} and revoked_at is null`;
      if (existing.length > 0) return joined;
      const accepted = await sql`
        update trip_shares set member_user_id = ${member}, last_seen_at = now()
        where id = ${share.id} and member_user_id is null returning id`;
      return accepted.length > 0 ? joined : reply.code(409).send({ error: "invite_used" });
    },
  );

  app.delete<{ Params: { id: number } }>("/shares/:id", { schema: { params: idParam } }, async (request, reply) => {
    await sql`update trip_shares set revoked_at = now() where id = ${request.params.id} and trip_id in (select id from trips where user_id = ${userId(request)})`;
    return reply.code(204).send();
  });

  app.get<{ Params: { token: string } }>("/join/:token", async (request, reply) => {
    const token = request.params.token.replace(/[^A-Za-z0-9_-]/g, "");
    const isAccount = (await sql`select 1 from users where token_hash = ${hash(token)}`).length > 0;
    const texts = isAccount ? ACCOUNT_TEXT : JOIN_TEXT;
    const text = /^de\b/i.test(request.headers["accept-language"] ?? "") ? texts.de : texts.en;
    const link = `gatesparrow://join?server=${encodeURIComponent(origin(request))}&token=${token}`;
    const html = `<!doctype html><html><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>${text.title}</title>
<style>body{font:17px -apple-system,system-ui,sans-serif;margin:0;padding:48px 24px;text-align:center;color:#111318;background:#fff}@media(prefers-color-scheme:dark){body{color:#fff;background:#000}a{background:#fff!important;color:#000!important}}a{display:inline-block;margin-top:24px;padding:14px 22px;border-radius:999px;background:#111318;color:#fff;text-decoration:none;font-weight:600}</style>
</head><body><h1>${text.title}</h1><p>${text.body}</p><a href="${link}">${text.button}</a></body></html>`;
    return reply.header("content-type", "text/html; charset=utf-8").header("cache-control", "no-store").send(html);
  });
}
