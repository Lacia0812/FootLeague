import { Injectable } from '@nestjs/common';
import { randomInt } from 'node:crypto';
import { PoolClient } from 'pg';
import { AuthStore } from '../auth/store';
import { Permissions } from '../auth/permissions';
import { Identity } from '../auth/sessions';
import { AuthError, object, string, uuid } from '../auth/input';
import { byeCount, CupPlan, EngineError, FixturePlan, Source, strategyFor } from './engine';

type Row = Record<string, any>; // eslint-disable-line @typescript-eslint/no-explicit-any -- pg rows are untyped
const conflict = (code: string, message: string) => new AuthError(code, message, 409);
const invalid = (field: string, message: string) => new AuthError('INVALID_INPUT', 'Check the highlighted fields', 422, { [field]: [message] });

@Injectable()
export class CompetitionService {
  constructor(private readonly store: AuthStore, private readonly permissions: Permissions) {}

  private params(input: unknown) {
    const b = object(input, ['seed', 'seeding', 'reason', 'noBye']);
    let seed: number;
    if (b.seed === undefined) seed = randomInt(0, 2 ** 32);
    else if (typeof b.seed === 'number' && Number.isInteger(b.seed) && b.seed >= 0 && b.seed <= 0xffffffff) seed = b.seed;
    else throw invalid('seed', 'Unsigned 32-bit integer required');
    let seeding: string[] | undefined;
    if (b.seeding !== undefined) {
      if (!Array.isArray(b.seeding) || b.seeding.length > 128) throw invalid('seeding', 'List of season team ids required');
      seeding = b.seeding.map(v => uuid(v));
    }
    let noBye: string[] | undefined;
    if (b.noBye !== undefined) {
      if (!Array.isArray(b.noBye) || b.noBye.length > 128) throw invalid('noBye', 'List of season team ids required');
      noBye = [...new Set(b.noBye.map(v => uuid(v)))].sort();
    }
    return { seed, seeding, noBye, reason: b.reason === undefined ? '' : string(b.reason, 'reason', 0, 500).trim() };
  }

  /** Loads the locked season context used by both preview and generation. */
  private async context(c: { query: PoolClient['query'] }, seasonId: string, lock = false) {
    const season = (await c.query(`SELECT id,format,status FROM seasons WHERE id=$1${lock ? ' FOR UPDATE' : ''}`, [seasonId])).rows[0];
    if (!season) throw new AuthError('FORBIDDEN', 'Permission denied', 403);
    if (season.status !== 'REGISTRATION_LOCKED') throw conflict('ROSTERS_NOT_LOCKED', 'Fixtures are generated from locked rosters after registration is closed');
    const rule = (await c.query('SELECT id,rules_json,locked_at FROM rule_versions WHERE season_id=$1 ORDER BY version_no DESC LIMIT 1', [seasonId])).rows[0];
    if (!rule?.locked_at) throw conflict('RULES_NOT_LOCKED', 'Rules must be locked before generating fixtures');
    const teams = (await c.query("SELECT id,snapshot->>'name' AS name FROM season_teams WHERE season_id=$1 AND locked_at IS NOT NULL ORDER BY id", [seasonId])).rows;
    const rules = rule.rules_json ?? {};
    const min = rules.teamCount?.min ?? 3; const max = rules.teamCount?.max ?? 128;
    if (teams.length < min || teams.length > max) throw new AuthError('TEAM_COUNT_OUT_OF_RANGE', `Season needs ${min}–${max} approved teams, has ${teams.length}`, 422);
    return { season, rule, teams, doubleRound: rules.league?.doubleRound !== false, groups: rules.groups as { count: number; advancePerGroup: number } | undefined, thirdPlace: rules.knockout?.thirdPlace === true };
  }

