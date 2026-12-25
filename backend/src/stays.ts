import type { FastifyInstance } from "fastify";
import type { Sql } from "./db.ts";
import { USER_AGENT } from "./airports/shared.ts";
import { userId, viewerId, visibility } from "./sharing.ts";

export type StayPreview = {
  provider: "airbnb" | "booking" | "other";
  url: string;
  name: string | null;
  city: string | null;
  address: string | null;
  latitude: number | null;
  longitude: number | null;
  checkIn: string | null;
  checkOut: string | null;
  imageUrl: string | null;
};

type StayRow = {
  id: number;
  user_id: number;
  name: string;
  url: string | null;
  provider: string | null;
  address: string | null;
  city: string | null;
  country_code: string | null;
  latitude: number | null;
  longitude: number | null;
  check_in: Date;
  check_out: Date;
  check_in_time: string | null;
  check_out_time: string | null;
  directions: string | null;
  check_in_notes: string | null;
  has_image: boolean;
};

const TIMEOUT_MS = 8_000;
const MAX_REDIRECTS = 5;
const MAX_IMAGE_BYTES = 3_000_000;
const DATE = /^\d{4}-\d{2}-\d{2}$/;

export function providerOf(url: URL): StayPreview["provider"] {
  const host = url.hostname.toLowerCase();
  if (host === "abnb.me" || /(^|\.)airbnb\.[a-z.]+$/.test(host)) return "airbnb";
  if (/(^|\.)booking\.com$/.test(host)) return "booking";
  return "other";
}

export function datesFrom(url: URL): { checkIn: string | null; checkOut: string | null } {
  const pick = (...names: string[]) => names.map((name) => url.searchParams.get(name)).find((value) => value && DATE.test(value)) ?? null;
  return { checkIn: pick("checkin", "check_in"), checkOut: pick("checkout", "check_out") };
}

