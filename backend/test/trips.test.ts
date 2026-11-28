import { describe, expect, it } from "vitest";
import { clusterTrips, planTrips, type TripItem } from "../src/domain/trips.ts";
import { parseActivityPage, parseOpeningHours } from "../src/trips.ts";

const flight = (date: string, city: string | null = null): TripItem => ({ kind: "flight", start: date, end: date, city });
const stay = (start: string, end: string, city: string | null = null): TripItem => ({ kind: "stay", start, end, city });

describe("trip clustering", () => {
  it("groups flights and stays that touch within a day and names the trip after the stay city", () => {
    const clusters = clusterTrips([flight("2027-03-03", "Lisbon"), stay("2027-03-03", "2027-03-08", "Lisboa"), flight("2027-03-08", "Frankfurt")]);
    expect(clusters).toEqual([{ start: "2027-03-03", end: "2027-03-08", name: "Lisboa" }]);
  });

  it("splits trips separated by more than one free day", () => {
    const clusters = clusterTrips([flight("2027-03-03", "Lisbon"), flight("2027-03-04"), flight("2027-03-07", "Rome"), flight("2027-03-08")]);
    expect(clusters.map((c) => [c.start, c.end])).toEqual([["2027-03-03", "2027-03-04"], ["2027-03-07", "2027-03-08"]]);
  });

  it("does not turn a single flight into a trip", () => {
    expect(clusterTrips([flight("2027-03-03", "Berlin")])).toEqual([]);
  });

  it("names a trip without a stay after the first flight's destination", () => {
    expect(clusterTrips([flight("2027-03-03", "Berlin"), flight("2027-03-04", "Frankfurt")])[0]?.name).toBe("Berlin");
  });
});

describe("trip reconciliation", () => {
  const cluster = { start: "2027-03-03", end: "2027-03-08", name: "Lisboa" };

  it("creates a trip for a new cluster", () => {
    expect(planTrips([cluster], []).insert).toEqual([cluster]);
  });

  it("never recreates a trip the user deleted or overrides one the user edited", () => {
    const deleted = { id: 1, start: "2027-03-03", end: "2027-03-06", auto: true, deleted: true, hasActivities: false };
    const edited = { id: 2, start: "2027-03-02", end: "2027-03-05", auto: false, deleted: false, hasActivities: false };
    expect(planTrips([cluster], [deleted])).toEqual({ insert: [], update: [], remove: [] });
    expect(planTrips([cluster], [edited])).toEqual({ insert: [], update: [], remove: [] });
  });

  it("follows an automatic trip's range to its cluster", () => {
    const auto = { id: 3, start: "2027-03-03", end: "2027-03-06", auto: true, deleted: false, hasActivities: true };
    expect(planTrips([cluster], [auto]).update).toEqual([{ id: 3, start: "2027-03-03", end: "2027-03-08" }]);
  });

  it("removes an automatic trip whose flights and stays are gone unless it holds activities", () => {
    const empty = { id: 4, start: "2027-05-01", end: "2027-05-03", auto: true, deleted: false, hasActivities: false };
    const planned = { ...empty, id: 5, hasActivities: true };
    expect(planTrips([], [empty, planned]).remove).toEqual([4]);
  });
});

describe("activity pages", () => {
  it("reads opening hours from schema.org specifications and merges equal hours", () => {
    const hours = parseOpeningHours({
      openingHoursSpecification: [
        { dayOfWeek: ["https://schema.org/Wednesday", "https://schema.org/Thursday"], opens: "10:00:00", closes: "18:00:00" },
        { dayOfWeek: "Tuesday", opens: "10:00", closes: "18:00" },
        { dayOfWeek: "Friday", opens: "10:00", closes: "21:00" },
      ],
    });
    expect(hours).toEqual([
      { days: [2, 3, 4], opens: "10:00", closes: "18:00" },
      { days: [5], opens: "10:00", closes: "21:00" },
    ]);
  });

  it("reads opening hours text with day ranges that wrap past Sunday", () => {
    expect(parseOpeningHours({ openingHours: ["Fr-Mo 09:30-17:00", "We 12:00-20:00"] })).toEqual([
      { days: [1, 5, 6, 7], opens: "09:30", closes: "17:00" },
      { days: [3], opens: "12:00", closes: "20:00" },
    ]);
  });

  it("takes date, start time and duration from an event", () => {
    const html = `<script type="application/ld+json">{"@graph":[{"@type":"WebPage","name":"Tickets"},{"@type":"MusicEvent","name":"Fado night","startDate":"2027-03-04T20:00:00+00:00","endDate":"2027-03-04T22:15:00+00:00","location":{"@type":"Place","name":"Clube","address":{"streetAddress":"Rua A 1","postalCode":"1100-001","addressLocality":"Lisboa"}}}]}</script>`;
    expect(parseActivityPage(html)).toMatchObject({ name: "Fado night", date: "2027-03-04", startTime: "20:00", durationMinutes: 135, city: "Lisboa", address: "Rua A 1, 1100-001 Lisboa" });
  });

  it("falls back to Open Graph tags in any attribute order", () => {
    const html = `<meta content="Museu Calouste Gulbenkian" property="og:title"><meta property='og:image' content='https://example.org/a.jpg'>`;
    expect(parseActivityPage(html)).toMatchObject({ name: "Museu Calouste Gulbenkian", imageUrl: "https://example.org/a.jpg", durationMinutes: null });
  });

  it("skips a generic home page title in favour of the site name", () => {
    const html = `<meta property="og:title" content="Homepage" /><meta property="og:site_name" content="Museu Calouste Gulbenkian" />`;
    expect(parseActivityPage(html).name).toBe("Museu Calouste Gulbenkian");
  });

  it("does not mistake an article's publisher for the place the article is about", () => {
    const graph = {
      "@graph": [
        { "@type": ["TouristInformationCenter", "Organization"], "@id": "#org", name: "Mundo Cuervo", address: { streetAddress: "C. Guillermo Gonzalez Camarena 800", addressLocality: "Santa Fe" } },
        { "@type": "Article", name: "Jose Cuervo Express Train | Journey to the Soul of Tequila", publisher: { "@id": "#org" } },
      ],
    };
    const html = `<meta property="og:title" content="Jose Cuervo Express Train | Journey to the Soul of Tequila" /><meta property="og:site_name" content="Mundo Cuervo" /><script type="application/ld+json">${JSON.stringify(graph)}</script>`;
    expect(parseActivityPage(html)).toMatchObject({ name: "Jose Cuervo Express Train", address: null, city: null });
  });

  it("drops a generic greeting from a page title", () => {
    expect(parseActivityPage(`<title>Welcome :: Ultramar</title>`).name).toBe("Ultramar");
  });
});