  private plan(ctx: Awaited<ReturnType<CompetitionService['context']>>, p: { seed: number; seeding?: string[]; noBye?: string[] }): FixturePlan | CupPlan {
    if (p.noBye?.length) {
      if (ctx.season.format !== 'KNOCKOUT') throw invalid('noBye', 'Only knockout draws have first-round byes');
      const known = new Set(ctx.teams.map((t: Row) => t.id as string));
      if (p.noBye.some(id => !known.has(id))) throw invalid('noBye', 'Unknown team for this season');
    }
    try {
      const strategy = strategyFor(ctx.season.format);
      const input = { format: ctx.season.format, teams: ctx.teams.map((t: Row) => t.id as string), seed: p.seed, seeding: p.seeding, noBye: p.noBye, doubleRound: ctx.doubleRound, groups: ctx.groups, thirdPlace: ctx.thirdPlace };
      const errors = strategy.validateRules(input);
      if (errors.length) throw new AuthError('INVALID_INPUT', errors.join('; '), 422);
      return strategy.generateFixtures(input);
    } catch (e) {
      if (e instanceof EngineError) throw new AuthError(e.code, e.message, e.code === 'FORMAT_NOT_IMPLEMENTED' ? 501 : 422);
      throw e;
    }
  }

  private presentLeague(plan: FixturePlan, names: Map<string, string>) {
    const name = (id: string) => ({ id, name: names.get(id) ?? '' });
    const rounds = Array.from({ length: plan.rounds }, (_, i) => i + 1).map(round => ({
      round, leg: round <= plan.rounds / (plan.fixtures.some(f => f.leg === 2) ? 2 : 1) ? 1 : 2,
      matches: plan.fixtures.filter(f => f.round === round).map(f => ({ home: name(f.home), away: name(f.away) })),
      rest: plan.rests.filter(r => r.round === round).map(r => name(r.team)),
    }));
    return { seed: plan.seed, algorithm: plan.algorithm, checksum: plan.checksum, matches: plan.summary.matches, rounds: plan.rounds, rounds_detail: rounds,
      perTeam: plan.order.map(id => ({ ...name(id), ...plan.summary.perTeam[id] })) };
  }

  private async stage(c: PoolClient, seasonId: string, ruleId: string, kind: string, position: number) {
    const found = (await c.query('SELECT id FROM stages WHERE season_id=$1 AND position=$2', [seasonId, position])).rows[0];
    if (found) return found as { id: string };
    return (await c.query('INSERT INTO stages(season_id,rule_version_id,name,kind,position) VALUES($1,$2,$3,$4,$5) RETURNING id',
      [seasonId, ruleId, kind === 'LEAGUE' ? 'League' : kind === 'GROUP' ? 'Group stage' : 'Knockout', kind, position])).rows[0] as { id: string };
  }

  private async persistLeague(c: PoolClient, seasonId: string, stage: string, drawId: string, plan: FixturePlan) {
    for (const f of plan.fixtures) {
      const match = (await c.query("INSERT INTO matches(season_id,stage_id,round_no,status,draw_id,leg) VALUES($1,$2,$3,'DRAFT',$4,$5) RETURNING id", [seasonId, stage, f.round, drawId, f.leg])).rows[0];
      await c.query("UPDATE match_slots SET resolved_team_id=$2,source_kind='TEAM' WHERE match_id=$1 AND side='HOME'", [match.id, f.home]);
      await c.query("UPDATE match_slots SET resolved_team_id=$2,source_kind='TEAM' WHERE match_id=$1 AND side='AWAY'", [match.id, f.away]);
    }
  }

