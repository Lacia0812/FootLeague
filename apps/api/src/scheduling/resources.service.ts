import { Injectable } from '@nestjs/common';
import { PoolClient } from 'pg';
import { AuthStore } from '../auth/store';
import { Permissions } from '../auth/permissions';
import { Identity } from '../auth/sessions';
import { AuthError, email, object, string, uuid } from '../auth/input';

type Row = Record<string, any>; // eslint-disable-line @typescript-eslint/no-explicit-any -- pg rows are untyped
const invalid = (field: string, message: string) => new AuthError('INVALID_INPUT', 'Check the highlighted fields', 422, { [field]: [message] });
const instant = (value: unknown, field: string): string => {
  const text = string(value, field, 10, 40);
  const ms = Date.parse(text);
  if (!Number.isFinite(ms) || !/(Z|[+-]\d{2}:?\d{2})$/.test(text)) throw invalid(field, 'ISO-8601 time with offset required');
  return new Date(ms).toISOString();
};

/** FR-13: pitches, maintenance/busy blocks, referees and crews. All writes are organizer-scoped and audited. */
@Injectable()
export class ResourcesService {
  constructor(private readonly store: AuthStore, private readonly permissions: Permissions) {}

  private async org(identity: Identity, orgId: string, view = false) { uuid(orgId); await this.permissions[view ? 'authorizeView' : 'authorize'](identity, 'ORGANIZATION', orgId, 'ORGANIZER'); }

  async resourceId(c: { query: PoolClient['query'] }, kind: 'PITCH' | 'TEAM' | 'REFEREE', id: string): Promise<string> {
    const col = kind === 'PITCH' ? 'pitch_id' : kind === 'TEAM' ? 'team_id' : 'referee_id';
    const found = (await c.query(`SELECT id FROM resources WHERE ${col}=$1`, [id])).rows[0];
    if (found) return found.id;
    return (await c.query(`INSERT INTO resources(kind,${col}) VALUES($1,$2) ON CONFLICT(${col}) DO UPDATE SET kind=EXCLUDED.kind RETURNING id`, [kind, id])).rows[0].id;
  }

  async createVenue(identity: Identity, orgId: string, input: unknown, requestId: string) {
    await this.org(identity, orgId);
    const b = object(input, ['name', 'address', 'timezone', 'pitches', 'area', 'contactPhone', 'description']);
    const name = string(b.name, 'name', 2, 120).trim(); const address = b.address === undefined ? null : string(b.address, 'address', 0, 300);
    const opt = (v: unknown, f: string, max: number) => v === undefined || v === null ? null : (string(v, f, 0, max).trim() || null);
    const area = opt(b.area, 'area', 120), contactPhone = opt(b.contactPhone, 'contactPhone', 30), description = opt(b.description, 'description', 1000);
    const pitches = Array.isArray(b.pitches) ? b.pitches.map(p => string(p, 'pitches', 1, 80).trim()) : [];
    if (pitches.length > 20 || new Set(pitches.map(p => p.toLowerCase())).size !== pitches.length) throw invalid('pitches', 'Up to 20 distinct pitch names');
    return this.store.transaction(async c => {
      if ((await c.query('SELECT 1 FROM venues WHERE organization_id=$1 AND lower(name)=lower($2)', [orgId, name])).rowCount) throw new AuthError('DUPLICATE_NAME', 'Another venue already has this name', 409, { name: ['Tên sân đã tồn tại'] });
      const venue = (await c.query('INSERT INTO venues(organization_id,name,address,area,contact_phone,description) VALUES($1,$2,$3,$4,$5,$6) RETURNING id,name', [orgId, name, address, area, contactPhone, description])).rows[0];
      const created = [];
      for (const p of pitches) { const row = (await c.query('INSERT INTO pitches(venue_id,name) VALUES($1,$2) RETURNING id,name,status', [venue.id, p])).rows[0]; await this.resourceId(c, 'PITCH', row.id); created.push(row); }
      await this.permissions.audit(c, identity.userId, 'VENUE_CREATED', 'venue', venue.id, null, { name, pitches }, 'Venue registered', requestId);
      return { id: venue.id, name, address, area, contactPhone, description, pitches: created };
    });
  }

