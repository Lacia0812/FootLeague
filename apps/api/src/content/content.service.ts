import { Injectable } from '@nestjs/common';
import { createHash } from 'node:crypto';
import { PoolClient } from 'pg';
import { AuthStore } from '../auth/store';
import { Permissions } from '../auth/permissions';
import { Identity } from '../auth/sessions';
import { AuthError, object, uuid } from '../auth/input';
import { plainLine, plainText, safeUrl } from './safe';

type Row = Record<string, any>; // eslint-disable-line @typescript-eslint/no-explicit-any -- pg rows are untyped
export const KINDS = ['NEWS', 'CHARTER', 'SPONSOR', 'PRIZE'] as const;
type Kind = typeof KINDS[number];
const LIMITS: Record<Kind, number> = { NEWS: 500, CHARTER: 1, SPONSOR: 60, PRIZE: 60 };
const notFound = () => new AuthError('NOT_FOUND', 'Not found', 404);
const conflict = (code: string, message: string) => new AuthError(code, message, 409);
const invalid = (field: string, message: string) => new AuthError('INVALID_INPUT', 'Check the highlighted fields', 422, { [field]: [message] });
const MAX_BODY: Record<Kind, number> = { NEWS: 10000, CHARTER: 20000, SPONSOR: 500, PRIZE: 1000 };

function version(value: unknown): number {
  if (!Number.isInteger(value) || (value as number) < 1 || (value as number) > 1_000_000) throw invalid('expectedVersion', 'Integer version required');
  return value as number;
}
function paging(value: unknown, fallback: number, min: number, max: number): number {
  if (value === undefined) return fallback;
  const n = Number(value);
  if (typeof value !== 'string' || !/^\d{1,6}$/.test(value) || n < min || n > max) throw new AuthError('INVALID_INPUT', 'Invalid paging', 422);
  return n;
}
const digest = (r: Row) => createHash('sha256').update(String(r.body)).digest('hex').slice(0, 16);
/** Audit snapshot: no full body, only a fingerprint, so the audit log stays small and never duplicates long content. */
const snap = (r: Row) => ({ kind: r.kind, status: r.status, title: r.title, version: r.version, position: r.position, linkUrl: r.link_url, logoUrl: r.logo_url, bodyLength: String(r.body).length, bodySha: digest(r) });
const manage = (r: Row) => ({ id: r.id, seasonId: r.season_id, kind: r.kind, status: r.status, title: r.title, body: r.body, linkUrl: r.link_url, logoUrl: r.logo_url, position: r.position, version: r.version, publishedAt: r.published_at, createdAt: r.created_at, updatedAt: r.updated_at });
const excerpt = (body: string) => { const t = body.replace(/\s+/g, ' ').trim(); return t.length > 200 ? t.slice(0, 197) + '...' : t; };
const publicView = (r: Row, full: boolean) => ({ id: r.id, kind: r.kind, title: r.title, ...(full || r.kind !== 'NEWS' ? { body: r.body } : { excerpt: excerpt(r.body) }), linkUrl: r.link_url, logoUrl: r.logo_url, position: r.position, publishedAt: r.published_at, updatedAt: r.updated_at });

/** FR-32. Organizer-managed season content with DRAFT/PUBLISHED. Public readers only ever see PUBLISHED rows of PUBLIC seasons. */
@Injectable()
export class ContentService {
  constructor(private readonly store: AuthStore, private readonly permissions: Permissions) {}

  private async season(identity: Identity, seasonId: string, view = false) {
    uuid(seasonId); await this.permissions[view ? 'authorizeView' : 'authorize'](identity, 'SEASON', seasonId, 'ORGANIZER');
    const s = (await this.store.pool.query('SELECT id,slug,is_public FROM seasons WHERE id=$1', [seasonId])).rows[0];
    if (!s) throw notFound();
    return s;
  }

  private fields(kind: Kind, b: Row, current?: Row) {
    const has = (k: string) => b[k] !== undefined;
    const title = has('title') ? plainLine(b.title, 'title', kind === 'NEWS' || kind === 'CHARTER' ? 3 : 2, kind === 'NEWS' || kind === 'CHARTER' ? 200 : 120) : current?.title;
    if (title === undefined) throw invalid('title', 'Title is required');
    const body = has('body') ? plainText(b.body === null ? '' : b.body, 'body', kind === 'NEWS' || kind === 'CHARTER' ? 1 : 0, MAX_BODY[kind]) : current?.body ?? '';
    if ((kind === 'NEWS' || kind === 'CHARTER') && !body) throw invalid('body', 'Content is required');
    for (const f of ['linkUrl', 'logoUrl']) if (has(f) && b[f] !== null && kind !== 'SPONSOR') throw invalid(f, 'Links are only available for sponsors');
    const url = (f: string, col: string) => !has(f) ? current?.[col] ?? null : b[f] === null || b[f] === '' ? null : safeUrl(b[f], f).toString();
    const position = has('position') ? (Number.isInteger(b.position) && b.position >= 0 && b.position <= 1000 ? b.position as number : (() => { throw invalid('position', 'Integer 0–1000'); })()) : current?.position ?? 0;
    return { title, body, linkUrl: url('linkUrl', 'link_url'), logoUrl: url('logoUrl', 'logo_url'), position };
  }

