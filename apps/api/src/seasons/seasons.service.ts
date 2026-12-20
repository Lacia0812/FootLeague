import { Injectable } from '@nestjs/common';
import { createHash } from 'node:crypto';
import { PoolClient } from 'pg';
import { AuthStore } from '../auth/store';
import { cleanAvatar } from '../auth/avatar';
import { Permissions } from '../auth/permissions';
import { Identity } from '../auth/sessions';
import { AuthError, object, string, uuid } from '../auth/input';
import { checksum, defaultRules, fold, Format, FORMATS, slugify, validateRules } from './rules';

type Row = Record<string, any>; // eslint-disable-line @typescript-eslint/no-explicit-any -- pg rows are untyped
const ISO = /^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}(:\d{2}(\.\d+)?)?(Z|[+-]\d{2}:\d{2})$/;
const STATUSES = ['DRAFT', 'REGISTRATION_OPEN', 'REGISTRATION_LOCKED', 'SCHEDULED', 'ONGOING', 'COMPLETED', 'ARCHIVED', 'CANCELLED'];
const NEXT: Record<string, string[]> = {
  DRAFT: ['REGISTRATION_OPEN', 'CANCELLED'], REGISTRATION_OPEN: ['REGISTRATION_LOCKED', 'CANCELLED'],
  REGISTRATION_LOCKED: ['SCHEDULED', 'CANCELLED'], SCHEDULED: ['ONGOING', 'CANCELLED'], ONGOING: ['COMPLETED'], COMPLETED: ['ARCHIVED'], ARCHIVED: [], CANCELLED: [],
};
const FROZEN = ['ONGOING', 'COMPLETED', 'ARCHIVED', 'CANCELLED'];
const NIL = '00000000-0000-4000-8000-000000000000';
const conflict = (code: string, message: string) => new AuthError(code, message, 409);
const notFound = () => new AuthError('NOT_FOUND', 'Not found', 404);
const invalid = (field: string, message: string) => new AuthError('INVALID_INPUT', 'Check the highlighted fields', 422, { [field]: [message] });

function when(value: unknown, field: string): Date {
  if (typeof value !== 'string' || !ISO.test(value) || Number.isNaN(Date.parse(value))) throw invalid(field, 'ISO-8601 date-time with offset required');
  return new Date(value);
}
function zone(value: unknown): string {
  const tz = string(value, 'timezone', 1, 64);
  try { new Intl.DateTimeFormat('en', { timeZone: tz }); } catch { throw invalid('timezone', 'Unknown IANA time zone'); }
  return tz;
}
function optional(value: unknown, field: string, max: number): string | null {
  if (value === undefined || value === null || value === '') return null;
  return string(value, field, 1, max).trim();
}
function pos(value: unknown, fallback: number, max: number): number {
  if (value === undefined) return fallback;
  const n = Number(value);
  if (!Number.isInteger(n) || n < 1 || n > max) throw new AuthError('INVALID_INPUT', 'Invalid paging', 422);
  return n;
}
function pgError(error: unknown): never {
  const e = error as { code?: string; message?: string };
  if (e.code === '23505') throw conflict('SLUG_TAKEN', 'Slug is already used');
  if (e.code === '23514' && /FORMAT_LOCKED/.test(e.message ?? '')) throw conflict('FORMAT_LOCKED', 'Format cannot change after the draft stage');
  if (e.code === '23514' && /RULES?_LOCKED/.test(e.message ?? '')) throw conflict('RULES_LOCKED', 'Locked rules cannot be changed');
  if (e.code === '23514') throw invalid('dates', 'Dates must satisfy registration deadline ≤ start < end');
  throw error;
}
const view = (r: Row) => ({
  id: r.id, competitionId: r.competition_id, organizationId: r.organization_id, name: r.name, slug: r.slug, format: r.format, timezone: r.timezone,
  startAt: r.start_at, endAt: r.end_at, registrationDeadline: r.registration_deadline, status: r.status, isPublic: r.is_public,
  publishedRevision: r.published_revision, description: r.description, location: r.location, organizerContact: r.organizer_contact, version: r.version,
  suspended: r.suspended_at ? { at: r.suspended_at, reason: r.suspended_reason } : null, singleApprover: r.single_approver_reason ?? null,
});
/** Version of the competition's logo, NULL when it has none. */
const LOGO = '(SELECT l.version FROM competition_logos l WHERE l.competition_id=c.id) AS logo_version';
const competitionOf = (r: Row) => ({ name: r.competition_name, slug: r.competition_slug, logoVersion: r.logo_version ?? null });
const searchText = (competition: string, name: string, location: string | null) => fold(`${competition} ${name} ${location ?? ''}`);
const like = (t: string) => `%${t.replace(/[\\%_]/g, '\\$&')}%`;