  async venues(identity: Identity, orgId: string) {
    await this.org(identity, orgId, true);
    // inUse: the pitch has history (schedule, booking, price rule, block) → it can only be deactivated, never deleted.
    const rows = (await this.store.pool.query(`SELECT v.id AS venue_id,v.name AS venue_name,v.address,v.area,v.contact_phone,v.description,v.booking_enabled,
        p.id AS pitch_id,p.name AS pitch_name,p.status,
        (p.id IS NOT NULL AND (EXISTS(SELECT 1 FROM schedule_assignments a WHERE a.pitch_id=p.id) OR EXISTS(SELECT 1 FROM bookings b WHERE b.pitch_id=p.id)
          OR EXISTS(SELECT 1 FROM booking_lines l WHERE l.pitch_id=p.id) OR EXISTS(SELECT 1 FROM price_rules pr WHERE pr.pitch_id=p.id)
          OR EXISTS(SELECT 1 FROM resources r JOIN resource_blocks rb ON rb.resource_id=r.id WHERE r.pitch_id=p.id))) AS in_use
      FROM venues v LEFT JOIN pitches p ON p.venue_id=v.id WHERE v.organization_id=$1 ORDER BY v.name,p.name`, [orgId])).rows;
    const map = new Map<string, Row>();
    for (const r of rows) {
      const v = map.get(r.venue_id) ?? { id: r.venue_id, name: r.venue_name, address: r.address, area: r.area, contactPhone: r.contact_phone, description: r.description, bookingEnabled: r.booking_enabled, pitches: [] }; map.set(r.venue_id, v);
      if (r.pitch_id) v.pitches.push({ id: r.pitch_id, name: r.pitch_name, status: r.status, inUse: r.in_use });
    }
    return { venues: [...map.values()] };
  }

  private async ownedVenue(c: PoolClient, orgId: string, venueId: string) {
    const v = (await c.query('SELECT id,name,address,area,contact_phone,description FROM venues WHERE id=$1 AND organization_id=$2 FOR UPDATE', [venueId, orgId])).rows[0];
    if (!v) throw new AuthError('FORBIDDEN', 'Permission denied', 403);
    return v;
  }

  /** Owner-organizer edits the venue profile shown to teams and renters. */
  async updateVenue(identity: Identity, orgId: string, venueId: string, input: unknown, requestId: string) {
    await this.org(identity, orgId); uuid(venueId);
    const b = object(input, ['name', 'address', 'area', 'contactPhone', 'description', 'reason']);
    const reason = string(b.reason, 'reason', 3, 300).trim();
    const opt = (v: unknown, f: string, max: number) => v === undefined ? undefined : v === null ? null : (string(v, f, 0, max).trim() || null);
    const next: Row = { name: b.name === undefined ? undefined : string(b.name, 'name', 2, 120).trim(), address: opt(b.address, 'address', 300), area: opt(b.area, 'area', 120),
      contact_phone: opt(b.contactPhone, 'contactPhone', 30), description: opt(b.description, 'description', 1000) };
    const cols = Object.keys(next).filter(k => next[k] !== undefined);
    if (!cols.length) throw invalid('name', 'Nothing to change');
    return this.store.transaction(async c => {
      const before = await this.ownedVenue(c, orgId, venueId);
      if (next.name && (await c.query('SELECT 1 FROM venues WHERE organization_id=$1 AND lower(name)=lower($2) AND id<>$3', [orgId, next.name, venueId])).rowCount) throw new AuthError('DUPLICATE_NAME', 'Another venue already has this name', 409, { name: ['Tên sân đã tồn tại'] });
      await c.query(`UPDATE venues SET ${cols.map((k, i) => `${k}=$${i + 2}`).join(',')} WHERE id=$1`, [venueId, ...cols.map(k => next[k])]);
      const after = Object.fromEntries(cols.map(k => [k, next[k]])); const prev = Object.fromEntries(cols.map(k => [k, before[k]]));
      await this.permissions.audit(c, identity.userId, 'VENUE_UPDATED', 'venue', venueId, prev, after, reason, requestId);
      return { id: venueId, ...after };
    });
  }

