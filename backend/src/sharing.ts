import { createHash, randomBytes } from "node:crypto";
import { waitUntil } from "@vercel/functions";
import type { FastifyInstance, FastifyRequest } from "fastify";
import type { Sql } from "./db.ts";
import { isDeadToken, type Apns } from "./push/apns.ts";

export type Access = { kind: "owner"; userId: number } | { kind: "guest"; userId: number; shareId: number; tripId: number };

declare module "fastify" {
  interface FastifyRequest {
    access: Access | null;
  }
}

export type GuestScope = {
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

export async function createUser(sql: Sql, name: string): Promise<string> {
  const token = randomBytes(24).toString("base64url");
  await sql`insert into users (name, token_hash) values (${name}, ${hash(token)})`;
  return token;
}

export async function tokenAccess(sql: Sql, header: string | undefined): Promise<Access | null> {
  const token = header?.match(/^Bearer (\S{20,200})$/)?.[1];
  if (!token) return null;
  const [user] = await sql<{ id: number }[]>`select id from users where token_hash = ${hash(token)}`;
  if (user) return { kind: "owner", userId: user.id };
  const [share] = await sql<{ id: number; trip_id: number; user_id: number }[]>`
    update trip_shares s set last_seen_at = now()
    from trips t
    where s.token_hash = ${hash(token)} and s.revoked_at is null and t.id = s.trip_id and t.deleted_at is null
    returning s.id, s.trip_id, t.user_id`;
  return share ? { kind: "guest", userId: share.user_id, shareId: share.id, tripId: share.trip_id } : null;
}

export async function guestScope(sql: Sql, request: FastifyRequest): Promise<GuestScope | null> {
  const access = request.access;
  if (access?.kind !== "guest") return null;
  const [trip] = await sql<{ start_date: Date; end_date: Date; excluded_flight_ids: number[]; excluded_stay_ids: number[] }[]>`
    select start_date, end_date, excluded_flight_ids, excluded_stay_ids from trips where id = ${access.tripId}`;
  return scopeFor(access.tripId, trip ? { start: day(trip.start_date), end: day(trip.end_date), excludedFlightIds: trip.excluded_flight_ids, excludedStayIds: trip.excluded_stay_ids } : null);
}

export function scopeFor(tripId: number, trip: { start: string; end: string; excludedFlightIds: number[]; excludedStayIds: number[] } | null): GuestScope {
  const start = trip?.start ?? "9999-12-31";
  const end = trip?.end ?? "0000-01-01";
  const excludedFlights = new Set(trip?.excludedFlightIds ?? []);
  const excludedStays = new Set(trip?.excludedStayIds ?? []);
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

const OPEN_TO_GUESTS = new Set([
  "GET /me",
  "GET /trips",
  "GET /activities",
  "GET /stays",
  "GET /flights",
  "GET /flights/past",
  "GET /flights/lookup",
  "GET /routes/lookup",
  "POST /activities/preview",
  "POST /stays/preview",
  "POST /devices/device-token",
]);

async function guestMayCall(sql: Sql, route: string, request: FastifyRequest, scope: GuestScope): Promise<boolean> {
  if (OPEN_TO_GUESTS.has(route)) return true;
  const owner = userId(request);
  const id = (request.params as Params)?.id;
  const body = request.body as Body;
  const activityInTrip = async () =>
    (await sql`select 1 from activities where id = ${id ?? 0} and trip_id = ${scope.tripId}`).length > 0;
  const stayInTrip = async () => {
    const [stay] = await sql<{ check_in: Date; check_out: Date }[]>`select check_in, check_out from stays where id = ${id ?? 0} and user_id = ${owner}`;
    return !!stay && scope.stayVisible(id!, day(stay.check_in), day(stay.check_out));
  };
  const flightInTrip = async () => {
    const [flight] = await sql<{ flight_date: Date }[]>`select flight_date from flights where id = ${id ?? 0} and user_id = ${owner}`;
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
      return staysInRange();
    case "PATCH /stays/:id":
      return staysInRange() && (await stayInTrip());
    case "DELETE /stays/:id":
    case "GET /stays/:id/image":
      return stayInTrip();
    case "POST /flights":
      return typeof body?.date === "string" && scope.start <= body.date && body.date <= scope.end;
    case "GET /flights/:id":
    case "PATCH /flights/:id":
    case "DELETE /flights/:id":
      return flightInTrip();
    default:
      return false;
  }
}

const CHANGES = /^\/(trips|activities|stays|flights)(\/|$)/;
const NOT_CHANGES = /\/(preview|lookup|live-activity|shares)(\/|$)/;

async function notifyOthers(sql: Sql, apns: Apns, access: Access): Promise<void> {
  const guests = await sql<{ id: number; device_token: string }[]>`
    select s.id, s.device_token from trip_shares s join trips t on t.id = s.trip_id
    where t.user_id = ${access.userId} and s.revoked_at is null and s.device_token is not null`;
  const targets = guests.filter((guest) => access.kind === "owner" || guest.id !== access.shareId).map((guest) => ({ token: guest.device_token, shareId: guest.id as number | null }));
  if (access.kind === "guest") {
    const [owner] = await sql<{ device_token: string | null }[]>`select device_token from devices where user_id = ${access.userId}`;
    if (owner?.device_token) targets.push({ token: owner.device_token, shareId: null });
  }
  await Promise.all(
    targets.map(async (target) => {
      const result = await apns.send({ token: target.token, pushType: "background", priority: 5, payload: { aps: { "content-available": 1 } } }).catch(() => null);
      if (result && isDeadToken(result) && target.shareId !== null) await sql`update trip_shares set device_token = null where id = ${target.shareId}`;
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

  app.addHook("preHandler", async (request, reply) => {
    if (request.access?.kind !== "guest") return;
    const scope = await guestScope(sql, request);
    if (!scope || !(await guestMayCall(sql, `${request.method} ${request.routeOptions.url}`, request, scope))) {
      return reply.code(403).send({ error: "forbidden" });
    }
  });

  app.addHook("onResponse", async (request, reply) => {
    const access = request.access;
    if (!apns || !access || request.method === "GET" || reply.statusCode >= 400) return;
    const path = request.routeOptions.url ?? "";
    if (!CHANGES.test(path) || NOT_CHANGES.test(path)) return;
    waitUntil(notifyOthers(sql, apns, access).catch((error: unknown) => request.log.warn({ err: error }, "change push failed")));
  });

  app.get("/me", async (request) => (request.access?.kind === "guest" ? { role: "guest", tripId: request.access.tripId } : { role: "owner", tripId: null }));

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

  app.delete<{ Params: { id: number } }>("/shares/:id", { schema: { params: idParam } }, async (request, reply) => {
    await sql`update trip_shares set revoked_at = now(), device_token = null where id = ${request.params.id} and trip_id in (select id from trips where user_id = ${userId(request)})`;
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