@Injectable()
export class SeasonsService {
  constructor(private readonly store: AuthStore, private readonly permissions: Permissions) {}

  private async uniqueSlug(c: PoolClient, table: 'competitions' | 'seasons', wanted: unknown, name: string): Promise<string> {
    if (wanted !== undefined) {
      const slug = string(wanted, 'slug', 3, 80);
      if (!/^[a-z0-9]+(-[a-z0-9]+)*$/.test(slug)) throw invalid('slug', 'Lowercase letters, digits and single hyphens only');
      return slug;
    }
    const base = slugify(name);
    if (base.length < 3) throw invalid('slug', 'Name does not produce a usable slug; provide one');
    const taken = new Set((await c.query(`SELECT slug FROM ${table} WHERE slug LIKE $1`, [base.replace(/[\\%_]/g, '\\$&') + '%'])).rows.map(r => r.slug));
    for (let i = 1; i < 1000; i++) { const slug = i === 1 ? base : `${base}-${i}`.slice(-80); if (!taken.has(slug)) return slug; }
    throw conflict('SLUG_TAKEN', 'Could not allocate a slug');
  }

  async createCompetition(identity: Identity, input: unknown, requestId: string) {
    const b = object(input, ['organizationId', 'name', 'slug', 'description']);
    const organizationId = uuid(b.organizationId); const name = string(b.name, 'name', 3, 120).trim();
    await this.permissions.authorize(identity, 'ORGANIZATION', organizationId, 'ORGANIZER');
    try {
      return await this.store.transaction(async c => {
        const slug = await this.uniqueSlug(c, 'competitions', b.slug, name);
        const row = (await c.query('INSERT INTO competitions(organization_id,name,slug,description) VALUES($1,$2,$3,$4) RETURNING id,name,slug,description,version', [organizationId, name, slug, optional(b.description, 'description', 2000)])).rows[0];
        await this.permissions.audit(c, identity.userId, 'COMPETITION_CREATED', 'competition', row.id, null, row, 'Competition created', requestId);
        return row;
      });
    } catch (e) { return pgError(e); }
  }

  async updateCompetition(identity: Identity, id: string, input: unknown, requestId: string) {
    uuid(id); const b = object(input, ['name', 'description', 'expectedVersion']);
    const org = (await this.store.pool.query('SELECT organization_id FROM competitions WHERE id=$1', [id])).rows[0]?.organization_id;
    await this.permissions.authorize(identity, 'ORGANIZATION', org ?? NIL, 'ORGANIZER');
    if (!Number.isSafeInteger(b.expectedVersion)) throw invalid('expectedVersion', 'Required');
    return this.store.transaction(async c => {
      const before = (await c.query('SELECT * FROM competitions WHERE id=$1 FOR UPDATE', [id])).rows[0];
      if (!before) throw notFound();
      if (before.version !== b.expectedVersion) throw conflict('VERSION_CONFLICT', 'Competition changed; reload before saving');
      const name = b.name === undefined ? before.name : string(b.name, 'name', 3, 120).trim();
      const description = b.description === undefined ? before.description : optional(b.description, 'description', 2000);
      const after = (await c.query('UPDATE competitions SET name=$2,description=$3 WHERE id=$1 RETURNING id,name,slug,description,version', [id, name, description])).rows[0];
      for (const s of (await c.query('SELECT id,name,location FROM seasons WHERE competition_id=$1', [id])).rows) {
        await c.query('UPDATE seasons SET search_name=$2 WHERE id=$1', [s.id, searchText(name, s.name, s.location)]);
      }
      await this.permissions.audit(c, identity.userId, 'COMPETITION_UPDATED', 'competition', id, { name: before.name, description: before.description }, after, 'Competition updated', requestId);
      return after;
    });
  }

