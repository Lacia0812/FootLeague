import { Injectable } from '@nestjs/common';
import { createHash } from 'node:crypto';
import { PoolClient } from 'pg';
import { AuthStore } from '../auth/store';
import { Permissions } from '../auth/permissions';
import { Identity } from '../auth/sessions';
import { AuthError, object, uuid } from '../auth/input';
import { fold } from '../seasons/rules';
import { conflict } from './teams.service';
import { checkFile, Issue, issue, ParsedRow, parseRoster, RowFields } from './roster-csv';

type Row = Record<string, any>; // eslint-disable-line @typescript-eslint/no-explicit-any -- pg rows are untyped
const denied = () => new AuthError('FORBIDDEN', 'Permission denied', 403);
const MODES = ['ALL_OR_NOTHING', 'VALID_ONLY'];

export interface EvaluatedRow { line: number; status: 'VALID' | 'INVALID'; action: 'CREATE' | 'REUSE' | null; playerId: string | null; values: RowFields; errors: Issue[]; warnings: Issue[] }

/** FR-11: preview → commit. Roles: only the manager of the registration's team (the same rule as saving a draft roster). */
@Injectable()
export class RosterImportService {
  constructor(private readonly store: AuthStore, private readonly permissions: Permissions) {}

  private async loadRegistration(c: { query: PoolClient['query'] }, id: string, lock = false): Promise<Row> {
    const r = (await c.query(`SELECT r.*,s.status AS season_status FROM registrations r JOIN seasons s ON s.id=r.season_id WHERE r.id=$1${lock ? ' FOR UPDATE OF r' : ''}`, [id])).rows[0];
    if (!r) throw denied(); // unknown id is indistinguishable from forbidden
    return r;
  }
  private assertEditable(reg: Row) {
    if (!['DRAFT', 'NEEDS_UPDATE'].includes(reg.status) || reg.locked_at) throw conflict('REGISTRATION_LOCKED', 'Only a draft or returned registration can be edited');
    if (reg.season_status !== 'REGISTRATION_OPEN') throw conflict('REGISTRATION_CLOSED', 'Registration is not open for this season');
  }

  /** Applies roster/season rules to syntactically parsed rows. Runs at preview and again, under locks, at commit. */
  async evaluate(c: { query: PoolClient['query'] }, reg: Row, parsed: ParsedRow[]): Promise<EvaluatedRow[]> {
    const rules = (await c.query('SELECT rules_json FROM rule_versions WHERE season_id=$1 ORDER BY version_no DESC LIMIT 1', [reg.season_id])).rows[0]?.rules_json ?? {};
    const rosterMax = Math.min(60, Number(rules.roster?.max) || 60);
    const members = (await c.query(`SELECT p.id,p.search_name,to_char(v.birth_date,'YYYY-MM-DD') AS birth FROM team_memberships m JOIN players p ON p.id=m.player_id
      LEFT JOIN player_private_profiles v ON v.player_id=p.id WHERE m.team_id=$1 AND m.ends_at IS NULL`, [reg.team_id])).rows;
    const season = (await c.query(`SELECT sp.player_id,p.search_name,to_char(v.birth_date,'YYYY-MM-DD') AS birth FROM season_players sp JOIN players p ON p.id=sp.player_id
      LEFT JOIN player_private_profiles v ON v.player_id=p.id WHERE sp.season_id=$1`, [reg.season_id])).rows;
    const draft = (Array.isArray(reg.draft_roster) ? reg.draft_roster : []) as { playerId: string; shirtNo: number }[];
    const draftPlayers = new Set(draft.map(d => d.playerId)); const draftShirts = new Set(draft.map(d => d.shirtNo));
    const byIdentity = new Map(members.filter(m => m.birth).map(m => [`${m.search_name}|${m.birth}`, m.id as string]));
    const memberNames = new Set(members.map(m => m.search_name as string));
    const seasonPlayers = new Set(season.map(s => s.player_id as string));
    const seasonIdentity = new Set(season.filter(s => s.birth).map(s => `${s.search_name}|${s.birth}`));
    const seenShirts = new Map<number, number>(); const seenPlayers = new Map<string, number>(); const seenNames = new Map<string, number>();
    let rosterSize = draft.length; let memberCount = members.length;

    return parsed.map(p => {
      const errors = [...p.errors]; const warnings = [...p.warnings]; const v = p.values;
      let action: EvaluatedRow['action'] = null; let playerId: string | null = null;
      if (!errors.length && v.displayName && v.shirtNo !== null) {
        const key = fold(v.displayName); const identity = v.birthDate ? `${key}|${v.birthDate}` : null;
        if (seenShirts.has(v.shirtNo)) errors.push({ ...issue('DUPLICATE_SHIRT_IN_FILE', 'shirtNo'), message: `${issue('DUPLICATE_SHIRT_IN_FILE').message} (line ${seenShirts.get(v.shirtNo)})` });
        else if (draftShirts.has(v.shirtNo)) errors.push(issue('SHIRT_TAKEN_IN_ROSTER', 'shirtNo'));
        if (identity && seenPlayers.has(identity)) errors.push(issue('DUPLICATE_PLAYER_IN_FILE', 'displayName'));
        const existing = identity ? byIdentity.get(identity) ?? null : null;
        if (existing) {
          action = 'REUSE'; playerId = existing;
          if (draftPlayers.has(existing)) errors.push(issue('ALREADY_IN_ROSTER', 'displayName'));
          if (seasonPlayers.has(existing)) errors.push(issue('PLAYER_ALREADY_IN_SEASON', 'displayName'));
        } else {
          action = 'CREATE';
          if (identity && seasonIdentity.has(identity)) warnings.push(issue('SEASON_DUPLICATE_SUSPECT', 'displayName'));
          if (!identity && memberNames.has(key)) warnings.push(issue('NAME_EXISTS_IN_TEAM', 'displayName'));
          if (!identity && seenNames.has(key)) warnings.push(issue('NAME_REPEATED_IN_FILE', 'displayName'));
        }
        if (!errors.length) {
          if (rosterSize + 1 > rosterMax) errors.push(issue('ROSTER_FULL', 'row'));
          else if (action === 'CREATE' && memberCount + 1 > 60) errors.push(issue('TEAM_LIMIT', 'row'));
        }
        if (!errors.length) { // only valid rows claim shirts/identities/capacity
          seenShirts.set(v.shirtNo, p.line); if (identity) seenPlayers.set(identity, p.line); else seenNames.set(key, p.line);
          rosterSize++; if (action === 'CREATE') memberCount++;
        }
      }
      return { line: p.line, status: errors.length ? 'INVALID' : 'VALID', action: errors.length ? null : action, playerId: errors.length ? null : playerId, values: v, errors, warnings };
    });
  }