  /** Writes groups, members, matches, slot sources and bracket edges. Slots hold sources, never names (BR-11). */
  private async persistCup(c: PoolClient, seasonId: string, ruleId: string, firstStage: string, drawId: string, plan: CupPlan) {
    const knockoutStage = plan.format === 'GROUP_KNOCKOUT' ? (await this.stage(c, seasonId, ruleId, 'KNOCKOUT', 2)).id : firstStage;
    const groupIds = new Map<string, string>();
    for (const g of plan.groups) {
      const row = (await c.query('INSERT INTO groups(stage_id,season_id,name) VALUES($1,$2,$3) RETURNING id', [firstStage, seasonId, g.name])).rows[0];
      groupIds.set(g.name, row.id);
      for (const team of g.teams) await c.query('INSERT INTO group_members(group_id,stage_id,season_id,season_team_id) VALUES($1,$2,$3,$4)', [row.id, firstStage, seasonId, team]);
    }
    const ids = new Map<string, string>();
    for (const m of plan.matches) {
      const stage = m.stage === 'GROUP' ? firstStage : knockoutStage;
      const row = (await c.query("INSERT INTO matches(season_id,stage_id,group_id,round_no,status,draw_id,leg,label) VALUES($1,$2,$3,$4,'DRAFT',$5,1,$6) RETURNING id",
        [seasonId, stage, m.group ? groupIds.get(m.group) : null, m.round, drawId, m.label])).rows[0];
      ids.set(m.key, row.id);
      for (const [side, src] of [['HOME', m.home], ['AWAY', m.away]] as const) {
        if (src.kind === 'TEAM') await c.query("UPDATE match_slots SET resolved_team_id=$3,source_kind='TEAM' WHERE match_id=$1 AND side=$2", [row.id, side, src.team]);
        else if (src.kind === 'GROUP_RANK') {
          await c.query("UPDATE match_slots SET source_kind='GROUP_RANK',source_group_id=$3,source_rank=$4 WHERE match_id=$1 AND side=$2", [row.id, side, groupIds.get(src.group), src.rank]);
          await c.query('INSERT INTO bracket_edges(season_id,source_group_id,source_rank,target_match_id,target_slot) VALUES($1,$2,$3,$4,$5)', [seasonId, groupIds.get(src.group), src.rank, row.id, side]);
        } else {
          const from = ids.get(src.match)!;
          await c.query('UPDATE match_slots SET source_kind=$3,source_match_id=$4 WHERE match_id=$1 AND side=$2', [row.id, side, src.kind, from]);
          await c.query('INSERT INTO bracket_edges(season_id,source_match_id,target_match_id,target_slot,outcome) VALUES($1,$2,$3,$4,$5)', [seasonId, from, row.id, side, src.kind]);
        }
      }
    }
  }

  private side(source: Source, names: Map<string, string>) {
    if (source.kind === 'TEAM') return { id: source.team, name: names.get(source.team) ?? '' };
    if (source.kind === 'GROUP_RANK') return { source: `${source.group}${source.rank}`, name: `Hạng ${source.rank} bảng ${source.group}` };
    return { source: `${source.kind}:${source.match}`, name: source.kind === 'WINNER' ? `Thắng ${source.match}` : `Thua ${source.match}` };
  }

  private presentCup(plan: CupPlan, names: Map<string, string>) {
    const name = (id: string) => ({ id, name: names.get(id) ?? '' });
    const rounds = Array.from({ length: plan.rounds }, (_, i) => i + 1).map(round => ({
      round, stage: round <= plan.groupRounds ? 'GROUP' : 'KNOCKOUT',
      matches: plan.matches.filter(m => m.round === round).map(m => ({ key: m.key, label: m.label, group: m.group ?? null, home: this.side(m.home, names), away: this.side(m.away, names) })),
    }));
    return { seed: plan.seed, algorithm: plan.algorithm, format: plan.format, checksum: plan.checksum, matches: plan.summary.matches, rounds: plan.rounds, rounds_detail: rounds,
      groups: plan.groups.map(g => ({ name: g.name, teams: g.teams.map(name) })), byes: plan.byes.map(b => ({ ...name(b.team), seed: b.seed, entersRound: b.entersRound })),
      mapping: plan.mapping, thirdPlace: plan.thirdPlace, summary: plan.summary };
  }

  private present(plan: FixturePlan | CupPlan, names: Map<string, string>) {
    return 'fixtures' in plan ? this.presentLeague(plan, names) : this.presentCup(plan, names);
  }

  /** P21.K1: what the draw page needs before previewing: format, approved teams and the number of first-round byes. */
  async options(identity: Identity, seasonId: string) {
    uuid(seasonId); await this.permissions.authorizeView(identity, 'SEASON', seasonId, 'ORGANIZER');
    const ctx = await this.context(this.store.pool, seasonId);
    return { format: ctx.season.format, teams: ctx.teams.map((t: Row) => ({ id: t.id, name: t.name })).sort((a: Row, b: Row) => String(a.name).localeCompare(String(b.name), 'vi')),
      byes: ctx.season.format === 'KNOCKOUT' ? byeCount(ctx.teams.length) : 0 };
  }