  /** input null = remove. The picture itself never enters the audit log, only its version. */
  async setLogo(identity: Identity, id: string, input: unknown, requestId: string) {
    uuid(id);
    const org = (await this.store.pool.query('SELECT organization_id FROM competitions WHERE id=$1', [id])).rows[0]?.organization_id;
    await this.permissions.authorize(identity, 'ORGANIZATION', org ?? NIL, 'ORGANIZER');
    const png = input === null ? null : cleanAvatar(input); const version = png && createHash('sha256').update(png).digest('hex').slice(0, 16);
    return this.store.transaction(async c => {
      await c.query('SELECT 1 FROM competitions WHERE id=$1 FOR UPDATE', [id]);
      const before = (await c.query('SELECT version FROM competition_logos WHERE competition_id=$1', [id])).rows[0]?.version ?? null;
      if (before !== version) {
        if (png) await c.query(`INSERT INTO competition_logos(competition_id,png,version) VALUES($1,$2,$3)
          ON CONFLICT (competition_id) DO UPDATE SET png=excluded.png,version=excluded.version,updated_at=now()`, [id, png, version]);
        else await c.query('DELETE FROM competition_logos WHERE competition_id=$1', [id]);
        await this.permissions.audit(c, identity.userId, png ? 'COMPETITION_LOGO_SET' : 'COMPETITION_LOGO_REMOVED', 'competition', id, { logoVersion: before }, { logoVersion: version }, png ? 'Competition logo changed' : 'Competition logo removed', requestId);
      }
      return { logoVersion: version };
    });
  }
  /** For the management pages: works before anything is published. */
  async managedLogo(identity: Identity, seasonId: string): Promise<Buffer> {
    uuid(seasonId); await this.permissions.authorizeView(identity, 'SEASON', seasonId, 'ORGANIZER');
    const row = (await this.store.pool.query('SELECT l.png FROM competition_logos l JOIN seasons s ON s.competition_id=l.competition_id WHERE s.id=$1', [seasonId])).rows[0];
    if (!row) throw notFound();
    return row.png;
  }
  /** Public only while the competition has a published season, like every other public read. */
  async publicLogo(slug: string): Promise<{ png: Buffer; version: string }> {
    const row = (await this.store.pool.query(`SELECT l.png,l.version FROM competition_logos l JOIN competitions c ON c.id=l.competition_id
      WHERE c.slug=$1 AND EXISTS(SELECT 1 FROM seasons s WHERE s.competition_id=c.id AND s.is_public)`, [slug.slice(0, 80)])).rows[0];
    if (!row) throw notFound();
    return row;
  }

  private checkDates(start: Date, end: Date, deadline: Date) {
    if (!(start < end)) throw invalid('endAt', 'End must be after start');
    if (!(deadline <= start)) throw invalid('registrationDeadline', 'Deadline must not be after the start');
  }

  async createSeason(identity: Identity, input: unknown, requestId: string) {
    const b = object(input, ['competitionId', 'name', 'slug', 'format', 'timezone', 'startAt', 'endAt', 'registrationDeadline', 'description', 'location', 'organizerContact']);
    const competitionId = uuid(b.competitionId); const name = string(b.name, 'name', 3, 120).trim();
    if (!FORMATS.includes(b.format as Format)) throw invalid('format', 'LEAGUE, GROUP_KNOCKOUT or KNOCKOUT');
    const format = b.format as Format; const tz = b.timezone === undefined ? 'Asia/Ho_Chi_Minh' : zone(b.timezone);
    const start = when(b.startAt, 'startAt'); const end = when(b.endAt, 'endAt'); const deadline = when(b.registrationDeadline, 'registrationDeadline');
    this.checkDates(start, end, deadline);
    const competition = (await this.store.pool.query('SELECT organization_id,name FROM competitions WHERE id=$1', [competitionId])).rows[0];
    await this.permissions.authorize(identity, 'ORGANIZATION', competition?.organization_id ?? NIL, 'ORGANIZER');
    const location = optional(b.location, 'location', 200);
    try {
      return await this.store.transaction(async c => {
        const slug = await this.uniqueSlug(c, 'seasons', b.slug, name);
        const row = (await c.query(`INSERT INTO seasons(competition_id,organization_id,name,slug,format,timezone,start_at,end_at,registration_deadline,description,location,organizer_contact,search_name,location_search)
          VALUES($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,$12,$13,$14) RETURNING *`, [competitionId, competition.organization_id, name, slug, format, tz, start, end, deadline,
          optional(b.description, 'description', 2000), location, optional(b.organizerContact, 'organizerContact', 300), searchText(competition.name, name, location), fold(location ?? '')])).rows[0];
        const rules = defaultRules(format);
        await c.query('INSERT INTO rule_versions(season_id,version_no,rules_json,checksum) VALUES($1,1,$2,$3)', [row.id, JSON.stringify(rules), checksum(rules)]);
        await this.permissions.audit(c, identity.userId, 'SEASON_CREATED', 'season', row.id, null, view(row), 'Season created', requestId);
        return { ...view(row), rules: { versionNo: 1, locked: false, rules } };
      });
    } catch (e) { return pgError(e); }
  }

  private async latestRules(c: { query: PoolClient['query'] }, id: string): Promise<Row> {
    return (await c.query('SELECT version_no,rules_json,checksum,locked_at,effective_at FROM rule_versions WHERE season_id=$1 ORDER BY version_no DESC LIMIT 1', [id])).rows[0];
  }
  private rulesView(r: Row) { return { versionNo: r.version_no, locked: !!r.locked_at, lockedAt: r.locked_at, checksum: r.checksum, rules: r.rules_json }; }

