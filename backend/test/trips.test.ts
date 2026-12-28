import { describe, expect, it } from "vitest";
import { clusterTrips, planTrips, type TripItem } from "../src/domain/trips.ts";
import { checkFacts } from "../src/pageReader.ts";
import { parseActivityPage, parseOpeningHours, previewActivity } from "../src/trips.ts";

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

  it("drops a generic page name joined with a dash", () => {
    expect(parseActivityPage(`<meta property="og:title" content="Home - Museo Jumex">`).name).toBe("Museo Jumex");
  });

  it("combines nodes that describe the same place and reads coordinates with trailing junk", () => {
    const attraction = { "@context": "https://schema.org", "@type": "TouristAttraction", "@id": "https://www.chichenitza.com", name: "Chichen Itza", geo: { "@type": "GeoCoordinates", latitude: "20.6822064", longitude: "-88.5707974,16.67" } };
    const business = { "@context": "https://schema.org", "@type": "LocalBusiness", "@id": "https://www.chichenitza.com", name: "Chichen Itza", address: { "@type": "PostalAddress", streetAddress: "Carr. Costera del Golfo", addressLocality: "Chichen Itza", postalCode: "97751", addressCountry: "MEX" } };
    const html = [attraction, business].map((item) => `<script type="application/ld+json">${JSON.stringify(item)}</script>`).join("");
    expect(parseActivityPage(html)).toMatchObject({ name: "Chichen Itza", address: "Carr. Costera del Golfo, 97751 Chichen Itza, MEX", latitude: 20.6822064, longitude: -88.5707974 });
  });

  it("names a tour after the trip rather than the booking platform's head office", () => {
    const platform = { "@context": "https://schema.org", "@type": "Organization", name: "GetYourGuide", address: { "@type": "PostalAddress", streetAddress: "Sonnenburger Str. 73", postalCode: "10437", addressLocality: "Berlin", addressCountry: "DE" } };
    const tour = { "@context": "https://schema.org/", "@type": ["Product", "TouristTrip"], name: "Mexiko-Stadt: Ballonfahrt über Teotihuacán mit Frühstück, Höhle & Pyramiden" };
    const html = `<meta property="og:title" content="CDMX: Teotihuacan Ballonfahrt mit optionaler Pyramiden Tour | GetYourGuide">${[platform, tour].map((item) => `<script type="application/ld+json">${JSON.stringify(item)}</script>`).join("")}`;
    expect(parseActivityPage(html)).toMatchObject({ name: "Mexiko-Stadt: Ballonfahrt über Teotihuacán mit Frühstück, Höhle & Pyramiden", address: null, city: null });
  });

  it("keeps the length of a tour sold in many time slots but not the first slot's date", () => {
    const slot = (start: string, end: string) => ({ "@context": "https://schema.org", "@type": "Event", name: "Teotihuacán day trip", startDate: start, endDate: end });
    const html = `<script type="application/ld+json">${JSON.stringify([slot("2026-11-29T09:00:00", "2026-11-29T14:30:00"), slot("2026-11-30T10:00:00", "2026-11-30T15:30:00")])}</script>`;
    expect(parseActivityPage(html)).toMatchObject({ name: "Teotihuacán day trip", date: null, startTime: null, durationMinutes: 330 });
  });

  it("lists shows at different venues instead of taking the first one's place", () => {
    const show = (name: string, start: string, street: string, city: string) => ({ "@type": "SportsEvent", name, startDate: start, location: { "@type": "Place", name: `Arena ${city}`, address: { streetAddress: street, addressLocality: city } } });
    const html = `<script type="application/ld+json">${JSON.stringify([show("Monday show", "2027-06-07T20:00:00", "Calle Dos 20", "Puebla"), show("Friday show", "2027-06-04T19:00:00", "Calle Uno 10", "Mexico City")])}</script>`;
    const page = parseActivityPage(html);
    expect(page).toMatchObject({ address: null, city: null, date: null, startTime: null });
    expect(page.sessions.map(({ date, startTime, city }) => [date, startTime, city])).toEqual([["2027-06-04", "19:00", "Mexico City"], ["2027-06-07", "20:00", "Puebla"]]);
  });

  it("drops an address the model did not find on the page", () => {
    const facts = { describesActivity: true, name: "Museo Frida Kahlo", address: "Londres 247, Coyoacán", city: "Paris", countryCode: "mx", durationMinutes: null, openingHours: [], sessions: [] };
    expect(checkFacts(facts, "Museo Frida Kahlo\nLondres 247, Col. Del Carmen, COYOACAN")).toMatchObject({ address: "Londres 247, Coyoacán", city: null, countryCode: "MX" });
  });

  it("offers the structured data image when the Open Graph image is gone", () => {
    const park = { "@context": "https://schema.org", "@type": "AmusementPark", name: "Xcaret", image: ["https://cdn.example.com/xcaret/xcplus-01.webp"] };
    const html = `<meta property="og:image" content="https://www.xcaret.com/assets/xcaret/og/og.jpg"><script type="application/ld+json">${JSON.stringify(park)}</script>`;
    expect(parseActivityPage(html).imageUrls).toEqual(["https://www.xcaret.com/assets/xcaret/og/og.jpg", "https://cdn.example.com/xcaret/xcplus-01.webp"]);
  });

  it("reads the place and its pin from a Google Maps link", async () => {
    const link = "https://www.google.com/maps/place/Mercado+San+Juan+de+Dios/@20.6763807,-103.3490013,16z/data=!4m10!1m2!2m1!1sMercado+San+Juan+de+Dios+Guadalajara!3m6!1s0x8428b1f227f4e20d:0xea4a7076ec891660!8m2!3d20.6763807!4d-103.3402466";
    expect(await previewActivity(link, "<title>Google Maps</title>")).toMatchObject({ name: "Mercado San Juan de Dios", latitude: 20.6763807, longitude: -103.3402466 });
  });

  it("reads name and address from a Google Maps share link behind the consent page", async () => {
    const target = "https://maps.google.com/?q=Mercado+San+Juan+de+Dios,+Calz.+Independencia+Sur+40A,+44100+Guadalajara,+Jal.&ftid=0x8428b1f227f4e20d:0xea4a7076ec891660";
    const link = `https://consent.google.com/m?continue=${encodeURIComponent(target)}&gl=DE`;
    expect(await previewActivity(link, "<title>Bevor Sie zu Google Maps weitergehen</title>")).toMatchObject({ url: target, name: "Mercado San Juan de Dios", address: "Calz. Independencia Sur 40A, 44100 Guadalajara, Jal.", latitude: null });
  });

  it("reads the place from an Apple Maps link", async () => {
    const link = "https://maps.apple.com/place?coordinate=20.6743%2C-103.3394&name=Mercado%20San%20Juan%20de%20Dios";
    expect(await previewActivity(link)).toMatchObject({ name: "Mercado San Juan de Dios", latitude: 20.6743, longitude: -103.3394 });
  });
});