export const decodeEntities = (text: string): string =>
  text
    .replace(/&#(\d+);/g, (_, code: string) => String.fromCodePoint(Number(code)))
    .replace(/&#x([0-9a-f]+);/gi, (_, code: string) => String.fromCodePoint(parseInt(code, 16)))
    .replace(/&(auml|ouml|uuml|Auml|Ouml|Uuml|szlig|amp|quot|apos|lt|gt|nbsp);/g, (_, name: string) =>
      ({ auml: "ä", ouml: "ö", uuml: "ü", Auml: "Ä", Ouml: "Ö", Uuml: "Ü", szlig: "ß", amp: "&", quot: '"', apos: "'", lt: "<", gt: ">", nbsp: " " })[name] ?? "",
    );

export const meta = (html: string, property: string): string | null => {
  for (const tag of html.match(/<meta\b[^>]*>/gi) ?? []) {
    if (tag.match(/\b(?:property|name)\s*=\s*["']([^"']+)["']/i)?.[1]?.toLowerCase() !== property) continue;
    const content = tag.match(/\bcontent\s*=\s*(?:"([^"]*)"|'([^']*)')/i);
    const value = content?.[1] ?? content?.[2];
    if (value) return decodeEntities(value).trim() || null;
  }
  return null;
};

export type JsonLd = Record<string, unknown>;

const objects = (value: unknown): JsonLd[] => {
  if (Array.isArray(value)) return value.flatMap(objects);
  if (typeof value !== "object" || value === null) return [];
  const graph = (value as JsonLd)["@graph"];
  return graph ? [value as JsonLd, ...objects(graph)] : [value as JsonLd];
};

export const jsonLdObjects = (html: string): JsonLd[] =>
  [...html.matchAll(/<script[^>]*type="application\/ld\+json"[^>]*>([\s\S]*?)<\/script>/g)].flatMap((match) => {
    try {
      return objects(JSON.parse(match[1]!));
    } catch {
      return [];
    }
  });

export const text = (value: unknown): string | null => (typeof value === "string" && value.trim() ? value.trim() : null);
export const number = (value: unknown): number | null => {
  if (typeof value === "number") return Number.isFinite(value) ? value : null;
  const match = typeof value === "string" ? value.trim().match(/^-?\d+(?:\.\d+)?/) : null;
  return match ? Number(match[0]) : null;
};

export function parseListing(html: string): Pick<StayPreview, "name" | "city" | "address" | "latitude" | "longitude" | "imageUrl"> {
  const lodging = jsonLdObjects(html).find((item) => ["Hotel", "LodgingBusiness", "VacationRental", "Apartment", "House", "Resort"].includes(String(item["@type"])));
  const address = (lodging?.address ?? {}) as JsonLd;
  const geo = (lodging?.geo ?? {}) as JsonLd;
  const images = lodging?.image;
  const street = text(address.streetAddress);
  const locality = text(address.addressLocality);
  const postal = text(address.postalCode);
  const country = text(address.addressCountry);
  const fullAddress = street ? [street, [postal, locality].filter(Boolean).join(" "), country].filter(Boolean).join(", ") : null;
  const coordinate = (key: "latitude" | "longitude") => number(geo[key]) ?? number(lodging?.[key]) ?? number(html.match(new RegExp(`"${key}":(-?\\d+\\.\\d+)`))?.[1]);
  return {
    name: text(lodging?.name) ?? meta(html, "og:title")?.replace(/\s*\([^)]*\)\s*$/, "") ?? null,
    city: locality && locality !== street ? locality : null,
    address: fullAddress,
    latitude: coordinate("latitude"),
    longitude: coordinate("longitude"),
    imageUrl: meta(html, "og:image") ?? text(Array.isArray(images) ? images[0] : images),
  };
}

export async function fetchFollowing(start: URL): Promise<{ hops: URL[]; html: string | null }> {
  const hops = [start];
  let current = start;
  for (let i = 0; i <= MAX_REDIRECTS; i++) {
    const response = await fetch(current, { redirect: "manual", headers: { "user-agent": USER_AGENT, "accept-language": "de-DE,de;q=0.9,en;q=0.8" }, signal: AbortSignal.timeout(TIMEOUT_MS) });
    const location = response.headers.get("location");
    if (response.status >= 300 && response.status < 400 && location) {
      current = new URL(location, current);
      hops.push(current);
      continue;
    }
    return { hops, html: response.status === 200 ? await response.text() : null };
  }
  return { hops, html: null };
}

export async function previewStay(link: string): Promise<StayPreview> {
  const start = new URL(link);
  const provider = providerOf(start);
  const empty = { name: null, city: null, address: null, latitude: null, longitude: null, imageUrl: null };
  if (provider === "other") return { provider, url: start.toString(), checkIn: null, checkOut: null, ...empty };
  const { hops, html } = await fetchFollowing(start).catch(() => ({ hops: [start], html: null }));
  const dates = hops.map(datesFrom).find((d) => d.checkIn && d.checkOut) ?? { checkIn: null, checkOut: null };
  const last = new URL(hops.at(-1)!);
  last.search = "";
  last.pathname = last.pathname.replace(/^\/app_link\//, "/");
  const listing = html ? parseListing(html) : empty;
  if (!listing.name && provider === "booking") listing.name = nameFromSlug(last);
  return { provider, url: html ? (meta(html, "og:url") ?? last.toString()) : last.toString(), ...dates, ...listing };
}

const nameFromSlug = (url: URL): string | null => {
  const slug = url.pathname.match(/\/hotel\/[a-z]{2}\/([^./]+)/)?.[1];
  return slug ? slug.split("-").map((word) => word.charAt(0).toUpperCase() + word.slice(1)).join(" ") : null;
};

export async function downloadImage(url: string): Promise<{ data: Buffer; type: string } | null> {
  try {
    const response = await fetch(url, { headers: { "user-agent": USER_AGENT }, signal: AbortSignal.timeout(TIMEOUT_MS) });
    const type = response.headers.get("content-type") ?? "";
    if (!response.ok || !type.startsWith("image/")) return null;
    const data = Buffer.from(await response.arrayBuffer());
    return data.length <= MAX_IMAGE_BYTES ? { data, type } : null;
  } catch {
    return null;
  }
}

const present = (row: StayRow, viewer: number) => ({
  id: row.id,
  ownerId: row.user_id,
  shared: row.user_id !== viewer,
  name: row.name,
  url: row.url,
  provider: row.provider,
  address: row.address,
  city: row.city,
  countryCode: row.country_code,
  latitude: row.latitude,
  longitude: row.longitude,
  checkIn: row.check_in.toISOString().slice(0, 10),
  checkOut: row.check_out.toISOString().slice(0, 10),
  checkInTime: row.check_in_time,
  checkOutTime: row.check_out_time,
  directions: row.directions,
  checkInNotes: row.check_in_notes,
  hasImage: row.has_image,
});

const columns = (sql: Sql) => sql`id, user_id, name, url, provider, address, city, country_code, latitude, longitude, check_in, check_out, check_in_time, check_out_time, directions, check_in_notes, image is not null as has_image`;

type StayBody = {
  name: string;
  url?: string | null;
  provider?: string | null;
  address?: string | null;
  city?: string | null;
  countryCode?: string | null;
  latitude?: number | null;
  longitude?: number | null;
  checkIn: string;
  checkOut: string;
  checkInTime?: string | null;
  checkOutTime?: string | null;
  directions?: string | null;
  checkInNotes?: string | null;
  imageUrl?: string | null;
  imageBase64?: string | null;
};

const nullableString = { type: ["string", "null"], maxLength: 2000 } as const;
const nullableNumber = { type: ["number", "null"] } as const;
const stayBody = {
  type: "object",
  required: ["name", "checkIn", "checkOut"],
  properties: {
    name: { type: "string", minLength: 1, maxLength: 300 },
    url: nullableString,
    provider: nullableString,
    address: nullableString,
    city: nullableString,
    countryCode: { type: ["string", "null"], pattern: "^[A-Za-z]{2}$" },
    latitude: nullableNumber,
    longitude: nullableNumber,
    checkIn: { type: "string", format: "date" },
    checkOut: { type: "string", format: "date" },
    checkInTime: { type: ["string", "null"], pattern: "^\\d{2}:\\d{2}$" },
    checkOutTime: { type: ["string", "null"], pattern: "^\\d{2}:\\d{2}$" },
    directions: { type: ["string", "null"], maxLength: 5000 },
    checkInNotes: { type: ["string", "null"], maxLength: 5000 },
    tripId: { type: "integer" },
    imageUrl: nullableString,
    imageBase64: { type: ["string", "null"], maxLength: 4_000_000 },
  },
} as const;
const idParam = { type: "object", required: ["id"], properties: { id: { type: "integer" } } } as const;

export function registerStayRoutes(app: FastifyInstance, sql: Sql): void {
  const image = async (body: StayBody) => {
    if (body.imageBase64) return { data: Buffer.from(body.imageBase64, "base64"), type: "image/jpeg" };
    return body.imageUrl?.startsWith("https://") ? downloadImage(body.imageUrl) : null;
  };

  app.post<{ Body: { url: string } }>(
    "/stays/preview",
    { schema: { body: { type: "object", required: ["url"], properties: { url: { type: "string", pattern: "^https?://", maxLength: 2000 } } } } },
    async (request) => previewStay(request.body.url),
  );

  app.get("/stays", async (request) => {
    const { owners, stayVisible } = await visibility(sql, viewerId(request));
    const rows = await sql<StayRow[]>`select ${columns(sql)} from stays where user_id = any(${owners}) order by check_in, id`;
    return rows.map((row) => present(row, viewerId(request))).filter((stay) => stayVisible(stay.ownerId, stay.id, stay.checkIn, stay.checkOut));
  });

  app.post<{ Body: StayBody }>("/stays", { bodyLimit: 6_000_000, schema: { body: stayBody } }, async (request, reply) => {
    const b = request.body;
    if (b.checkOut < b.checkIn) return reply.code(422).send({ error: "check_out_before_check_in" });
    const picture = await image(b);
    const [row] = await sql<StayRow[]>`
      insert into stays (user_id, name, url, provider, address, city, country_code, latitude, longitude, check_in, check_out, check_in_time, check_out_time, directions, check_in_notes, image, image_type)
      values (${userId(request)}, ${b.name.trim()}, ${b.url ?? null}, ${b.provider ?? null}, ${b.address?.trim() || null}, ${b.city ?? null}, ${b.countryCode?.toUpperCase() ?? null},
              ${b.latitude ?? null}, ${b.longitude ?? null}, ${b.checkIn}, ${b.checkOut}, ${b.checkInTime ?? null}, ${b.checkOutTime ?? null},
              ${b.directions?.trim() || null}, ${b.checkInNotes?.trim() || null}, ${picture?.data ?? null}, ${picture?.type ?? null})
      returning ${columns(sql)}`;
    return reply.code(201).send(present(row!, viewerId(request)));
  });

  app.patch<{ Params: { id: number }; Body: StayBody }>("/stays/:id", { bodyLimit: 6_000_000, schema: { params: idParam, body: stayBody } }, async (request, reply) => {
    const b = request.body;
    if (b.checkOut < b.checkIn) return reply.code(422).send({ error: "check_out_before_check_in" });
    const picture = await image(b);
    const [row] = await sql<StayRow[]>`
      update stays set name = ${b.name.trim()}, address = ${b.address?.trim() || null}, city = ${b.city ?? null}, country_code = ${b.countryCode?.toUpperCase() ?? null},
        latitude = ${b.latitude ?? null}, longitude = ${b.longitude ?? null}, check_in = ${b.checkIn}, check_out = ${b.checkOut},
        check_in_time = ${b.checkInTime ?? null}, check_out_time = ${b.checkOutTime ?? null},
        directions = ${b.directions?.trim() || null}, check_in_notes = ${b.checkInNotes?.trim() || null},
        image = coalesce(${picture?.data ?? null}, image), image_type = coalesce(${picture?.type ?? null}, image_type)
      where id = ${request.params.id} and user_id = ${userId(request)}
      returning ${columns(sql)}`;
    if (!row) return reply.code(404).send({ error: "not_found" });
    return present(row, viewerId(request));
  });

  app.delete<{ Params: { id: number } }>("/stays/:id", { schema: { params: idParam } }, async (request, reply) => {
    await sql`delete from stays where id = ${request.params.id} and user_id = ${userId(request)}`;
    return reply.code(204).send();
  });

  app.get<{ Params: { id: number } }>("/stays/:id/image", { schema: { params: idParam } }, async (request, reply) => {
    const [row] = await sql<{ image: Buffer | null; image_type: string | null }[]>`select image, image_type from stays where id = ${request.params.id} and user_id = ${userId(request)}`;
    if (!row?.image) return reply.code(404).send({ error: "not_found" });
    return reply.header("content-type", row.image_type ?? "image/jpeg").header("cache-control", "private, max-age=86400").send(row.image);
  });
}
