import { createPrivateKey, sign, type KeyObject } from "node:crypto";
import http2 from "node:http2";

type Environment = "sandbox" | "production";

export type ApnsConfig = {
  keyId: string;
  teamId: string;
  bundleId: string;
  privateKey: string;
  environment: Environment;
};

export type PushRequest = {
  token: string;
  pushType: "liveactivity" | "alert" | "background";
  priority: 5 | 10;
  payload: unknown;
  expiresAtMs?: number;
};

export type PushResult = { status: number; reason: string | null };

const HOSTS = {
  sandbox: "https://api.sandbox.push.apple.com",
  production: "https://api.push.apple.com",
};
const TOKEN_TTL_MS = 50 * 60_000;
const REQUEST_TIMEOUT_MS = 10_000;

const base64url = (input: string | Buffer) => Buffer.from(input).toString("base64url");

export function providerToken(keyId: string, teamId: string, key: KeyObject, issuedAtSeconds: number): string {
  const unsigned = `${base64url(JSON.stringify({ alg: "ES256", kid: keyId }))}.${base64url(JSON.stringify({ iss: teamId, iat: issuedAtSeconds }))}`;
  const signature = sign("sha256", Buffer.from(unsigned), { key, dsaEncoding: "ieee-p1363" });
  return `${unsigned}.${base64url(signature)}`;
}

export const isDeadToken = (result: PushResult) =>
  result.status === 410 || (result.status === 400 && (result.reason === "BadDeviceToken" || result.reason === "DeviceTokenNotForTopic"));

export class Apns {
  private readonly config: ApnsConfig;
  private readonly key: KeyObject;
  private sessions: Partial<Record<Environment, http2.ClientHttp2Session>> = {};
  private token: { value: string; createdAt: number } | null = null;

  constructor(config: ApnsConfig) {
    this.config = config;
    this.key = createPrivateKey(config.privateKey);
  }

  async send(request: PushRequest): Promise<PushResult> {
    const result = await this.sendTo(this.config.environment, request);
    if (result.status !== 400 || result.reason !== "BadDeviceToken") return result;
    return this.sendTo(this.config.environment === "production" ? "sandbox" : "production", request);
  }

  private sendTo(environment: Environment, request: PushRequest): Promise<PushResult> {
    const topic = request.pushType === "liveactivity" ? `${this.config.bundleId}.push-type.liveactivity` : this.config.bundleId;
    const body = JSON.stringify(request.payload);
    const stream = this.connection(environment).request({
      ":method": "POST",
      ":path": `/3/device/${request.token}`,
      authorization: `bearer ${this.providerToken()}`,
      "apns-push-type": request.pushType,
      "apns-topic": topic,
      "apns-priority": String(request.priority),
      "apns-expiration": String(Math.floor((request.expiresAtMs ?? 0) / 1000)),
      "content-type": "application/json",
    });

    return new Promise((resolve, reject) => {
      let status = 0;
      let data = "";
      stream.setEncoding("utf8");
      stream.on("response", (headers) => (status = Number(headers[":status"])));
      stream.on("data", (chunk: string) => (data += chunk));
      stream.on("end", () => {
        const reason = data ? ((JSON.parse(data) as { reason?: string }).reason ?? null) : null;
        resolve({ status, reason });
      });
      stream.on("error", reject);
      stream.setTimeout(REQUEST_TIMEOUT_MS, () => {
        stream.close(http2.constants.NGHTTP2_CANCEL);
        this.close();
        reject(new Error("APNs request timed out"));
      });
      stream.end(body);
    });
  }

  close() {
    for (const session of Object.values(this.sessions)) session.close();
    this.sessions = {};
  }

  private connection(environment: Environment): http2.ClientHttp2Session {
    const existing = this.sessions[environment];
    if (existing && !existing.closed && !existing.destroyed) return existing;
    const session = http2.connect(HOSTS[environment]);
    session.on("error", () => session.destroy());
    session.on("close", () => {
      if (this.sessions[environment] === session) delete this.sessions[environment];
    });
    this.sessions[environment] = session;
    return session;
  }

  private providerToken(): string {
    const now = Date.now();
    if (!this.token || now - this.token.createdAt > TOKEN_TTL_MS) {
      this.token = { value: providerToken(this.config.keyId, this.config.teamId, this.key, Math.floor(now / 1000)), createdAt: now };
    }
    return this.token.value;
  }
}