  async managed(identity: Identity) {
    if (await this.permissions.isAdmin(identity)) {
      // System admin sees every season read-only, except those it also organizes (SRS 3.2: Admin "Hỗ trợ").
      const all = (await this.store.pool.query(`SELECT s.*,c.name AS competition_name,c.slug AS competition_slug,${LOGO},EXISTS(SELECT 1 FROM role_bindings r WHERE r.user_id=$1 AND r.role='ORGANIZER' AND r.revoked_at IS NULL
        AND ((r.scope_type='SEASON' AND r.season_id=s.id) OR (r.scope_type='ORGANIZATION' AND r.organization_id=s.organization_id))) AS can_manage
        FROM seasons s JOIN competitions c ON c.id=s.competition_id WHERE s.deleted_at IS NULL ORDER BY s.created_at DESC,s.id LIMIT 200`, [identity.userId])).rows;
      return all.map(r => ({ ...view(r), competition: competitionOf(r), access: r.can_manage ? 'MANAGE' : 'VIEW' }));
    }
    const rows = (await this.store.pool.query(`SELECT DISTINCT s.*,c.name AS competition_name,c.slug AS competition_slug,${LOGO} FROM seasons s JOIN competitions c ON c.id=s.competition_id JOIN role_bindings r ON r.user_id=$1 AND r.role='ORGANIZER' AND r.revoked_at IS NULL
      AND ((r.scope_type='SEASON' AND r.season_id=s.id) OR (r.scope_type='ORGANIZATION' AND r.organization_id=s.organization_id))
      JOIN auth_sessions a ON a.id=$2 AND a.revoked_at IS NULL AND a.expires_at>now() WHERE s.deleted_at IS NULL ORDER BY s.created_at DESC,s.id LIMIT 200`, [identity.userId, identity.sessionId])).rows;
    return rows.map(r => ({ ...view(r), competition: competitionOf(r), access: 'MANAGE' }));
  }

  async competitions(identity: Identity) {
    return (await this.store.pool.query(`SELECT DISTINCT c.id,c.name,c.slug,c.organization_id AS "organizationId",c.version FROM competitions c
      JOIN role_bindings r ON r.user_id=$1 AND r.role='ORGANIZER' AND r.revoked_at IS NULL AND r.scope_type='ORGANIZATION' AND r.organization_id=c.organization_id
      JOIN auth_sessions a ON a.id=$2 AND a.revoked_at IS NULL AND a.expires_at>now() ORDER BY c.name,c.id LIMIT 200`, [identity.userId, identity.sessionId])).rows;
  }
  async organizations(identity: Identity) {
    return (await this.store.pool.query(`SELECT DISTINCT o.id,o.name FROM organizations o
      JOIN role_bindings r ON r.user_id=$1 AND r.role='ORGANIZER' AND r.revoked_at IS NULL AND r.scope_type='ORGANIZATION' AND r.organization_id=o.id
      JOIN auth_sessions a ON a.id=$2 AND a.revoked_at IS NULL AND a.expires_at>now() ORDER BY o.name,o.id LIMIT 50`, [identity.userId, identity.sessionId])).rows;
  }

  async detail(identity: Identity, id: string) {
    uuid(id); await this.permissions.authorizeView(identity, 'SEASON', id, 'ORGANIZER');
    const row = (await this.store.pool.query('SELECT * FROM seasons WHERE id=$1', [id])).rows[0];
    if (!row) throw notFound();
    const access = await this.permissions.authorize(identity, 'SEASON', id, 'ORGANIZER').then(() => 'MANAGE', () => 'VIEW');
    const competition = (await this.store.pool.query(`SELECT c.id,c.name,c.slug,${LOGO} FROM competitions c WHERE c.id=$1`, [row.competition_id])).rows[0];
    const canEditLogo = await this.permissions.authorize(identity, 'ORGANIZATION', row.organization_id, 'ORGANIZER').then(() => true, () => false);
    const versions = (await this.store.pool.query('SELECT version_no AS "versionNo",locked_at AS "lockedAt",created_at AS "createdAt",checksum FROM rule_versions WHERE season_id=$1 ORDER BY version_no DESC', [id])).rows;
    return { ...view(row), access, competition: { id: competition.id, name: competition.name, slug: competition.slug, logoVersion: competition.logo_version, canEditLogo }, rules: this.rulesView(await this.latestRules(this.store.pool, id)), ruleVersions: versions };
  }

  async preview(identity: Identity, id: string) {
    uuid(id); await this.permissions.authorizeView(identity, 'SEASON', id, 'ORGANIZER');
    const row = (await this.store.pool.query(`SELECT s.*,c.name AS competition_name,c.slug AS competition_slug,${LOGO} FROM seasons s JOIN competitions c ON c.id=s.competition_id WHERE s.id=$1`, [id])).rows[0];
    if (!row) throw notFound();
    return { preview: true, ...(await this.publicView(row)) };
  }

