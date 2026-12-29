import type { ActivityAttributes, ContentState } from "../domain/contentState.ts";
import type { Alert } from "../domain/diff.ts";

const ALERT_SOUND = "default";

const localizedAlert = (alert: Alert) => ({
  title: { "loc-key": `${alert.key}.title`, "loc-args": alert.args },
  body: alert.titleOnly ? "" : { "loc-key": `${alert.key}.body`, "loc-args": alert.args },
  sound: ALERT_SOUND,
});

const seconds = (ms: number) => Math.floor(ms / 1000);

export function startPayload(timestamp: number, attributes: ActivityAttributes, state: ContentState, staleAtMs: number, alertKey: string) {
  return {
    aps: {
      timestamp,
      event: "start",
      "input-push-token": 1,
      "content-state": state,
      "attributes-type": "FlightActivityAttributes",
      attributes,
      alert: localizedAlert({ key: alertKey, args: [attributes.ident] }),
      "stale-date": seconds(staleAtMs),
    },
  };
}

export function updatePayload(timestamp: number, state: ContentState, staleAtMs: number, alert: Alert | null) {
  return {
    aps: {
      timestamp,
      event: "update",
      "content-state": state,
      "stale-date": seconds(staleAtMs),
      ...(alert ? { alert: localizedAlert(alert) } : {}),
    },
  };
}

export function endPayload(timestamp: number, state: ContentState | null, dismissAtMs: number | null, alert: Alert | null) {
  return {
    aps: {
      timestamp,
      event: "end",
      ...(state ? { "content-state": state } : {}),
      ...(dismissAtMs === null ? {} : { "dismissal-date": seconds(dismissAtMs) }),
      ...(alert ? { alert: localizedAlert(alert) } : {}),
    },
  };
}

export function notificationPayload(alert: Alert) {
  return {
    aps: {
      alert: { "title-loc-key": `${alert.key}.title`, "title-loc-args": alert.args, ...(alert.titleOnly ? {} : { "loc-key": `${alert.key}.body`, "loc-args": alert.args }) },
      sound: ALERT_SOUND,
      "interruption-level": "time-sensitive",
    },
  };
}