  private summary(rows: EvaluatedRow[]) {
    return { total: rows.length, valid: rows.filter(r => r.status === 'VALID').length, invalid: rows.filter(r => r.status === 'INVALID').length, warnings: rows.reduce((n, r) => n + r.warnings.length, 0),
      create: rows.filter(r => r.action === 'CREATE').length, reuse: rows.filter(r => r.action === 'REUSE').length };
  }

  async preview(identity: Identity, registrationId: string, input: unknown) {
    uuid(registrationId); const b = object(input, ['csv', 'fileName', 'contentType']);
    const reg0 = await this.loadRegistration(this.store.pool, registrationId);
    await this.permissions.authorize(identity, 'TEAM', reg0.team_id, 'TEAM_MANAGER'); await this.permissions.assertSeasonOpen(reg0.season_id);
    const text = checkFile(b.csv, b.fileName, b.contentType);
    const { delimiter, rows: parsed } = parseRoster(text);
    const hash = createHash('sha256').update(text, 'utf8').digest('hex');
    return this.store.transaction(async c => {
      const reg = await this.loadRegistration(c, registrationId, true); this.assertEditable(reg);
      const recent = (await c.query("SELECT count(*)::int AS n FROM roster_import_batches WHERE registration_id=$1 AND created_at>now()-interval '1 hour'", [registrationId])).rows[0].n;
      if (recent >= 50) throw new AuthError('IMPORT_RATE_LIMITED', 'Too many import previews for this registration; try again later', 429);
      const rows = await this.evaluate(c, reg, parsed); const summary = this.summary(rows);
      const batch = (await c.query('INSERT INTO roster_import_batches(registration_id,team_id,created_by,content_hash,file_name,delimiter,registration_version,rows,summary) VALUES($1,$2,$3,$4,$5,$6,$7,$8,$9) RETURNING id',
        [registrationId, reg.team_id, identity.userId, hash, typeof b.fileName === 'string' ? b.fileName.trim().slice(0, 200) : null, delimiter, reg.version, JSON.stringify(parsed), JSON.stringify(summary)])).rows[0];
      return { batchId: batch.id, registrationId, registrationVersion: reg.version, contentHash: hash, delimiter, summary, rows };
    });
  }

