import { readFileSync } from 'node:fs';
import { fcmTransport } from './fcm.transport';
/** FR-31 push abstraction. Tokens are never logged. */
export const PUSH_CATEGORIES = ['RESULT_CONFIRMED', 'MATCH_STARTED', 'SCHEDULE_CHANGE', 'NEWS'] as const;
export type PushCategory = typeof PUSH_CATEGORIES[number];
export const PUSH_PLATFORMS = ['ANDROID', 'IOS', 'WEB'] as const;

const CATEGORY_OF: Record<string, PushCategory> = {
  RESULT_CONFIRMED: 'RESULT_CONFIRMED', MATCH_STARTED: 'MATCH_STARTED', NEWS_PUBLISHED: 'NEWS',
  SCHEDULE_CHANGE: 'SCHEDULE_CHANGE', SCHEDULE_CHANGED: 'SCHEDULE_CHANGE', SCHEDULE_PUBLISHED: 'SCHEDULE_CHANGE', MATCH_POSTPONED: 'SCHEDULE_CHANGE',
};
export const categoryOf = (eventType: string): PushCategory | null => CATEGORY_OF[eventType] ?? null;

export interface PushMessage { token: string; platform: string; title: string; body: string; data: Record<string, string> }
export interface PushResult { ok: boolean; invalidToken?: boolean; reason?: string }
export interface PushProvider { readonly name: string; readonly enabled: boolean; send(message: PushMessage): Promise<PushResult> }

/** Default: no-op and disabled (nothing is recorded, nothing leaves the server). With PUSH_PROVIDER=log it is enabled and only prints a token-free line, for local demos. */
export class LogPushProvider implements PushProvider {
  readonly name = 'log';
  constructor(readonly enabled = false, private readonly out: (line: string) => void = line => console.log(line)) {}
  async send(message: PushMessage): Promise<PushResult> {
    this.out(`[push:log] platform=${message.platform} title="${message.title}"`);
    return { ok: true, reason: 'LOG_ONLY' };
  }
}

export interface FcmRequest { projectId: string; body: { message: { token: string; notification: { title: string; body: string }; data: Record<string, string>; android?: { priority: string } } } }
/**
 * FCM HTTP v1. Environment factory supplies OAuth/HTTP transport when configured.
 * Explicit constructor injection remains available for isolated tests.
 */
export class FcmPushProvider implements PushProvider {
  readonly name = 'fcm';
  readonly enabled: boolean;
  constructor(private readonly env: { projectId?: string; serviceAccountJson?: string }, private readonly transport?: (request: FcmRequest) => Promise<PushResult>) {
    this.enabled = !!env.projectId && !!env.serviceAccountJson;
  }
  static fromEnv(e: NodeJS.ProcessEnv = process.env) {
    const account = serviceAccount(e);
    return new FcmPushProvider({ projectId: e.FCM_PROJECT_ID || account?.projectId, serviceAccountJson: account?.json }, account ? fcmTransport(account.json) : undefined);
  }
  build(m: PushMessage): FcmRequest {
    return { projectId: this.env.projectId ?? '', body: { message: { token: m.token, notification: { title: m.title, body: m.body }, data: m.data, android: { priority: 'HIGH' } } } };
  }
  async send(m: PushMessage): Promise<PushResult> {
    if (!this.enabled) return { ok: false, reason: 'FCM_DISABLED' };
    if (!this.transport) return { ok: false, reason: 'FCM_TRANSPORT_MISSING' };
    return this.transport(this.build(m));
  }
}

/**
 * Server key: FCM_SERVICE_ACCOUNT_FILE (read-only mounted file, preferred: the key never appears in the container environment) or FCM_SERVICE_ACCOUNT_JSON.
 * A missing, empty or malformed file disables push; the message names neither the content nor the parser error (which could quote it).
 */
function serviceAccount(e: NodeJS.ProcessEnv): { json: string; projectId?: string } | undefined {
  try {
    const json = (e.FCM_SERVICE_ACCOUNT_FILE ? readFileSync(e.FCM_SERVICE_ACCOUNT_FILE, 'utf8') : e.FCM_SERVICE_ACCOUNT_JSON ?? '').trim();
    if (!json) return undefined;
    const parsed = JSON.parse(json);
    if (parsed?.type !== 'service_account') throw new Error('type');
    return { json, projectId: typeof parsed.project_id === 'string' ? parsed.project_id : undefined };
  } catch { console.warn('[push] FCM service account is unreadable or invalid; push stays disabled'); return undefined; }
}

export function providerFromEnv(e: NodeJS.ProcessEnv = process.env): PushProvider {
  if (e.PUSH_PROVIDER === 'fcm') { const fcm = FcmPushProvider.fromEnv(e); if (fcm.enabled) return fcm; }
  if (e.PUSH_PROVIDER === 'log') return new LogPushProvider(true);
  return new LogPushProvider(false);
}