  async update(identity: Identity, id: string, input: unknown, requestId: string) {
    uuid(id);
    const b = object(input, ['expectedVersion', 'name', 'slug', 'format', 'timezone', 'startAt', 'endAt', 'registrationDeadline', 'description', 'location', 'organizerContact', 'reason']);
    await this.permissions.authorize(identity, 'SEASON', id, 'ORGANIZER');
    if (!Number.isSafeInteger(b.expectedVersion)) throw invalid('expectedVersion', 'Required');
    try {
      return await this.store.transaction(async c => {
        const before = (await c.query('SELECT s.*,c.name AS competition_name FROM seasons s JOIN competitions c ON c.id=s.competition_id WHERE s.id=$1 FOR UPDATE OF s', [id])).rows[0];
        if (!before) throw notFound();
        if (before.version !== b.expectedVersion) throw conflict('VERSION_CONFLICT', 'Season changed; reload before saving');
        if (['COMPLETED', 'ARCHIVED', 'CANCELLED'].includes(before.status)) throw conflict('SEASON_CLOSED', 'A closed season cannot be edited');
        const next: Row = { ...before };
        if (b.name !== undefined) next.name = string(b.name, 'name', 3, 120).trim();
        if (b.description !== undefined) next.description = optional(b.description, 'description', 2000);
        if (b.location !== undefined) next.location = optional(b.location, 'location', 200);
        if (b.organizerContact !== undefined) next.organizer_contact = optional(b.organizerContact, 'organizerContact', 300);
        if (b.timezone !== undefined) next.timezone = zone(b.timezone);
        if (b.slug !== undefined) {
          if (before.is_public && b.slug !== before.slug) throw conflict('SLUG_LOCKED', 'A published slug cannot change');
          next.slug = await this.uniqueSlug(c, 'seasons', b.slug, before.name);
        }
        const timing = ['startAt', 'endAt', 'registrationDeadline'].filter(k => b[k] !== undefined);
        if (timing.length) {
          if (before.status === 'ONGOING' && timing.some(k => k !== 'endAt')) throw conflict('SEASON_STARTED', 'Start and deadline are frozen once the season has started');
          if (before.status === 'REGISTRATION_LOCKED' && b.registrationDeadline !== undefined) throw conflict('REGISTRATION_LOCKED', 'Registration is locked');
          if (b.startAt !== undefined) next.start_at = when(b.startAt, 'startAt');
          if (b.endAt !== undefined) next.end_at = when(b.endAt, 'endAt');
          if (b.registrationDeadline !== undefined) next.registration_deadline = when(b.registrationDeadline, 'registrationDeadline');
          this.checkDates(new Date(next.start_at), new Date(next.end_at), new Date(next.registration_deadline));
        }
        if (b.format !== undefined) {
          if (!FORMATS.includes(b.format as Format)) throw invalid('format', 'LEAGUE, GROUP_KNOCKOUT or KNOCKOUT');
          if (b.format !== before.format) {
            const latest = await this.latestRules(c, id);
            if (before.status !== 'DRAFT' || latest.locked_at) throw conflict('FORMAT_LOCKED', 'Format cannot change once rules are locked or the season left draft');
            next.format = b.format;
            const rules = defaultRules(b.format as Format);
            await c.query('INSERT INTO rule_versions(season_id,version_no,rules_json,checksum) VALUES($1,$2,$3,$4)', [id, latest.version_no + 1, JSON.stringify(rules), checksum(rules)]);
          }
        }
        const row = (await c.query(`UPDATE seasons SET name=$2,slug=$3,format=$4,timezone=$5,start_at=$6,end_at=$7,registration_deadline=$8,description=$9,location=$10,organizer_contact=$11,search_name=$12,location_search=$13 WHERE id=$1 RETURNING *`,
          [id, next.name, next.slug, next.format, next.timezone, next.start_at, next.end_at, next.registration_deadline, next.description, next.location, next.organizer_contact,
            searchText(before.competition_name, next.name, next.location), fold(next.location ?? '')])).rows[0];
        const reason = typeof b.reason === 'string' && b.reason.trim().length >= 5 ? b.reason.trim() : 'Season details updated';
        await this.permissions.audit(c, identity.userId, 'SEASON_UPDATED', 'season', id, view(before), view(row), reason, requestId);
        return view(row);
      });
    } catch (e) { return pgError(e); }
  }