  async preview(identity: Identity, seasonId: string, input: unknown) {
    uuid(seasonId); await this.permissions.authorize(identity, 'SEASON', seasonId, 'ORGANIZER');
    const p = this.params(input); const ctx = await this.context(this.store.pool, seasonId);
    const plan = this.plan(ctx, p);
    return { preview: true, ...this.present(plan, new Map(ctx.teams.map((t: Row) => [t.id, t.name]))) };
  }

  async generate(identity: Identity, seasonId: string, input: unknown, requestId: string) {
    uuid(seasonId); await this.permissions.authorize(identity, 'SEASON', seasonId, 'ORGANIZER');
    const p = this.params(input);
    return this.store.transaction(async c => {
      await c.query("SELECT pg_advisory_xact_lock(hashtextextended('season-roster:'||$1,0))", [seasonId]);
      const ctx = await this.context(c, seasonId, true);
      const plan = this.plan(ctx, p);
      const names = new Map<string, string>(ctx.teams.map((t: Row) => [t.id as string, t.name as string]));
      const active = (await c.query("SELECT * FROM competition_draws WHERE season_id=$1 AND status='ACTIVE' FOR UPDATE", [seasonId])).rows[0];
      if (active?.checksum === plan.checksum) return { unchanged: true, drawId: active.id, ...this.present(plan, names) }; // same seed and rosters: nothing to rewrite
      if (active) {
        const used = (await c.query("SELECT 1 FROM matches WHERE draw_id=$1 AND status<>'DRAFT' LIMIT 1", [active.id])).rowCount
          || (await c.query('SELECT 1 FROM schedule_assignments a JOIN matches m ON m.id=a.match_id WHERE m.draw_id=$1 LIMIT 1', [active.id])).rowCount;
        if (used) throw conflict('FIXTURES_IN_USE', 'The draw already has scheduled or played matches and cannot be regenerated');
        const old = (await c.query('SELECT id FROM matches WHERE draw_id=$1', [active.id])).rows.map(r => r.id);
        await c.query('DELETE FROM bracket_edges WHERE target_match_id=ANY($1::uuid[]) OR source_match_id=ANY($1::uuid[])', [old]);
        await c.query('DELETE FROM match_slots WHERE match_id=ANY($1::uuid[])', [old]);
        await c.query('DELETE FROM matches WHERE draw_id=$1', [active.id]);
        await c.query('DELETE FROM group_members WHERE season_id=$1', [seasonId]);
        await c.query('DELETE FROM groups WHERE season_id=$1', [seasonId]);
        await c.query("UPDATE competition_draws SET status='SUPERSEDED',superseded_at=now() WHERE id=$1", [active.id]);
      }
      const stage = (await this.stage(c, seasonId, ctx.rule.id, 'fixtures' in plan ? 'LEAGUE' : ctx.season.format === 'GROUP_KNOCKOUT' ? 'GROUP' : 'KNOCKOUT', 1)).id;
      const rests = 'fixtures' in plan ? plan.rests : [];
      const draw = (await c.query(`INSERT INTO competition_draws(season_id,stage_id,seed,algorithm,checksum,team_order,rests,summary,seeding_used,created_by,plan)
        VALUES($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11) RETURNING id`, [seasonId, stage, plan.seed, plan.algorithm, plan.checksum, JSON.stringify(plan.order), JSON.stringify(rests),
        JSON.stringify(plan.summary), !!p.seeding, identity.userId, JSON.stringify({ ...plan, noBye: p.noBye ?? [] })])).rows[0];
      if ('fixtures' in plan) await this.persistLeague(c, seasonId, stage, draw.id, plan);
      else await this.persistCup(c, seasonId, ctx.rule.id, stage, draw.id, plan);
      await this.permissions.audit(c, identity.userId, active ? 'DRAW_REGENERATED' : 'DRAW_GENERATED', 'season', seasonId, active ? { drawId: active.id, checksum: active.checksum } : null,
        { drawId: draw.id, seed: plan.seed, checksum: plan.checksum, matches: plan.summary.matches, ...(p.noBye?.length ? { noBye: p.noBye } : {}) }, p.reason || 'Draft fixtures generated', requestId);
      return { unchanged: false, drawId: draw.id, ...this.present(plan, names) };
    });
  }