  async list(identity: Identity, seasonId: string, query: Record<string, unknown>) {
    await this.season(identity, seasonId, true);
    const kind = query.kind === undefined ? null : KINDS.includes(query.kind as Kind) ? query.kind as Kind : (() => { throw invalid('kind', 'Unknown kind'); })();
    const status = query.status === undefined ? null : ['DRAFT', 'PUBLISHED', 'ARCHIVED'].includes(String(query.status)) ? String(query.status) : (() => { throw invalid('status', 'Unknown status'); })();
    const rows = (await this.store.pool.query(`SELECT * FROM content_items WHERE season_id=$1 AND ($2::text IS NULL OR kind=$2) AND (($3::text IS NULL AND status<>'ARCHIVED') OR status=$3)
      ORDER BY kind,position,created_at DESC,id LIMIT 500`, [seasonId, kind, status])).rows;
    return { items: rows.map(manage) };
  }

  async create(identity: Identity, seasonId: string, input: unknown, requestId: string) {
    const b = object(input, ['kind', 'title', 'body', 'linkUrl', 'logoUrl', 'position']);
    if (!KINDS.includes(b.kind as Kind)) throw invalid('kind', 'One of NEWS, CHARTER, SPONSOR, PRIZE');
    const kind = b.kind as Kind; await this.season(identity, seasonId);
    const f = this.fields(kind, b);
    return this.store.transaction(async c => {
      await c.query('SELECT id FROM seasons WHERE id=$1 FOR UPDATE', [seasonId]); // serialises the per-kind cap and the single charter
      const n = Number((await c.query("SELECT count(*) AS n FROM content_items WHERE season_id=$1 AND kind=$2 AND status<>'ARCHIVED'", [seasonId, kind])).rows[0].n);
      if (n >= LIMITS[kind]) throw conflict(kind === 'CHARTER' ? 'CHARTER_EXISTS' : 'CONTENT_LIMIT', kind === 'CHARTER' ? 'The season already has a charter; edit it instead' : 'Too many items of this kind');
      const row = (await c.query('INSERT INTO content_items(season_id,kind,title,body,link_url,logo_url,position,created_by,updated_by) VALUES($1,$2,$3,$4,$5,$6,$7,$8,$8) RETURNING *', [seasonId, kind, f.title, f.body, f.linkUrl, f.logoUrl, f.position, identity.userId])).rows[0];
      await this.permissions.audit(c, identity.userId, 'CONTENT_CREATED', 'content_item', row.id, null, snap(row), 'Content draft created', requestId);
      return manage(row);
    });
  }

  private async lock(c: PoolClient, seasonId: string, itemId: string, expected: number): Promise<Row> {
    const row = (await c.query("SELECT * FROM content_items WHERE id=$1 AND season_id=$2 AND status<>'ARCHIVED' FOR UPDATE", [uuid(itemId), seasonId])).rows[0];
    if (!row) throw notFound();
    if (row.version !== expected) throw conflict('VERSION_CONFLICT', 'Content changed; reload before saving');
    return row;
  }

  async update(identity: Identity, seasonId: string, itemId: string, input: unknown, requestId: string) {
    const b = object(input, ['expectedVersion', 'title', 'body', 'linkUrl', 'logoUrl', 'position']);
    const expected = version(b.expectedVersion); await this.season(identity, seasonId);
    return this.store.transaction(async c => {
      const before = await this.lock(c, seasonId, itemId, expected);
      const f = this.fields(before.kind, b, before);
      const row = (await c.query('UPDATE content_items SET title=$2,body=$3,link_url=$4,logo_url=$5,position=$6,version=version+1,updated_by=$7,updated_at=now() WHERE id=$1 RETURNING *', [before.id, f.title, f.body, f.linkUrl, f.logoUrl, f.position, identity.userId])).rows[0];
      await this.permissions.audit(c, identity.userId, 'CONTENT_UPDATED', 'content_item', row.id, snap(before), snap(row), 'Content edited', requestId);
      return manage(row);
    });
  }