  async addPitch(identity: Identity, orgId: string, venueId: string, input: unknown, requestId: string) {
    await this.org(identity, orgId); uuid(venueId);
    const b = object(input, ['name', 'reason']); const name = string(b.name, 'name', 1, 80).trim(); const reason = string(b.reason, 'reason', 3, 300).trim();
    return this.store.transaction(async c => {
      await this.ownedVenue(c, orgId, venueId);
      const n = (await c.query('SELECT count(*)::int AS n, bool_or(lower(name)=lower($2)) AS dup FROM pitches WHERE venue_id=$1', [venueId, name])).rows[0];
      if (n.dup) throw new AuthError('DUPLICATE_NAME', 'This venue already has a pitch with that name', 409, { name: ['Tên sân con đã tồn tại'] });
      if (n.n >= 20) throw invalid('name', 'Up to 20 pitches per venue');
      const pitch = (await c.query('INSERT INTO pitches(venue_id,name) VALUES($1,$2) RETURNING id,name,status', [venueId, name])).rows[0];
      await this.resourceId(c, 'PITCH', pitch.id);
      await this.permissions.audit(c, identity.userId, 'PITCH_CREATED', 'pitch', pitch.id, null, { venueId, name }, reason, requestId);
      return { ...pitch, inUse: false };
    });
  }

  /** PATCH pitch: status (ACTIVE/INACTIVE) and/or name. Inactive pitches are skipped by scheduling and booking. */
  async setPitchStatus(identity: Identity, orgId: string, pitchId: string, input: unknown, requestId: string) {
    await this.org(identity, orgId); uuid(pitchId);
    const b = object(input, ['status', 'name', 'reason']); const status = b.status;
    if (status !== undefined && status !== 'ACTIVE' && status !== 'INACTIVE') throw invalid('status', 'ACTIVE or INACTIVE');
    const name = b.name === undefined ? undefined : string(b.name, 'name', 1, 80).trim();
    if (status === undefined && name === undefined) throw invalid('status', 'Nothing to change');
    const reason = string(b.reason, 'reason', 3, 300).trim();
    return this.store.transaction(async c => {
      const pitch = (await c.query('SELECT p.id,p.status,p.name,p.venue_id FROM pitches p JOIN venues v ON v.id=p.venue_id WHERE p.id=$1 AND v.organization_id=$2 FOR UPDATE OF p', [pitchId, orgId])).rows[0];
      if (!pitch) throw new AuthError('FORBIDDEN', 'Permission denied', 403);
      if (name && (await c.query('SELECT 1 FROM pitches WHERE venue_id=$1 AND lower(name)=lower($2) AND id<>$3', [pitch.venue_id, name, pitchId])).rowCount) throw new AuthError('DUPLICATE_NAME', 'This venue already has a pitch with that name', 409, { name: ['Tên sân con đã tồn tại'] });
      const next = { status: status ?? pitch.status, name: name ?? pitch.name };
      await c.query('UPDATE pitches SET status=$2,name=$3 WHERE id=$1', [pitchId, next.status, next.name]);
      await this.permissions.audit(c, identity.userId, status !== undefined && status !== pitch.status ? 'PITCH_STATUS_CHANGED' : 'PITCH_UPDATED', 'pitch', pitchId, { status: pitch.status, name: pitch.name }, next, reason, requestId);
      return { id: pitchId, ...next };
    });
  }

  /** Deactivate / reactivate a whole venue = every pitch of it (history is kept). */
  async setVenueStatus(identity: Identity, orgId: string, venueId: string, input: unknown, requestId: string) {
    await this.org(identity, orgId); uuid(venueId);
    const b = object(input, ['status', 'reason']); const status = b.status;
    if (status !== 'ACTIVE' && status !== 'INACTIVE') throw invalid('status', 'ACTIVE or INACTIVE');
    const reason = string(b.reason, 'reason', 3, 300).trim();
    return this.store.transaction(async c => {
      await this.ownedVenue(c, orgId, venueId);
      const changed = (await c.query('UPDATE pitches SET status=$2 WHERE venue_id=$1 AND status<>$2 RETURNING id', [venueId, status])).rowCount;
      await this.permissions.audit(c, identity.userId, 'VENUE_STATUS_CHANGED', 'venue', venueId, null, { status, pitches: changed }, reason, requestId);
      return { id: venueId, status, pitches: changed };
    });
  }