  async active(identity: Identity, seasonId: string) {
    uuid(seasonId); await this.permissions.authorizeView(identity, 'SEASON', seasonId, 'ORGANIZER');
    const draw = (await this.store.pool.query("SELECT id,seed,algorithm,checksum,created_at,seeding_used,plan FROM competition_draws WHERE season_id=$1 AND status='ACTIVE'", [seasonId])).rows[0];
    if (!draw) throw new AuthError('NOT_FOUND', 'No draft fixtures yet', 404);
    const rows = (await this.store.pool.query(`SELECT m.id,m.round_no,m.leg,m.status,m.label,g.name AS group_name,
      h.source_kind AS hk,h.resolved_team_id AS home_id,ht.snapshot->>'name' AS home_name,hg.name AS hgn,h.source_rank AS hr,hm.label AS hml,
      a.source_kind AS ak,a.resolved_team_id AS away_id,at.snapshot->>'name' AS away_name,ag.name AS agn,a.source_rank AS ar,am.label AS aml
      FROM matches m LEFT JOIN groups g ON g.id=m.group_id
      JOIN match_slots h ON h.match_id=m.id AND h.side='HOME' JOIN match_slots a ON a.match_id=m.id AND a.side='AWAY'
      LEFT JOIN season_teams ht ON ht.id=h.resolved_team_id LEFT JOIN season_teams at ON at.id=a.resolved_team_id
      LEFT JOIN groups hg ON hg.id=h.source_group_id LEFT JOIN groups ag ON ag.id=a.source_group_id
      LEFT JOIN matches hm ON hm.id=h.source_match_id LEFT JOIN matches am ON am.id=a.source_match_id
      WHERE m.draw_id=$1 ORDER BY m.round_no,g.name NULLS LAST,m.label,home_name`, [draw.id])).rows;
    const side = (kind: string, id: string | null, name: string | null, group: string | null, rank: number | null, from: string | null) =>
      kind === 'TEAM' ? { id, name } : kind === 'GROUP_RANK' ? { source: `${group}${rank}`, name: `Hạng ${rank} bảng ${group}` } : { source: kind, name: `${kind === 'WINNER' ? 'Thắng' : 'Thua'} ${from}` };
    const plan = draw.plan as (CupPlan & { noBye?: string[] }) | null; const names = new Map<string, string>();
    // All season teams (not only those in stored matches): a team with a bye has no first-round match row.
    for (const t of (await this.store.pool.query("SELECT id,snapshot->>'name' AS name FROM season_teams WHERE season_id=$1", [seasonId])).rows) names.set(t.id, t.name);
    return { drawId: draw.id, seed: Number(draw.seed), checksum: draw.checksum, createdAt: draw.created_at, matches: rows.length, format: plan && 'format' in plan ? plan.format : 'LEAGUE', noBye: plan?.noBye ?? [],
      groups: plan && 'groups' in plan ? plan.groups.map(g => ({ name: g.name, teams: g.teams.map(id => ({ id, name: names.get(id) ?? '' })) })) : [],
      byes: plan && 'byes' in plan ? plan.byes.map(b => ({ id: b.team, name: names.get(b.team) ?? '', seed: b.seed, entersRound: b.entersRound })) : [],
      fixtures: rows.map(r => ({ id: r.id, round: r.round_no, leg: r.leg, status: r.status, label: r.label, group: r.group_name,
        home: side(r.hk, r.home_id, r.home_name, r.hgn, r.hr, r.hml), away: side(r.ak, r.away_id, r.away_name, r.agn, r.ar, r.aml) })) };
  }
}
