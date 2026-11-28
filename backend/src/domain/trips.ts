export type TripItem = { kind: "flight" | "stay"; start: string; end: string; city: string | null };

export type TripCluster = { start: string; end: string; name: string | null };

export type StoredTrip = { id: number; start: string; end: string; auto: boolean; deleted: boolean; hasActivities: boolean };

export type TripPlan = {
  insert: TripCluster[];
  update: { id: number; start: string; end: string }[];
  remove: number[];
};

const DAY = 86_400_000;
const addDays = (date: string, days: number) => new Date(Date.parse(`${date}T00:00:00Z`) + days * DAY).toISOString().slice(0, 10);
const overlaps = (a: { start: string; end: string }, b: { start: string; end: string }) => a.start <= b.end && b.start <= a.end;

export function clusterTrips(items: TripItem[]): TripCluster[] {
  const sorted = [...items].sort((a, b) => a.start.localeCompare(b.start) || a.end.localeCompare(b.end));
  const groups: TripItem[][] = [];
  let groupEnd = "";
  for (const item of sorted) {
    const group = groups.at(-1);
    if (group && item.start <= addDays(groupEnd, 1)) {
      group.push(item);
      if (item.end > groupEnd) groupEnd = item.end;
    } else {
      groups.push([item]);
      groupEnd = item.end;
    }
  }
  return groups
    .filter((group) => group.some((item) => item.kind === "stay") || group.filter((item) => item.kind === "flight").length >= 2)
    .map((group) => ({
      start: group[0]!.start,
      end: group.reduce((end, item) => (item.end > end ? item.end : end), group[0]!.end),
      name: group.find((item) => item.kind === "stay" && item.city)?.city ?? group.find((item) => item.city)?.city ?? null,
    }));
}

export function planTrips(clusters: TripCluster[], trips: StoredTrip[]): TripPlan {
  const plan: TripPlan = { insert: [], update: [], remove: [] };
  const matched = new Set<number>();
  for (const cluster of clusters) {
    const touching = trips.filter((trip) => overlaps(trip, cluster));
    touching.forEach((trip) => matched.add(trip.id));
    if (touching.length === 0) {
      plan.insert.push(cluster);
    } else if (touching.length === 1) {
      const [trip] = touching;
      if (trip!.auto && !trip!.deleted && (trip!.start !== cluster.start || trip!.end !== cluster.end)) {
        plan.update.push({ id: trip!.id, start: cluster.start, end: cluster.end });
      }
    }
  }
  for (const trip of trips) {
    if (trip.auto && !trip.deleted && !trip.hasActivities && !matched.has(trip.id)) plan.remove.push(trip.id);
  }
  return plan;
}