  /** PUBLISH / UNPUBLISH / ARCHIVE. Repeating the target state is a no-op. Only the first publication of NEWS emits an outbox event (followers are notified once). */
  async transition(identity: Identity, seasonId: string, itemId: string, input: unknown, requestId: string) {
    const b = object(input, ['expectedVersion', 'action']);
    const expected = version(b.expectedVersion);
    const action = ['PUBLISH', 'UNPUBLISH', 'ARCHIVE'].includes(String(b.action)) ? String(b.action) : (() => { throw invalid('action', 'PUBLISH, UNPUBLISH or ARCHIVE'); })();
    const season = await this.season(identity, seasonId);
    return this.store.transaction(async c => {
      const before = await this.lock(c, seasonId, itemId, expected);
      const target = action === 'PUBLISH' ? 'PUBLISHED' : action === 'UNPUBLISH' ? 'DRAFT' : 'ARCHIVED';
      if (before.status === target) return manage(before);
      const row = (await c.query('UPDATE content_items SET status=$2,published_at=CASE WHEN $2=\'PUBLISHED\' THEN COALESCE(published_at,now()) ELSE published_at END,version=version+1,updated_by=$3,updated_at=now() WHERE id=$1 RETURNING *', [before.id, target, identity.userId])).rows[0];
      await this.permissions.audit(c, identity.userId, `CONTENT_${action === 'PUBLISH' ? 'PUBLISHED' : action === 'UNPUBLISH' ? 'UNPUBLISHED' : 'ARCHIVED'}`, 'content_item', row.id, snap(before), snap(row), `Content ${action.toLowerCase()}`, requestId);
      if (target === 'PUBLISHED' && row.kind === 'NEWS' && !before.published_at) {
        const seq = Number((await c.query("SELECT COALESCE(max(sequence),0)+1 AS n FROM outbox_events WHERE aggregate_type='CONTENT' AND aggregate_id=$1", [row.id])).rows[0].n);
        // Only data that is public once published; the delivery step re-checks that the item is still PUBLISHED.
        await c.query("INSERT INTO outbox_events(aggregate_type,aggregate_id,aggregate_version,sequence,event_type,payload,visibility) VALUES('CONTENT',$1,$2,$3,'NEWS_PUBLISHED',$4,'PUBLIC')", [row.id, row.version, seq, JSON.stringify({ seasonId, itemId: row.id, slug: season.slug, title: row.title })]);
      }
      return manage(row);
    });
  }

  // ---- Public readers: PUBLISHED rows of PUBLIC seasons only. Unknown, private and draft all give the same 404 ----
  private async publicSeason(slug: string): Promise<Row> {
    if (typeof slug !== 'string' || slug.length < 3 || slug.length > 80) throw notFound();
    const s = (await this.store.pool.query('SELECT id,slug,name FROM seasons WHERE slug=$1 AND is_public', [slug])).rows[0];
    if (!s) throw notFound();
    return s;
  }
  async publicContent(slug: string) {
    const s = await this.publicSeason(slug);
    const rows = (await this.store.pool.query("SELECT * FROM content_items WHERE season_id=$1 AND status='PUBLISHED' ORDER BY position,published_at DESC,id", [s.id])).rows;
    const of = (k: Kind) => rows.filter(r => r.kind === k);
    const news = of('NEWS').sort((a, b) => +new Date(b.published_at) - +new Date(a.published_at));
    return { seasonId: s.id, news: news.slice(0, 10).map(r => publicView(r, false)), newsTotal: news.length, charter: of('CHARTER')[0] ? publicView(of('CHARTER')[0], true) : null, sponsors: of('SPONSOR').map(r => publicView(r, true)), prizes: of('PRIZE').map(r => publicView(r, true)) };
  }
  async publicNews(slug: string, query: Record<string, unknown>) {
    const s = await this.publicSeason(slug); const limit = paging(query.limit, 20, 1, 50); const offset = paging(query.offset, 0, 0, 100000);
    const rows = (await this.store.pool.query("SELECT *,count(*) OVER() AS total FROM content_items WHERE season_id=$1 AND kind='NEWS' AND status='PUBLISHED' ORDER BY published_at DESC,id LIMIT $2 OFFSET $3", [s.id, limit, offset])).rows;
    return { items: rows.map(r => publicView(r, false)), total: rows.length ? Number(rows[0].total) : 0, limit, offset };
  }
  async publicItem(slug: string, itemId: string) {
    const s = await this.publicSeason(slug);
    const row = (await this.store.pool.query("SELECT * FROM content_items WHERE id=$1 AND season_id=$2 AND status='PUBLISHED'", [uuid(itemId), s.id])).rows[0];
    if (!row) throw notFound();
    return publicView(row, true);
  }
}
