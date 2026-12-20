import { Link, Source } from './tools';

export interface AssistantContext { seasonSlug?: string; matchId?: string; teamId?: string }
export type ReplyStatus = 'ANSWERED' | 'CLARIFY' | 'NO_DATA' | 'REFUSED' | 'LIMIT';
export interface Clarification { label: string; context: AssistantContext }
/** What an engine (BASIC or LLM) produces; the service adds ids, mode and timestamps. */
export interface Draft { status: ReplyStatus; text: string; sources: Source[]; links: Link[]; clarifications: Clarification[]; context: AssistantContext }

export const SLUG_RE = /^[a-z0-9][a-z0-9-]{2,79}$/;
export const UUID_RE = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/;

/** Routes the client may open: built by the server from validated ids only. */
export const ROUTE_RE = /^\/(seasons(\/[a-z0-9-]{3,80}(\/standings)?)?|matches\/[0-9a-f-]{36}|venues|dashboard|follows|manage(\/[0-9a-f-]{36}(\/(results|schedule|registrations))?)?|teams|schedule|admin(\/audit)?|lineups\/[0-9a-f-]{36}\/[0-9a-f-]{36})$/;

/** Links: one per route. Sources: one per kind + route (e.g. the rules version cited by two tools). */
export function dedupe<T extends { route: string; label: string; kind?: string }>(items: T[], max: number): T[] {
  const seen = new Set<string>(); const out: T[] = [];
  for (const item of items) { const k = `${item.kind ?? ''}|${item.route}`; if (!seen.has(k) && ROUTE_RE.test(item.route)) { seen.add(k); out.push(item); } }
  return out.slice(0, max);
}