  async commit(identity: Identity, registrationId: string, batchId: string, input: unknown, requestId: string) {
    uuid(registrationId); uuid(batchId); const b = object(input, ['mode']);
    if (typeof b.mode !== 'string' || !MODES.includes(b.mode)) throw new AuthError('INVALID_INPUT', 'Check the highlighted fields', 422, { mode: ['ALL_OR_NOTHING or VALID_ONLY'] });
    const mode = b.mode as 'ALL_OR_NOTHING' | 'VALID_ONLY';
    const reg0 = await this.loadRegistration(this.store.pool, registrationId);
    await this.permissions.authorize(identity, 'TEAM', reg0.team_id, 'TEAM_MANAGER'); await this.permissions.assertSeasonOpen(reg0.season_id);
    return this.store.transaction(async c => {
      const batch = (await c.query('SELECT * FROM roster_import_batches WHERE id=$1 AND registration_id=$2 FOR UPDATE', [batchId, registrationId])).rows[0];
      if (!batch) throw denied();
      if (batch.status === 'COMMITTED') { // idempotent replay: same stored outcome, nothing written again
        if (batch.mode !== mode) throw conflict('IMPORT_ALREADY_COMMITTED', `This batch was already committed with mode ${batch.mode}`);
        return { ...batch.result, replayed: true };
      }
      await c.query('SELECT 1 FROM teams WHERE id=$1 FOR UPDATE', [reg0.team_id]);
      const reg = await this.loadRegistration(c, registrationId, true); this.assertEditable(reg);
      if (reg.version !== batch.registration_version) throw conflict('ROSTER_STALE', 'The draft roster changed after the preview; preview the file again');
      const rows = await this.evaluate(c, reg, batch.rows as ParsedRow[]);
      const invalid = rows.filter(r => r.status === 'INVALID'); const valid = rows.filter(r => r.status === 'VALID');
      if (mode === 'ALL_OR_NOTHING' && invalid.length) {
        throw new AuthError('IMPORT_HAS_INVALID_ROWS', 'Some rows are invalid; nothing was imported', 422,
          Object.fromEntries(invalid.map(r => [`rows.${r.line}`, r.errors.map(e => `${e.code}: ${e.message}`)])), { rows: invalid });
      }
      if (!valid.length) throw new AuthError('NO_VALID_ROWS', 'The file has no valid rows to import', 422, { csv: ['No valid rows'] }, { rows: invalid });
      const roster = [...(Array.isArray(reg.draft_roster) ? reg.draft_roster : [])] as { playerId: string; shirtNo: number; position: string | null }[];
      let created = 0; let reused = 0;
      for (const r of valid) {
        let playerId = r.playerId;
        if (r.action === 'CREATE') {
          const player = (await c.query('INSERT INTO players(display_name,search_name,position) VALUES($1,$2,$3) RETURNING id', [r.values.displayName, fold(r.values.displayName!), r.values.position])).rows[0];
          await c.query('INSERT INTO player_private_profiles(player_id,birth_date) VALUES($1,$2)', [player.id, r.values.birthDate]);
          await c.query('INSERT INTO team_memberships(team_id,player_id,starts_at) VALUES($1,$2,now())', [reg.team_id, player.id]);
          playerId = player.id; created++;
        } else reused++;
        roster.push({ playerId: playerId!, shirtNo: r.values.shirtNo!, position: r.values.position });
      }
      const updated = (await c.query('UPDATE registrations SET draft_roster=$2 WHERE id=$1 RETURNING version', [registrationId, JSON.stringify(roster)])).rows[0];
      const result = { batchId, mode, committed: true, replayed: false, written: valid.length, skipped: invalid.length, createdPlayers: created, reusedPlayers: reused,
        rosterSize: roster.length, registrationVersion: updated.version, skippedRows: invalid.map(r => ({ line: r.line, errors: r.errors })), warnings: valid.filter(r => r.warnings.length).map(r => ({ line: r.line, warnings: r.warnings })) };
      await c.query("UPDATE roster_import_batches SET status='COMMITTED',mode=$2,result=$3,committed_at=now() WHERE id=$1", [batchId, mode, JSON.stringify(result)]);
      await this.permissions.audit(c, identity.userId, 'ROSTER_IMPORT_COMMITTED', 'registration', registrationId, { players: (reg.draft_roster ?? []).length }, { batchId, mode, written: valid.length, skipped: invalid.length, created, reused, contentHash: batch.content_hash }, 'Roster imported from CSV', requestId);
      return result;
    });
  }
}