  /** Hard delete only when nothing references the pitch/venue; otherwise 409 *_IN_USE and the UI offers deactivation. */
  private async dropPitch(c: PoolClient, pitchId: string) {
    await c.query('SAVEPOINT drop_pitch');
    try {
      await c.query('DELETE FROM resources WHERE pitch_id=$1', [pitchId]);
      await c.query('DELETE FROM pitches WHERE id=$1', [pitchId]);
      await c.query('RELEASE SAVEPOINT drop_pitch');
    } catch (e) {
      await c.query('ROLLBACK TO SAVEPOINT drop_pitch');
      if ((e as { code?: string }).code === '23503') throw new AuthError('PITCH_IN_USE', 'This pitch has schedule, booking or block history; deactivate it instead', 409);
      throw e;
    }
  }

  async deletePitch(identity: Identity, orgId: string, pitchId: string, input: unknown, requestId: string) {
    await this.org(identity, orgId); uuid(pitchId);
    const reason = string(object(input, ['reason']).reason, 'reason', 3, 300).trim();
    return this.store.transaction(async c => {
      const pitch = (await c.query('SELECT p.id,p.name,p.venue_id FROM pitches p JOIN venues v ON v.id=p.venue_id WHERE p.id=$1 AND v.organization_id=$2 FOR UPDATE OF p', [pitchId, orgId])).rows[0];
      if (!pitch) throw new AuthError('FORBIDDEN', 'Permission denied', 403);
      await this.dropPitch(c, pitchId);
      await this.permissions.audit(c, identity.userId, 'PITCH_DELETED', 'pitch', pitchId, { name: pitch.name, venueId: pitch.venue_id }, null, reason, requestId);
      return { id: pitchId, deleted: true };
    });
  }

  async deleteVenue(identity: Identity, orgId: string, venueId: string, input: unknown, requestId: string) {
    await this.org(identity, orgId); uuid(venueId);
    const reason = string(object(input, ['reason']).reason, 'reason', 3, 300).trim();
    return this.store.transaction(async c => {
      const v = await this.ownedVenue(c, orgId, venueId);
      const pitches = (await c.query('SELECT id FROM pitches WHERE venue_id=$1 FOR UPDATE', [venueId])).rows;
      try { for (const p of pitches) await this.dropPitch(c, p.id); }
      catch (e) { if (e instanceof AuthError && e.code === 'PITCH_IN_USE') throw new AuthError('VENUE_IN_USE', 'This venue has schedule, booking or block history; deactivate it instead', 409); throw e; }
      await c.query('SAVEPOINT drop_venue');
      try { await c.query('DELETE FROM venues WHERE id=$1', [venueId]); }
      catch (e) { if ((e as { code?: string }).code === '23503') throw new AuthError('VENUE_IN_USE', 'This venue has bookings, prices or staff; deactivate it instead', 409); throw e; }
      await this.permissions.audit(c, identity.userId, 'VENUE_DELETED', 'venue', venueId, { name: v.name, pitches: pitches.length }, null, reason, requestId);
      return { id: venueId, deleted: true };
    });
  }