  async saveRules(identity: Identity, id: string, input: unknown, requestId: string) {
    uuid(id); const b = object(input, ['rules', 'expectedVersionNo', 'reason']);
    await this.permissions.authorize(identity, 'SEASON', id, 'ORGANIZER');
    if (!Number.isSafeInteger(b.expectedVersionNo)) throw invalid('expectedVersionNo', 'Required');
    const reason = string(b.reason, 'reason', 5, 500).trim();
    try {
      return await this.store.transaction(async c => {
        const season = (await c.query('SELECT format,status FROM seasons WHERE id=$1 FOR UPDATE', [id])).rows[0];
        if (!season) throw notFound();
        if (FROZEN.includes(season.status)) throw conflict('RULES_LOCKED', 'Core rules cannot change after the season started');
        const latest = await this.latestRules(c, id);
        if (latest.locked_at) throw conflict('RULES_LOCKED', 'Rules are locked; use the correction flow');
        if (latest.version_no !== b.expectedVersionNo) throw conflict('VERSION_CONFLICT', 'Rules changed; reload before saving');
        const rules = validateRules(season.format, b.rules); const sum = checksum(rules);
        if (sum === latest.checksum) return this.rulesView(latest);
        const row = (await c.query('INSERT INTO rule_versions(season_id,version_no,rules_json,checksum) VALUES($1,$2,$3,$4) RETURNING version_no,rules_json,checksum,locked_at', [id, latest.version_no + 1, JSON.stringify(rules), sum])).rows[0];
        await this.permissions.audit(c, identity.userId, 'RULES_SAVED', 'season', id, { versionNo: latest.version_no, checksum: latest.checksum }, { versionNo: row.version_no, checksum: sum }, reason, requestId);
        return this.rulesView(row);
      });
    } catch (e) { return pgError(e); }
  }

  private async lock(c: PoolClient, id: string, format: Format): Promise<Row> {
    const latest = await this.latestRules(c, id);
    if (latest.locked_at) return latest;
    validateRules(format, latest.rules_json);
    return (await c.query('UPDATE rule_versions SET locked_at=now(),effective_at=now() WHERE season_id=$1 AND version_no=$2 RETURNING version_no,rules_json,checksum,locked_at', [id, latest.version_no])).rows[0];
  }

  async lockRules(identity: Identity, id: string, input: unknown, requestId: string) {
    uuid(id); const b = object(input, ['reason', 'expectedVersionNo']); const reason = string(b.reason, 'reason', 5, 500).trim();
    if (b.expectedVersionNo !== undefined && !Number.isSafeInteger(b.expectedVersionNo)) throw invalid('expectedVersionNo', 'Positive integer');
    await this.permissions.authorize(identity, 'SEASON', id, 'ORGANIZER');
    return this.store.transaction(async c => {
      const season = (await c.query('SELECT format FROM seasons WHERE id=$1 FOR UPDATE', [id])).rows[0];
      if (!season) throw notFound();
      const before = await this.latestRules(c, id);
      // P22.46: optional guard so the organizer locks exactly the version on screen.
      if (b.expectedVersionNo !== undefined && before.version_no !== b.expectedVersionNo) throw conflict('VERSION_CONFLICT', 'Rules changed; reload before locking');
      const row = await this.lock(c, id, season.format);
      if (!before.locked_at) await this.permissions.audit(c, identity.userId, 'RULES_LOCKED', 'season', id, { versionNo: before.version_no, locked: false }, { versionNo: row.version_no, locked: true }, reason, requestId);
      return this.rulesView(row);
    });
  }

  async transition(identity: Identity, id: string, input: unknown, requestId: string) {
    uuid(id); const b = object(input, ['to', 'expectedVersion', 'reason']);
    const to = string(b.to, 'to', 1, 30); const reason = string(b.reason, 'reason', 5, 500).trim();
    if (!STATUSES.includes(to)) throw invalid('to', 'Unknown status');
    await this.permissions.authorize(identity, 'SEASON', id, 'ORGANIZER');
    if (!Number.isSafeInteger(b.expectedVersion)) throw invalid('expectedVersion', 'Required');
    try {
      return await this.store.transaction(async c => {
        const before = (await c.query('SELECT * FROM seasons WHERE id=$1 FOR UPDATE', [id])).rows[0];
        if (!before) throw notFound();
        if (before.version !== b.expectedVersion) throw conflict('VERSION_CONFLICT', 'Season changed; reload before saving');
        if (!NEXT[before.status].includes(to)) throw conflict('INVALID_TRANSITION', `Cannot move from ${before.status} to ${to}`);
        if (to === 'REGISTRATION_OPEN') {
          if (new Date(before.registration_deadline) <= new Date()) throw invalid('registrationDeadline', 'Deadline must be in the future to open registration');
          const prior = await this.latestRules(c, id);
          const locked = await this.lock(c, id, before.format); // registrations are made under a fixed rule version
          if (!prior.locked_at) await this.permissions.audit(c, identity.userId, 'RULES_LOCKED', 'season', id, { versionNo: prior.version_no, locked: false }, { versionNo: locked.version_no, locked: true }, reason, requestId);
        }
        if (to === 'REGISTRATION_LOCKED') {
          // Serialise with roster approvals, then freeze the approved rosters (immutable afterwards, enforced by DB triggers).
          await c.query("SELECT pg_advisory_xact_lock(hashtextextended('season-roster:'||$1,0))", [id]);
          if ((await c.query("SELECT 1 FROM registrations WHERE season_id=$1 AND status='SUBMITTED' LIMIT 1", [id])).rowCount) throw conflict('PENDING_REGISTRATIONS', 'Decide every submitted registration before locking');
          await c.query("UPDATE registrations SET locked_at=now() WHERE season_id=$1 AND status='APPROVED' AND locked_at IS NULL", [id]);
          await c.query('UPDATE season_teams SET locked_at=now() WHERE season_id=$1 AND locked_at IS NULL', [id]);
        }
        if (to === 'SCHEDULED' && !before.published_schedule_id) throw conflict('SCHEDULE_REQUIRED', 'A published schedule is required');
        const row = (await c.query('UPDATE seasons SET status=$2 WHERE id=$1 RETURNING *', [id, to])).rows[0];
        await this.permissions.audit(c, identity.userId, 'SEASON_STATUS_CHANGED', 'season', id, { status: before.status }, { status: to }, reason, requestId);
        return view(row);
      });
    } catch (e) { return pgError(e); }
  }

