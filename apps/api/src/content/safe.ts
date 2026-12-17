import { isIP } from 'node:net';
import { AuthError } from '../auth/input';

const invalid = (field: string, message: string) => new AuthError('INVALID_INPUT', 'Check the highlighted fields', 422, { [field]: [message] });

/**
 * Plain-text policy (FR-32 content safety): no raw HTML is ever stored. Control characters are dropped, newlines normalised and any
 * tag-like markup removed, so a stored value can never become executable markup in any consumer (web, CSV, e-mail, admin tools).
 * Clients must still render it as text, never as HTML.
 */
export function stripMarkup(input: string): string {
  // eslint-disable-next-line no-control-regex
  let text = input.normalize('NFC').replace(/\r\n?/g, '\n').replace(/[\u0000-\u0008\u000b\u000c\u000e-\u001f\u007f\u2028\u2029\u202a-\u202e\u2066-\u2069]/g, '');
  for (let i = 0; i < 5; i++) {
    const next = text.replace(/<!--[\s\S]*?-->/g, '').replace(/<\/?[a-zA-Z!?][^>]*>/g, '');
    if (next === text) break;
    text = next;
  }
  return text.replace(/<(?=[a-zA-Z/!?])/g, '').replace(/\n{4,}/g, '\n\n\n').trim();
}

export function plainText(value: unknown, field: string, min: number, max: number): string {
  if (typeof value !== 'string' || value.length > max * 4) throw invalid(field, `Length must be ${min}–${max}`);
  const text = stripMarkup(value);
  if ([...text].length < min || [...text].length > max) throw invalid(field, `Length must be ${min}–${max}`);
  return text;
}

export function plainLine(value: unknown, field: string, min: number, max: number): string {
  return plainText(value, field, min, max).replace(/\s*\n\s*/g, ' ');
}

const SUSPICIOUS_HOST = /(^|\.)(localhost|local|localdomain|internal|intranet|lan|home|corp|test|invalid|example)$/;
/** Public DNS names only: no IP literals (v4/v6, decimal/hex forms are normalised to v4 by WHATWG URL), no single-label or local-only suffixes. */
export function publicHost(host: string): boolean {
  const h = host.toLowerCase().replace(/^\[|\]$/g, '');
  if (!h || h.endsWith('.') || isIP(h) || SUSPICIOUS_HOST.test(h)) return false;
  return /^(?=.{4,253}$)([a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z]([a-z0-9-]{0,61}[a-z0-9])?$/.test(h);
}

/** Strict external URL: http(s) only, no credentials, no non-default port, public DNS host, bounded, no whitespace/control characters. Fragment is dropped. */
export function safeUrl(value: unknown, field: string, opts: { httpsOnly?: boolean } = {}): URL {
  if (typeof value !== 'string' || !value.length || value.length > 500) throw invalid(field, 'URL must be 1–500 characters');
  // eslint-disable-next-line no-control-regex
  if (/[\s\u0000-\u001f\u007f\\]/.test(value)) throw invalid(field, 'URL must not contain spaces or control characters');
  let url: URL;
  try { url = new URL(value); } catch { throw invalid(field, 'Invalid URL'); }
  const schemes = opts.httpsOnly ? ['https:'] : ['https:', 'http:'];
  if (!schemes.includes(url.protocol)) throw invalid(field, opts.httpsOnly ? 'Only https links are allowed' : 'Only http(s) links are allowed');
  if (url.username || url.password) throw invalid(field, 'URL must not contain credentials');
  if (url.port) throw invalid(field, 'Custom ports are not allowed');
  if (!publicHost(url.hostname)) throw invalid(field, 'Host is not a public domain name');
  url.hash = '';
  // The stored value is the WHATWG-normalised form (non-ASCII is percent-encoded, up to 9 chars per letter), so the DB limit of 500 must be re-checked here.
  if (url.toString().length > 500) throw invalid(field, 'URL must be 1–500 characters');
  return url;
}

export interface VideoSource { host: string; path: string; provider: string }
const PROVIDERS: Record<string, string> = { 'youtube.com': 'YOUTUBE', 'youtu.be': 'YOUTUBE', 'vimeo.com': 'VIMEO', 'facebook.com': 'FACEBOOK' };
export const DEFAULT_VIDEO_SOURCES = 'youtube.com,youtu.be,vimeo.com,facebook.com/watch';

/** VIDEO_ALLOWED_SOURCES = comma list of `host` or `host/path-prefix` (subdomains such as www./m. are included). Invalid entries are ignored. */
export function parseVideoSources(raw: string | undefined): VideoSource[] {
  const out: VideoSource[] = [];
  for (const entry of (raw && raw.trim() ? raw : DEFAULT_VIDEO_SOURCES).split(',')) {
    const e = entry.trim().toLowerCase(); if (!e) continue;
    const slash = e.indexOf('/'); const host = slash < 0 ? e : e.slice(0, slash); const path = slash < 0 ? '' : '/' + e.slice(slash + 1).replace(/^\/+|\/+$/g, '');
    if (!publicHost(host) || /[^a-z0-9/_.-]/.test(path)) continue;
    out.push({ host, path: path === '/' ? '' : path, provider: PROVIDERS[host] ?? host.toUpperCase().slice(0, 60) });
  }
  return out;
}

export function checkVideoUrl(value: unknown, field: string, sources: VideoSource[]): { url: string; provider: string } {
  const url = safeUrl(value, field, { httpsOnly: true });
  const hit = sources.find(s => (url.hostname === s.host || url.hostname.endsWith('.' + s.host)) && (!s.path || url.pathname === s.path || url.pathname.startsWith(s.path + '/')));
  if (!hit) throw new AuthError('VIDEO_SOURCE_NOT_ALLOWED', 'Video links are only accepted from the allowed sources', 422, { [field]: ['Source is not in the allowed list'] });
  return { url: url.toString(), provider: hit.provider };
}