  /** A block is a maintenance/busy interval. HARD blocks also reserve the resource so no assignment can ever overlap them (DB exclusion). */
  async createBlock(identity: Identity, orgId: string, input: unknown, requestId: string) {
    await this.org(identity, orgId);
    const b = object(input, ['kind', 'targetId', 'startsAt', 'endsAt', 'reason', 'hardness']);
    if (b.kind !== 'PITCH' && b.kind !== 'TEAM' && b.kind !== 'REFEREE') throw invalid('kind', 'PITCH, TEAM or REFEREE');
    const kind = b.kind; const targetId = uuid(b.targetId); const startsAt = instant(b.startsAt, 'startsAt'); const endsAt = instant(b.endsAt, 'endsAt');
    if (Date.parse(startsAt) >= Date.parse(endsAt)) throw invalid('endsAt', 'End must be after start');
    const hardness = b.hardness === undefined ? 'HARD' : b.hardness; if (hardness !== 'HARD' && hardness !== 'SOFT') throw invalid('hardness', 'HARD or SOFT');
    const reason = string(b.reason, 'reason', 3, 300).trim();
    return this.store.transaction(async c => {
      const owns = kind === 'PITCH' ? await c.query('SELECT 1 FROM pitches p JOIN venues v ON v.id=p.venue_id WHERE p.id=$1 AND v.organization_id=$2', [targetId, orgId])
        : kind === 'REFEREE' ? await c.query('SELECT 1 FROM referee_profiles WHERE id=$1 AND organization_id=$2', [targetId, orgId])
          : await c.query('SELECT 1 FROM season_teams st JOIN seasons s ON s.id=st.season_id WHERE st.team_id=$1 AND s.organization_id=$2 LIMIT 1', [targetId, orgId]);
      if (!owns.rowCount) throw new AuthError('FORBIDDEN', 'Permission denied', 403);
      const resource = await this.resourceId(c, kind, targetId);
      const block = (await c.query('INSERT INTO resource_blocks(resource_id,starts_at,ends_at,reason,hardness,created_by) VALUES($1,$2,$3,$4,$5,$6) RETURNING id', [resource, startsAt, endsAt, reason, hardness, identity.userId])).rows[0];
      if (hardness === 'HARD') {
        await c.query('SELECT expire_stale_booking_holds()'); // EX-03: a stale hold must not block maintenance
        try { await c.query('SAVEPOINT reserve'); await c.query('INSERT INTO resource_reservations(resource_id,block_id,starts_at,ends_at) VALUES($1,$2,$3,$4)', [resource, block.id, startsAt, endsAt]); }
        catch (e) { if ((e as { code?: string }).code === '23P01') throw new AuthError('RESOURCE_CONFLICT', 'The interval overlaps a published match, a customer booking or another blocked period of this resource', 409); throw e; }
      }
      await this.permissions.audit(c, identity.userId, 'RESOURCE_BLOCK_CREATED', 'resource_block', block.id, null, { kind, targetId, startsAt, endsAt, hardness }, reason, requestId);
      return { id: block.id, kind, targetId, startsAt, endsAt, hardness, reason };
    });
  }

  async cancelBlock(identity: Identity, orgId: string, blockId: string, input: unknown, requestId: string) {
    await this.org(identity, orgId); uuid(blockId);
    const reason = string(object(input, ['reason']).reason, 'reason', 3, 300).trim();
    return this.store.transaction(async c => {
      const block = (await c.query(`SELECT b.id,b.resource_id,b.cancelled_at FROM resource_blocks b JOIN resources r ON r.id=b.resource_id
        LEFT JOIN pitches p ON p.id=r.pitch_id LEFT JOIN venues v ON v.id=p.venue_id LEFT JOIN referee_profiles rp ON rp.id=r.referee_id
        WHERE b.id=$1 AND (v.organization_id=$2 OR rp.organization_id=$2 OR r.team_id IS NOT NULL) FOR UPDATE OF b`, [blockId, orgId])).rows[0];
      if (!block) throw new AuthError('FORBIDDEN', 'Permission denied', 403);
      if (block.cancelled_at) return { id: blockId, cancelled: true };
      await c.query('UPDATE resource_blocks SET cancelled_at=now() WHERE id=$1', [blockId]);
      await c.query('UPDATE resource_reservations SET active=false WHERE block_id=$1', [blockId]);
      await this.permissions.audit(c, identity.userId, 'RESOURCE_BLOCK_CANCELLED', 'resource_block', blockId, null, { cancelled: true }, reason, requestId);
      return { id: blockId, cancelled: true };
    });
  }