  async publication(identity: Identity, id: string, input: unknown, requestId: string) {
    uuid(id); const b = object(input, ['public', 'expectedVersion', 'reason']);
    if (typeof b.public !== 'boolean') throw invalid('public', 'Boolean required');
    const reason = string(b.reason, 'reason', 5, 500).trim();
    await this.permissions.authorize(identity, 'SEASON', id, 'ORGANIZER');
    if (!Number.isSafeInteger(b.expectedVersion)) throw invalid('expectedVersion', 'Required');
    return this.store.transaction(async c => {
      const before = (await c.query('SELECT * FROM seasons WHERE id=$1 FOR UPDATE', [id])).rows[0];
      if (!before) throw notFound();
      if (before.version !== b.expectedVersion) throw conflict('VERSION_CONFLICT', 'Season changed; reload before saving');
      if (before.is_public === b.public) return view(before);
      let revision = before.published_revision;
      if (b.public) {
        if (before.status === 'CANCELLED') throw conflict('SEASON_CLOSED', 'A cancelled season cannot be published');
        validateRules(before.format, (await this.latestRules(c, id)).rules_json);
        revision += 1;
        await c.query('INSERT INTO season_revisions(season_id,revision_no) VALUES($1,$2)', [id, revision]);
      }
      const row = (await c.query('UPDATE seasons SET is_public=$2,published_revision=$3 WHERE id=$1 RETURNING *', [id, b.public, revision])).rows[0];
      await this.permissions.audit(c, identity.userId, b.public ? 'SEASON_PUBLISHED' : 'SEASON_UNPUBLISHED', 'season', id, { isPublic: before.is_public }, { isPublic: b.public, revision }, reason, requestId);
      return view(row);
    });
  }

  // ---------- Public (anonymous) reads: only published seasons, no private columns ----------
  private async publicView(r: Row) {
    const rules = await this.latestRules(this.store.pool, r.id);
    const teams = (await this.store.pool.query('SELECT count(*)::int AS n FROM season_teams WHERE season_id=$1', [r.id])).rows[0].n;
    return {
      slug: r.slug, name: r.name, competition: { id: r.competition_id, ...competitionOf(r) }, format: r.format, status: r.status, timezone: r.timezone,
      startAt: r.start_at, endAt: r.end_at, registrationDeadline: r.registration_deadline, location: r.location, description: r.description, organizerContact: r.organizer_contact,
      revision: r.published_revision, teamCount: teams, rules: { versionNo: rules.version_no, locked: !!rules.locked_at, rules: rules.rules_json },
    };
  }

