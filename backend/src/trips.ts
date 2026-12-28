import type { FastifyInstance } from "fastify";
import type { Sql } from "./db.ts";
import { readPage, type PageFacts } from "./pageReader.ts";
import { clusterTrips, planTrips, type StoredTrip, type TripItem } from "./domain/trips.ts";
import { userId, viewerId, visibility } from "./sharing.ts";
import { decodeEntities, downloadImage, fetchFollowing, jsonLdObjects, meta, number, text, type JsonLd } from "./stays.ts";

export type OpeningHours = { days: number[]; opens: string; closes: string };

export type Session = { date: string; startTime: string | null; durationMinutes: number | null; name: string | null; address: string | null; city: string | null };

export type ActivityPreview = {
  url: string;
  name: string | null;
  address: string | null;
  city: string | null;
  countryCode: string | null;
  latitude: number | null;
  longitude: number | null;
  imageUrl: string | null;
  imageUrls: string[];
  date: string | null;
  startTime: string | null;
  durationMinutes: number | null;
  openingHours: OpeningHours[];
  sessions: Session[];
};

const DAYS: Record<string, number> = { mo: 1, tu: 2, we: 3, th: 4, fr: 5, sa: 6, su: 7 };
const dayNumber = (value: string): number | null => DAYS[value.replace(/^https?:\/\/schema\.org\//i, "").slice(0, 2).toLowerCase()] ?? null;

const clock = (value: unknown): string | null => {
  const match = typeof value === "string" ? value.trim().match(/^(\d{1,2}):(\d{2})/) : null;
  return match && Number(match[1]) <= 24 ? `${match[1]!.padStart(2, "0")}:${match[2]}` : null;
};

const dayRange = (from: number, to: number): number[] => {
  const days = [from];
  for (let day = from; day !== to; ) {
    day = (day % 7) + 1;
    days.push(day);
  }
  return days;
};

const parseDays = (expression: string): number[] =>
  expression.split(",").flatMap((part) => {
    const [from, to] = part.split("-").map((day) => dayNumber(day.trim()));
    if (from == null) return [];
    return to == null ? [from] : dayRange(from, to);
  });

const mergeHours = (hours: OpeningHours[]): OpeningHours[] => {
  const merged = new Map<string, OpeningHours>();
  for (const entry of hours) {
    const key = `${entry.opens}-${entry.closes}`;
    const existing = merged.get(key);
    merged.set(key, { ...entry, days: [...new Set([...(existing?.days ?? []), ...entry.days])].sort() });
  }
  return [...merged.values()].sort((a, b) => a.days[0]! - b.days[0]! || a.opens.localeCompare(b.opens));
};

export function parseOpeningHours(place: JsonLd): OpeningHours[] {
  const specs = [place.openingHoursSpecification].flat().filter((spec): spec is JsonLd => typeof spec === "object" && spec !== null);
  const fromSpecs = specs.flatMap((spec) => {
    const days = [spec.dayOfWeek].flat().flatMap((day) => (typeof day === "string" ? [dayNumber(day)] : [])).filter((day): day is number => day != null);
    const opens = clock(spec.opens);
    const closes = clock(spec.closes);
    return days.length && opens && closes ? [{ days, opens, closes }] : [];
  });
  if (fromSpecs.length) return mergeHours(fromSpecs);
  const lines = [place.openingHours].flat().flatMap((line) => (typeof line === "string" ? line.split(/[;\n]/) : []));
  return mergeHours(
    lines.flatMap((line) => {
      const match = line.trim().match(/^([A-Za-z]{2}(?:\s*[-,]\s*[A-Za-z]{2})*)\s+(\d{1,2}:\d{2})\s*-\s*(\d{1,2}:\d{2})$/);
      if (!match) return [];
      const days = parseDays(match[1]!);
      return days.length ? [{ days, opens: clock(match[2])!, closes: clock(match[3])! }] : [];
    }),
  );
}

const hasTime = (value: string | null): value is string => !!value && /T\d{2}:\d{2}/.test(value);

const eventMinutes = (item: JsonLd | undefined): number | null => {
  const start = text(item?.startDate);
  const end = text(item?.endDate);
  if (!hasTime(start) || !hasTime(end)) return null;
  const minutes = Math.round((Date.parse(end) - Date.parse(start)) / 60_000);
  return minutes > 0 && minutes <= 1440 ? minutes : null;
};

const isoMinutes = (value: unknown): number | null => {
  const match = typeof value === "string" ? value.match(/^P(?:(\d+)D)?(?:T(?:(\d+)H)?(?:(\d+)M)?)?$/) : null;
  if (!match) return null;
  const minutes = Number(match[1] ?? 0) * 1440 + Number(match[2] ?? 0) * 60 + Number(match[3] ?? 0);
  return minutes > 0 ? minutes : null;
};

const GENERIC_TITLE = /^(home|homepage|start|startseite|in[ií]cio|inicio|accueil|welcome|willkommen)$/i;

const types = (item: JsonLd): string[] => [item["@type"]].flat().filter((type): type is string => typeof type === "string");
const IGNORED = new Set(["WebSite", "WebPage", "BreadcrumbList", "ImageObject", "Person", "SearchAction", "ListItem", "Offer", "AggregateRating", "Review", "Organization", "Corporation", "Brand"]);
const isIgnored = (item: JsonLd): boolean => {
  const itemTypes = types(item);
  return itemTypes.length > 0 && itemTypes.every((type) => IGNORED.has(type));
};
const OUTING = /Trip|Tour|Event|Attraction|Product|Place|Landmark|Museum|Park/;

const ARTICLES = new Set(["Article", "BlogPosting", "NewsArticle"]);

const idOf = (value: unknown): string | null => (typeof value === "object" && value !== null ? text((value as JsonLd)["@id"]) : null);

const publisherIds = (items: JsonLd[]): Set<string> =>
  new Set(items.filter((item) => types(item).some((type) => ARTICLES.has(type))).flatMap((item) => [item.publisher].flat().map(idOf).filter((id): id is string => !!id)));

const TITLE_SEPARATOR = /\s+(?:\||::|·|-|–|—)\s+/;

const pageTitle = (title: string): string | null => title.split(TITLE_SEPARATOR).map((part) => part.trim()).find((part) => part && !GENERIC_TITLE.test(part)) ?? null;

const imageOf = (value: unknown): string | null => {
  const first = Array.isArray(value) ? value[0] : value;
  return text(first) ?? (typeof first === "object" && first !== null ? text((first as JsonLd).url) : null);
};

const addressOf = (value: unknown): { address: string | null; city: string | null } => {
  if (typeof value === "string") return { address: text(value), city: null };
  const address = (value ?? {}) as JsonLd;
  const street = text(address.streetAddress);
  const locality = text(address.addressLocality);
  const country = text(address.addressCountry) ?? text((address.addressCountry as JsonLd | undefined)?.name);
  const line = [street, [text(address.postalCode), locality].filter(Boolean).join(" "), country].filter(Boolean).join(", ");
  return { address: street ? line : null, city: locality };
};

const mergeById = (items: JsonLd[]): JsonLd[] => {
  const byId = new Map<string, JsonLd>();
  return items.flatMap((item) => {
    const id = text(item["@id"]);
    const existing = id ? byId.get(id) : undefined;
    if (existing) {
      for (const [key, value] of Object.entries(item)) if (!(key in existing)) existing[key] = value;
      return [];
    }
    const copy = { ...item };
    if (id) byId.set(id, copy);
    return [copy];
  });
};

type Coordinates = { latitude: number; longitude: number };

const coordinates = (latitude: unknown, longitude: unknown): Coordinates | null => {
  const lat = number(latitude);
  const lon = number(longitude);
  return lat != null && lon != null && Math.abs(lat) <= 90 && Math.abs(lon) <= 180 && (lat !== 0 || lon !== 0) ? { latitude: lat, longitude: lon } : null;
};

const geoOf = (value: unknown): Coordinates | null => {
  const geo = (typeof value === "object" && value !== null ? value : {}) as JsonLd;
  return coordinates(geo.latitude, geo.longitude);
};

const venueOf = (item: JsonLd) => {
  const location = [item.location].flat()[0];
  const place = (typeof location === "object" && location !== null ? location : {}) as JsonLd;
  return { ...addressOf(item.address ?? place.address), venue: text(place.name), geo: geoOf(item.geo) ?? geoOf(place.geo) };
};

const sessionsOf = (events: JsonLd[]): Session[] => {
  const sessions = new Map<string, Session>();
  for (const event of events) {
    const start = text(event.startDate);
    if (!start || !/^\d{4}-\d{2}-\d{2}/.test(start)) continue;
    const { address, city } = venueOf(event);
    const session = { date: start.slice(0, 10), startTime: hasTime(start) ? clock(start.slice(11)) : null, durationMinutes: eventMinutes(event), name: text(event.name), address, city };
    sessions.set(`${start} ${address ?? city}`, session);
  }
  return [...sessions.values()].sort((a, b) => `${a.date} ${a.startTime}`.localeCompare(`${b.date} ${b.startTime}`));
};

const MAX_SESSIONS = 60;

export function parseActivityPage(html: string): Omit<ActivityPreview, "url"> {
  const objects = mergeById(jsonLdObjects(html));
  const publishers = publisherIds(objects);
  const candidates = objects.filter((item) => text(item.name) && !isIgnored(item) && !publishers.has(idOf(item) ?? ""));
  const place =
    candidates.find((item) => item.startDate || item.openingHoursSpecification || item.openingHours) ??
    candidates.find((item) => item.address || item.geo || item.location) ??
    candidates.find((item) => types(item).some((type) => OUTING.test(type)));
  const events = candidates.filter((item) => item.startDate);
  const venue = place ? venueOf(place) : null;
  const isOneVenue = new Set(events.map(venueOf).map(({ address, city, venue }) => address ?? venue ?? city)).size <= 1;
  const sessions = sessionsOf(events);
  const only = sessions.length === 1 ? sessions[0]! : null;
  const title = html.match(/<title[^>]*>([^<]*)<\/title>/i)?.[1];
  const siteName = meta(html, "og:site_name");
  const images = [...new Set([meta(html, "og:image"), meta(html, "twitter:image"), imageOf(place?.image)].filter((url): url is string => !!url))];
  const titles = [meta(html, "og:title"), meta(html, "twitter:title"), title ? decodeEntities(title).trim() : null].flatMap((value) => (value ? [pageTitle(value)] : []));
  return {
    name: text(place?.name) ?? [...titles, siteName].find((name) => name && !GENERIC_TITLE.test(name)) ?? null,
    address: isOneVenue ? (venue?.address ?? null) : null,
    city: isOneVenue ? (venue?.city ?? null) : null,
    countryCode: null,
    latitude: isOneVenue ? (venue?.geo?.latitude ?? null) : null,
    longitude: isOneVenue ? (venue?.geo?.longitude ?? null) : null,
    imageUrl: images[0] ?? null,
    imageUrls: images,
    date: only?.date ?? null,
    startTime: only?.startTime ?? null,
    durationMinutes: isoMinutes(place?.duration) ?? isoMinutes(place?.timeRequired) ?? eventMinutes(place),
    openingHours: place ? parseOpeningHours(place) : [],
    sessions: sessions.length > 1 ? sessions.slice(0, MAX_SESSIONS) : [],
  };
}

const EMPTY_PAGE: Omit<ActivityPreview, "url"> = { name: null, address: null, city: null, countryCode: null, latitude: null, longitude: null, imageUrl: null, imageUrls: [], date: null, startTime: null, durationMinutes: null, openingHours: [], sessions: [] };

const coordinatesIn = (value: string | null): Coordinates | null => {
  const match = value?.match(/^\s*(-?\d+(?:\.\d+)?)\s*,\s*(-?\d+(?:\.\d+)?)\s*$/);
  return match ? coordinates(match[1], match[2]) : null;
};

const safeDecode = (value: string): string => {
  try {
    return decodeURIComponent(value);
  } catch {
    return value;
  }
};

const placeFromQuery = (query: string | null): { name: string | null; address: string | null } => {
  if (!query || coordinatesIn(query)) return { name: null, address: null };
  const [name, ...rest] = query.split(",").map((part) => part.trim());
  return { name: name || null, address: rest.length ? rest.join(", ") : null };
};

export function parseMapLink(url: URL): Omit<ActivityPreview, "url"> | null {
  const host = url.hostname.toLowerCase();
  const params = url.searchParams;
  if (host === "consent.google.com") {
    const target = params.get("continue");
    return target && URL.canParse(target) ? parseMapLink(new URL(target)) : null;
  }
  const isGoogle = /(^|\.)google\.[a-z.]+$/.test(host) && (host.startsWith("maps.") || url.pathname.startsWith("/maps"));
  const isApple = host === "maps.apple.com";
  if (!isGoogle && !isApple) return null;
  const path = safeDecode(url.pathname);
  const placeName = path.match(/\/maps\/place\/([^/@]+)/)?.[1]?.replace(/\+/g, " ").trim() ?? null;
  const query = placeFromQuery(params.get("q") ?? params.get("query"));
  const pin = path.match(/!3d(-?\d+\.\d+)!4d(-?\d+\.\d+)/);
  const center = path.match(/@(-?\d+\.\d+),(-?\d+\.\d+)/);
  const point =
    (pin ? coordinates(pin[1], pin[2]) : null) ??
    coordinatesIn(params.get("coordinate")) ??
    coordinatesIn(params.get("ll")) ??
    coordinatesIn(params.get("q") ?? params.get("query")) ??
    (center ? coordinates(center[1], center[2]) : null);
  const name = text(params.get("name")) ?? (placeName && !coordinatesIn(placeName) ? placeName : null) ?? query.name;
  const address = text(params.get("address")) ?? query.address;
  if (!name && !point) return null;
  return { ...EMPTY_PAGE, name, address, latitude: point?.latitude ?? null, longitude: point?.longitude ?? null };
}

const mapLinkAmong = (links: string[]): ActivityPreview | null => {
  for (const link of links) {
    if (!URL.canParse(link)) continue;
    const url = new URL(link);
    const place = parseMapLink(url);
    if (place) return { url: (url.hostname === "consent.google.com" ? url.searchParams.get("continue") : null) ?? link, ...place };
  }
  return null;
};

export function mergeFacts(page: Omit<ActivityPreview, "url">, facts: PageFacts | null): Omit<ActivityPreview, "url"> {
  if (!facts) return page;
  if (!facts.describesActivity) return EMPTY_PAGE;
  const listed = page.sessions.length || page.date ? [] : facts.sessions;
  const only = listed.length === 1 ? listed[0]! : null;
  const sessions = page.sessions.length ? page.sessions : listed.length > 1 ? listed.slice(0, MAX_SESSIONS) : [];
  const variesByVenue = new Set(sessions.map((session) => session.address ?? session.city)).size > 1;
  return {
    ...page,
    name: facts.name ?? page.name,
    address: page.address ?? (variesByVenue ? null : (only?.address ?? facts.address)),
    city: page.city ?? (variesByVenue ? null : (only?.city ?? facts.city)),
    countryCode: facts.countryCode,
    date: page.date ?? only?.date ?? null,
    startTime: page.startTime ?? only?.startTime ?? null,
    durationMinutes: page.durationMinutes ?? only?.durationMinutes ?? facts.durationMinutes,
    openingHours: page.openingHours.length ? page.openingHours : mergeHours(facts.openingHours),
    sessions,
  };
}

export async function previewActivity(link: string, pageHtml?: string, pageText?: string, geminiApiKey?: string): Promise<ActivityPreview> {
  const read = async (url: string, html: string): Promise<ActivityPreview> => {
    const page = parseActivityPage(html);
    const facts = geminiApiKey ? await readPage(geminiApiKey, url, html, pageText) : null;
    return { url: meta(html, "og:url") ?? url, ...mergeFacts(page, facts) };
  };
  const linked = mapLinkAmong([link]);
  if (linked && (linked.latitude != null || pageHtml)) return linked;
  if (pageHtml) return read(link, pageHtml);
  const start = new URL(link);
  const { hops, html } = await fetchFollowing(start).catch(() => ({ hops: [start], html: null }));
  const last = hops.at(-1)!.toString();
  const map = mapLinkAmong(hops.map(String).reverse());
  if (map) return map;
  return html ? read(last, html) : { url: last, ...EMPTY_PAGE };
}

type TripRow = {
  id: number;
  user_id: number;
  name: string | null;
  start_date: Date;
  end_date: Date;
  auto: boolean;
  excluded_flight_ids: number[];
  excluded_stay_ids: number[];
  emoji: string | null;
  has_image: boolean;
};

type ActivityRow = {
  id: number;
  trip_id: number;
  name: string;
  url: string | null;
  address: string | null;
  city: string | null;
  country_code: string | null;
  latitude: number | null;
  longitude: number | null;
  time_zone: string | null;
  activity_date: Date | null;
  start_time: string | null;
  duration_minutes: number;
  opening_hours: OpeningHours[];
  notes: string | null;
  has_image: boolean;
};

const day = (date: Date) => date.toISOString().slice(0, 10);

const presentTrip = (row: TripRow, viewer: number) => ({
  id: row.id,
  ownerId: row.user_id,
  shared: row.user_id !== viewer,
  name: row.name,
  startDate: day(row.start_date),
  endDate: day(row.end_date),
  auto: row.auto,
  excludedFlightIds: row.excluded_flight_ids,
  excludedStayIds: row.excluded_stay_ids,
  emoji: row.emoji,
  hasImage: row.has_image,
});

const presentActivity = (row: ActivityRow) => ({
  id: row.id,
  tripId: row.trip_id,
  name: row.name,
  url: row.url,
  address: row.address,
  city: row.city,
  countryCode: row.country_code,
  latitude: row.latitude,
  longitude: row.longitude,
  timeZone: row.time_zone,
  date: row.activity_date ? day(row.activity_date) : null,
  startTime: row.start_time,
  durationMinutes: row.duration_minutes,
  openingHours: row.opening_hours,
  notes: row.notes,
  hasImage: row.has_image,
});

const activityColumns = (sql: Sql) =>
  sql`id, trip_id, name, url, address, city, country_code, latitude, longitude, time_zone, activity_date, start_time, duration_minutes, opening_hours, notes, image is not null as has_image`;

async function syncTrips(sql: Sql, user: number): Promise<void> {
  await sql.begin(async (tx) => {
    await tx`select pg_advisory_xact_lock(7461)`;
    const flights = await tx<{ flight_date: Date; city: string | null }[]>`
      select f.flight_date, coalesce(s.normalized->'destination'->>'city', f.schedule->'destination'->>'city') as city
      from flights f
      left join lateral (
        select normalized from flight_snapshots where flight_id = f.id and kind = 'flight' order by fetched_at desc, id desc limit 1
      ) s on true
      where f.user_id = ${user} and not f.replay and f.state <> 'cancelled'`;
    const stays = await tx<{ check_in: Date; check_out: Date; city: string | null }[]>`select check_in, check_out, city from stays where user_id = ${user}`;
    const items: TripItem[] = [
      ...flights.map((f) => ({ kind: "flight" as const, start: day(f.flight_date), end: day(f.flight_date), city: f.city })),
      ...stays.map((s) => ({ kind: "stay" as const, start: day(s.check_in), end: day(s.check_out), city: s.city })),
    ];
    const stored = await tx<(TripRow & { deleted: boolean; has_activities: boolean })[]>`
      select t.id, t.start_date, t.end_date, t.auto, t.deleted_at is not null as deleted,
             exists (select 1 from activities a where a.trip_id = t.id) as has_activities
      from trips t where t.user_id = ${user}`;
    const trips: StoredTrip[] = stored.map((t) => ({ id: t.id, start: day(t.start_date), end: day(t.end_date), auto: t.auto, deleted: t.deleted, hasActivities: t.has_activities }));
    const plan = planTrips(clusterTrips(items), trips);
    for (const trip of plan.insert) {
      await tx`insert into trips (user_id, name, start_date, end_date, auto) values (${user}, ${trip.name}, ${trip.start}, ${trip.end}, true)`;
    }
    for (const trip of plan.update) {
      await tx`update trips set start_date = ${trip.start}, end_date = ${trip.end} where id = ${trip.id} and user_id = ${user}`;
    }
    if (plan.remove.length) await tx`delete from trips where id in ${tx(plan.remove)} and user_id = ${user}`;
  });
}

type TripBody = {
  name: string;
  startDate: string;
  endDate: string;
  excludedFlightIds?: number[];
  excludedStayIds?: number[];
  emoji?: string | null;
  imageBase64?: string | null;
  removeImage?: boolean;
};

type ActivityBody = {
  tripId: number;
  name: string;
  url?: string | null;
  address?: string | null;
  city?: string | null;
  countryCode?: string | null;
  latitude?: number | null;
  longitude?: number | null;
  timeZone?: string | null;
  date?: string | null;
  startTime?: string | null;
  durationMinutes: number;
  openingHours?: OpeningHours[];
  notes?: string | null;
  imageUrl?: string | null;
  imageBase64?: string | null;
};

const nullableString = { type: ["string", "null"], maxLength: 2000 } as const;
const nullableNumber = { type: ["number", "null"] } as const;
const clockPattern = "^\\d{2}:\\d{2}$";
const idParam = { type: "object", required: ["id"], properties: { id: { type: "integer" } } } as const;
const tripBody = {
  type: "object",
  required: ["name", "startDate", "endDate"],
  properties: {
    name: { type: "string", minLength: 1, maxLength: 200 },
    startDate: { type: "string", format: "date" },
    endDate: { type: "string", format: "date" },
    excludedFlightIds: { type: "array", maxItems: 500, items: { type: "integer" } },
    excludedStayIds: { type: "array", maxItems: 500, items: { type: "integer" } },
    emoji: { type: ["string", "null"], maxLength: 32 },
    imageBase64: { type: ["string", "null"], maxLength: 4_000_000 },
    removeImage: { type: "boolean" },
  },
} as const;
const activityBody = {
  type: "object",
  required: ["tripId", "name", "durationMinutes"],
  properties: {
    tripId: { type: "integer" },
    name: { type: "string", minLength: 1, maxLength: 300 },
    url: nullableString,
    address: nullableString,
    city: nullableString,
    countryCode: { type: ["string", "null"], pattern: "^[A-Za-z]{2}$" },
    latitude: nullableNumber,
    longitude: nullableNumber,
    timeZone: { type: ["string", "null"], maxLength: 64 },
    date: { type: ["string", "null"], format: "date" },
    startTime: { type: ["string", "null"], pattern: clockPattern },
    durationMinutes: { type: "integer", minimum: 5, maximum: 1440 },
    openingHours: {
      type: "array",
      maxItems: 21,
      items: {
        type: "object",
        required: ["days", "opens", "closes"],
        properties: {
          days: { type: "array", maxItems: 7, items: { type: "integer", minimum: 1, maximum: 7 } },
          opens: { type: "string", pattern: clockPattern },
          closes: { type: "string", pattern: clockPattern },
        },
      },
    },
    notes: { type: ["string", "null"], maxLength: 5000 },
    imageUrl: nullableString,
    imageBase64: { type: ["string", "null"], maxLength: 4_000_000 },
  },
} as const;

export function registerTripRoutes(app: FastifyInstance, sql: Sql, geminiApiKey?: string): void {
  const tripColumns = sql`id, user_id, name, start_date, end_date, auto, excluded_flight_ids, excluded_stay_ids, emoji, image is not null as has_image`;

  app.get("/trips", async (request) => {
    const viewer = viewerId(request);
    const { tripIds } = await visibility(sql, viewer);
    await syncTrips(sql, viewer);
    const rows = await sql<TripRow[]>`
      select ${tripColumns} from trips where deleted_at is null and (user_id = ${viewer} or id = any(${tripIds}))
      order by start_date, id`;
    return rows.map((row) => presentTrip(row, viewer));
  });

  const cover = (b: TripBody) => (b.imageBase64 ? Buffer.from(b.imageBase64, "base64") : null);

  app.post<{ Body: TripBody }>("/trips", { bodyLimit: 6_000_000, schema: { body: tripBody } }, async (request, reply) => {
    const b = request.body;
    if (b.endDate < b.startDate) return reply.code(422).send({ error: "end_before_start" });
    const image = cover(b);
    const [row] = await sql<TripRow[]>`
      insert into trips (user_id, name, start_date, end_date, auto, excluded_flight_ids, excluded_stay_ids, emoji, image, image_type)
      values (${userId(request)}, ${b.name.trim()}, ${b.startDate}, ${b.endDate}, false, ${b.excludedFlightIds ?? []}, ${b.excludedStayIds ?? []},
              ${b.emoji?.trim() || null}, ${image}, ${image ? "image/jpeg" : null})
      returning ${tripColumns}`;
    return reply.code(201).send(presentTrip(row!, viewerId(request)));
  });

  app.patch<{ Params: { id: number }; Body: TripBody }>("/trips/:id", { bodyLimit: 6_000_000, schema: { params: idParam, body: tripBody } }, async (request, reply) => {
    const b = request.body;
    if (b.endDate < b.startDate) return reply.code(422).send({ error: "end_before_start" });
    const image = cover(b);
    const keep = !image && !b.removeImage;
    const [row] = await sql<TripRow[]>`
      update trips set name = ${b.name.trim()}, start_date = ${b.startDate}, end_date = ${b.endDate}, auto = false,
        excluded_flight_ids = ${b.excludedFlightIds ?? []}, excluded_stay_ids = ${b.excludedStayIds ?? []}, emoji = ${b.emoji?.trim() || null},
        image = case when ${keep} then image else ${image} end, image_type = case when ${keep} then image_type else ${image ? "image/jpeg" : null} end
      where id = ${request.params.id} and user_id = ${userId(request)} and deleted_at is null
      returning ${tripColumns}`;
    if (!row) return reply.code(404).send({ error: "not_found" });
    return presentTrip(row, viewerId(request));
  });

  app.delete<{ Params: { id: number } }>("/trips/:id", { schema: { params: idParam } }, async (request, reply) => {
    await sql`update trip_shares set revoked_at = now() where trip_id = ${request.params.id} and member_user_id = ${userId(request)} and revoked_at is null`;
    await sql`delete from activities where trip_id in (select id from trips where id = ${request.params.id} and user_id = ${userId(request)})`;
    await sql`update trips set deleted_at = now() where id = ${request.params.id} and user_id = ${userId(request)}`;
    return reply.code(204).send();
  });

  app.get<{ Params: { id: number } }>("/trips/:id/image", { schema: { params: idParam } }, async (request, reply) => {
    const [row] = await sql<{ image: Buffer | null; image_type: string | null }[]>`select image, image_type from trips where id = ${request.params.id} and user_id = ${userId(request)}`;
    if (!row?.image) return reply.code(404).send({ error: "not_found" });
    return reply.header("content-type", row.image_type ?? "image/jpeg").header("cache-control", "private, max-age=86400").send(row.image);
  });

  const image = async (body: ActivityBody) => {
    if (body.imageBase64) return { data: Buffer.from(body.imageBase64, "base64"), type: "image/jpeg" };
    return body.imageUrl?.startsWith("https://") ? downloadImage(body.imageUrl) : null;
  };

  app.post<{ Body: { url: string; html?: string; text?: string } }>(
    "/activities/preview",
    {
      bodyLimit: 4_000_000,
      schema: { body: { type: "object", required: ["url"], properties: { url: { type: "string", pattern: "^https?://", maxLength: 2000 }, html: { type: "string", maxLength: 3_500_000 }, text: { type: "string", maxLength: 200_000 } } } },
    },
    async (request) => previewActivity(request.body.url, request.body.html, request.body.text, geminiApiKey),
  );

  app.get("/activities", async (request) => {
    const viewer = viewerId(request);
    const { tripIds } = await visibility(sql, viewer);
    const rows = await sql<ActivityRow[]>`
      select ${activityColumns(sql)} from activities
      where trip_id in (select id from trips where deleted_at is null and (user_id = ${viewer} or id = any(${tripIds})))
      order by activity_date nulls last, start_time nulls last, id`;
    return rows.map(presentActivity);
  });

  app.post<{ Body: ActivityBody }>("/activities", { bodyLimit: 6_000_000, schema: { body: activityBody } }, async (request, reply) => {
    const b = request.body;
    const [trip] = await sql`select id from trips where id = ${b.tripId} and user_id = ${userId(request)} and deleted_at is null`;
    if (!trip) return reply.code(422).send({ error: "trip_not_found" });
    const picture = await image(b);
    const [row] = await sql<ActivityRow[]>`
      insert into activities (trip_id, name, url, address, city, country_code, latitude, longitude, time_zone, activity_date, start_time, duration_minutes, opening_hours, notes, image, image_type)
      values (${b.tripId}, ${b.name.trim()}, ${b.url ?? null}, ${b.address?.trim() || null}, ${b.city ?? null}, ${b.countryCode?.toUpperCase() ?? null},
              ${b.latitude ?? null}, ${b.longitude ?? null}, ${b.timeZone ?? null}, ${b.date ?? null}, ${b.startTime ?? null}, ${b.durationMinutes},
              ${sql.json(b.openingHours ?? [])}, ${b.notes?.trim() || null}, ${picture?.data ?? null}, ${picture?.type ?? null})
      returning ${activityColumns(sql)}`;
    return reply.code(201).send(presentActivity(row!));
  });

  app.patch<{ Params: { id: number }; Body: ActivityBody }>("/activities/:id", { bodyLimit: 6_000_000, schema: { params: idParam, body: activityBody } }, async (request, reply) => {
    const b = request.body;
    const [trip] = await sql`select id from trips where id = ${b.tripId} and user_id = ${userId(request)} and deleted_at is null`;
    if (!trip) return reply.code(422).send({ error: "trip_not_found" });
    const picture = await image(b);
    const [row] = await sql<ActivityRow[]>`
      update activities set trip_id = ${b.tripId}, name = ${b.name.trim()}, url = ${b.url ?? null}, address = ${b.address?.trim() || null}, city = ${b.city ?? null},
        country_code = ${b.countryCode?.toUpperCase() ?? null}, latitude = ${b.latitude ?? null}, longitude = ${b.longitude ?? null}, time_zone = ${b.timeZone ?? null},
        activity_date = ${b.date ?? null}, start_time = ${b.startTime ?? null}, duration_minutes = ${b.durationMinutes},
        opening_hours = ${sql.json(b.openingHours ?? [])}, notes = ${b.notes?.trim() || null},
        image = coalesce(${picture?.data ?? null}, image), image_type = coalesce(${picture?.type ?? null}, image_type)
      where id = ${request.params.id} and trip_id in (select id from trips where user_id = ${userId(request)})
      returning ${activityColumns(sql)}`;
    if (!row) return reply.code(404).send({ error: "not_found" });
    return presentActivity(row);
  });

  app.delete<{ Params: { id: number } }>("/activities/:id", { schema: { params: idParam } }, async (request, reply) => {
    await sql`delete from activities where id = ${request.params.id} and trip_id in (select id from trips where user_id = ${userId(request)})`;
    return reply.code(204).send();
  });

  app.get<{ Params: { id: number } }>("/activities/:id/image", { schema: { params: idParam } }, async (request, reply) => {
    const [row] = await sql<{ image: Buffer | null; image_type: string | null }[]>`select image, image_type from activities where id = ${request.params.id} and trip_id in (select id from trips where user_id = ${userId(request)})`;
    if (!row?.image) return reply.code(404).send({ error: "not_found" });
    return reply.header("content-type", row.image_type ?? "image/jpeg").header("cache-control", "private, max-age=86400").send(row.image);
  });
}