  async blocks(identity: Identity, orgId: string) {
    await this.org(identity, orgId, true);
    const rows = (await this.store.pool.query(`SELECT b.id,r.kind,COALESCE(r.pitch_id,r.team_id,r.referee_id) AS target_id,b.starts_at,b.ends_at,b.reason,b.hardness FROM resource_blocks b JOIN resources r ON r.id=b.resource_id
      LEFT JOIN pitches p ON p.id=r.pitch_id LEFT JOIN venues v ON v.id=p.venue_id LEFT JOIN referee_profiles rp ON rp.id=r.referee_id
      WHERE b.cancelled_at IS NULL AND (v.organization_id=$1 OR rp.organization_id=$1) ORDER BY b.starts_at`, [orgId])).rows;
    return { blocks: rows.map(r => ({ id: r.id, kind: r.kind, targetId: r.target_id, startsAt: r.starts_at, endsAt: r.ends_at, reason: r.reason, hardness: r.hardness })) };
  }

  /** Crew = named, existing users; each becomes an organisation referee. Unknown emails are reported, never auto-created. */
  async createRefereeTeam(identity: Identity, orgId: string, input: unknown, requestId: string) {
    await this.org(identity, orgId);
    const b = object(input, ['name', 'refereeEmails']);
    const name = string(b.name, 'name', 2, 80).trim();
    if (!Array.isArray(b.refereeEmails) || b.refereeEmails.length < 1 || b.refereeEmails.length > 6) throw invalid('refereeEmails', '1–6 referee emails required');
    const emails = [...new Set(b.refereeEmails.map(e => email(e)))];
    return this.store.transaction(async c => {
      const crewRows = [];
      for (const e of emails) {
        const user = (await c.query("SELECT id FROM users WHERE email_normalized=$1 AND status='ACTIVE'", [e])).rows[0];
        if (!user) throw new AuthError('REFEREE_NOT_FOUND', `No active account for ${e}`, 422, { refereeEmails: [`No active account for ${e}`] });
        let profile = (await c.query('SELECT id,organization_id FROM referee_profiles WHERE user_id=$1', [user.id])).rows[0];
        if (!profile) profile = (await c.query('INSERT INTO referee_profiles(user_id,organization_id) VALUES($1,$2) RETURNING id,organization_id', [user.id, orgId])).rows[0];
        else if (profile.organization_id && profile.organization_id !== orgId) throw new AuthError('REFEREE_IN_OTHER_ORGANIZATION', 'Referee already belongs to another organization', 409);
        else if (!profile.organization_id) await c.query('UPDATE referee_profiles SET organization_id=$2 WHERE id=$1', [profile.id, orgId]);
        crewRows.push(profile.id as string);
      }
      const team = (await c.query('INSERT INTO referee_teams(organization_id,name) VALUES($1,$2) RETURNING id', [orgId, name])).rows[0];
      for (const r of crewRows) await c.query('INSERT INTO referee_team_members(referee_team_id,referee_id,starts_at) VALUES($1,$2,now() - interval \'1 minute\')', [team.id, r]);
      await this.permissions.audit(c, identity.userId, 'REFEREE_TEAM_CREATED', 'referee_team', team.id, null, { name, members: crewRows.length }, 'Referee crew registered', requestId);
      return { id: team.id, name, members: crewRows.length };
    });
  }

  async refereeTeams(identity: Identity, orgId: string) {
    await this.org(identity, orgId, true);
    const rows = (await this.store.pool.query(`SELECT t.id,t.name,rp.id AS referee_id,u.display_name FROM referee_teams t LEFT JOIN referee_team_members m ON m.referee_team_id=t.id AND (m.ends_at IS NULL OR m.ends_at>now())
      LEFT JOIN referee_profiles rp ON rp.id=m.referee_id LEFT JOIN users u ON u.id=rp.user_id WHERE t.organization_id=$1 ORDER BY t.name,u.display_name`, [orgId])).rows;
    const map = new Map<string, Row>();
    for (const r of rows) { const t = map.get(r.id) ?? { id: r.id, name: r.name, members: [] }; map.set(r.id, t); if (r.referee_id) t.members.push({ id: r.referee_id, name: r.display_name }); }
    return { refereeTeams: [...map.values()] };
  }
}