  async publicList(q: Record<string, unknown>) {
    const page = pos(q.page, 1, 100000); const pageSize = pos(q.pageSize, 20, 50);
    const where = ['s.is_public']; const args: unknown[] = [];
    const add = (sql: string, v: unknown) => { args.push(v); where.push(sql.replace('?', `$${args.length}`)); };
    if (q.q !== undefined) for (const t of fold(String(q.q).slice(0, 100)).split(' ').filter(Boolean).slice(0, 8)) add("s.search_name LIKE ? ESCAPE '\\'", like(t));
    if (q.location !== undefined) for (const t of fold(String(q.location).slice(0, 100)).split(' ').filter(Boolean).slice(0, 8)) add("s.location_search LIKE ? ESCAPE '\\'", like(t));
    // Picked area ("Phường X, TP. Y" or "TP. Y"): whole trailing parts of the location, so "Phường An Phú" never matches "Phường An Phú Đông" or "Phường Phú An".
    if (q.area !== undefined && String(q.area).trim()) add("', ' || s.location LIKE ? ESCAPE '\\'", `%, ${String(q.area).trim().slice(0, 100).replace(/[\\%_]/g, '\\$&')}`);
    if (q.status !== undefined) {
      const s = String(q.status);
      if (!STATUSES.includes(s) || s === 'DRAFT') throw new AuthError('INVALID_INPUT', 'Invalid status filter', 422, { status: ['Unknown status'] });
      add('s.status = ?', s);
    }
    if (q.format !== undefined) { if (!FORMATS.includes(String(q.format) as Format)) throw new AuthError('INVALID_INPUT', 'Invalid format filter', 422); add('s.format = ?', String(q.format)); }
    if (q.competition !== undefined) add('c.slug = ?', String(q.competition).slice(0, 80));
    if (q.from !== undefined) add('s.end_at >= ?', when(q.from, 'from'));
    if (q.to !== undefined) add('s.start_at <= ?', when(q.to, 'to'));
    const base = `FROM seasons s JOIN competitions c ON c.id=s.competition_id WHERE ${where.join(' AND ')}`;
    const total = (await this.store.pool.query(`SELECT count(*)::int AS n ${base}`, args)).rows[0].n;
    const rows = (await this.store.pool.query(`SELECT s.slug,s.name,s.format,s.status,s.location,s.start_at,s.end_at,s.timezone,c.name AS competition_name,c.slug AS competition_slug,${LOGO},
      (SELECT count(*)::int FROM season_teams t WHERE t.season_id=s.id) AS team_count ${base} ORDER BY s.start_at DESC,s.id LIMIT ${pageSize} OFFSET ${(page - 1) * pageSize}`, args)).rows;
    return { items: rows.map(r => ({ slug: r.slug, name: r.name, competition: competitionOf(r), format: r.format, status: r.status, location: r.location, startAt: r.start_at, endAt: r.end_at, timezone: r.timezone, teamCount: r.team_count })), page, pageSize, total };
  }

  async publicDetail(slug: string) {
    const row = (await this.store.pool.query(`SELECT s.*,c.name AS competition_name,c.slug AS competition_slug,${LOGO} FROM seasons s JOIN competitions c ON c.id=s.competition_id WHERE s.slug=$1 AND s.is_public`, [slug.slice(0, 80)])).rows[0];
    if (!row) throw notFound();
    return this.publicView(row);
  }

  async publicSearch(slug: string, q: Record<string, unknown>) {
    const season = (await this.store.pool.query('SELECT id FROM seasons WHERE slug=$1 AND is_public', [slug.slice(0, 80)])).rows[0];
    if (!season) throw notFound();
    const page = pos(q.page, 1, 100000); const pageSize = pos(q.pageSize, 20, 50);
    const term = fold(String(q.q ?? '').slice(0, 100));
    if (!term) throw new AuthError('INVALID_INPUT', 'Search text is required', 422, { q: ['Required'] });
    const type = q.type === undefined ? 'team' : String(q.type);
    const pattern = like(term);
    if (type === 'team') {
      const sql = "FROM season_teams st JOIN teams t ON t.id=st.team_id WHERE st.season_id=$1 AND t.search_name LIKE $2 ESCAPE '\\'";
      const total = (await this.store.pool.query(`SELECT count(*)::int AS n ${sql}`, [season.id, pattern])).rows[0].n;
      const items = (await this.store.pool.query(`SELECT t.id,t.name,t.locality ${sql} ORDER BY t.search_name,t.id LIMIT ${pageSize} OFFSET ${(page - 1) * pageSize}`, [season.id, pattern])).rows;
      return { type, items, page, pageSize, total };
    }
    if (type === 'player') {
      const sql = `FROM season_players sp JOIN players p ON p.id=sp.player_id JOIN season_teams st ON st.id=sp.season_team_id JOIN teams t ON t.id=st.team_id
        WHERE sp.season_id=$1 AND sp.eligibility_status<>'WITHDRAWN' AND p.search_name LIKE $2 ESCAPE '\\'`;
      const total = (await this.store.pool.query(`SELECT count(*)::int AS n ${sql}`, [season.id, pattern])).rows[0].n;
      const items = (await this.store.pool.query(`SELECT p.id,p.display_name AS "displayName",sp.position,sp.shirt_no AS "shirtNo",t.id AS "teamId",t.name AS "teamName" ${sql} ORDER BY p.search_name,p.id LIMIT ${pageSize} OFFSET ${(page - 1) * pageSize}`, [season.id, pattern])).rows;
      return { type, items, page, pageSize, total };
    }
    throw new AuthError('INVALID_INPUT', 'type must be team or player', 422, { type: ['team or player'] });
  }
}
