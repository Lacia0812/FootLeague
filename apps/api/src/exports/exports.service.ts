import { Injectable } from '@nestjs/common';
import { PoolClient } from 'pg';
import { AuthStore } from '../auth/store';
import { Permissions } from '../auth/permissions';
import { Identity } from '../auth/sessions';
import { AuthError, string, uuid } from '../auth/input';
import { MatchesService } from '../matches/matches.service';
import { Cell, ExportDoc, renderCsv, renderPdf } from './render';

type Row = Record<string, any>; // eslint-disable-line @typescript-eslint/no-explicit-any -- pg rows are untyped
export type ExportFormat = 'csv' | 'pdf';
export interface ExportFile { filename: string; contentType: string; body: Buffer; scope: 'PUBLIC' | 'PRIVATE' }
const MAX_ROWS = 5000;
const notFound = () => new AuthError('NOT_FOUND', 'Not found', 404);
const EVENT_VI: Record<string, string> = { GOAL: 'Bàn thắng', OWN_GOAL: 'Phản lưới', ASSIST: 'Kiến tạo', YELLOW_CARD: 'Thẻ vàng', RED_CARD: 'Thẻ đỏ', SUBSTITUTION: 'Thay người' };
const PERIOD_VI: Record<string, string> = { FIRST_HALF: 'Hiệp 1', SECOND_HALF: 'Hiệp 2', EXTRA_TIME_1: 'Hiệp phụ 1', EXTRA_TIME_2: 'Hiệp phụ 2' };
const REG_VI: Record<string, string> = { DRAFT: 'Nháp', SUBMITTED: 'Đã nộp', NEEDS_UPDATE: 'Cần bổ sung', APPROVED: 'Đã duyệt', REJECTED: 'Từ chối', WITHDRAWN: 'Đã rút' };

/** FR-33: schedule / team list / match report as CSV or PDF. Public routes serve official published data only; private routes need the season ORGANIZER role. */
@Injectable()
export class ExportsService {
  constructor(private readonly store: AuthStore, private readonly permissions: Permissions, private readonly matches: MatchesService) {}

  static format(value: unknown): ExportFormat {
    if (value === undefined || value === null || value === '') return 'csv';
    if (value === 'csv' || value === 'pdf') return value;
    throw new AuthError('INVALID_INPUT', 'Check the highlighted fields', 422, { format: ['csv or pdf'] });
  }

  private stamp() {
    const now = new Date();
    return { iso: now.toISOString(), day: now.toISOString().slice(0, 10).replace(/-/g, ''), local: new Intl.DateTimeFormat('vi-VN', { dateStyle: 'short', timeStyle: 'medium', timeZone: 'Asia/Ho_Chi_Minh' }).format(now) + ' (GMT+7)' };
  }
  private header(season: Row, scope: 'PUBLIC' | 'PRIVATE', version: string, status: string): ExportDoc['meta'] {
    const t = this.stamp();
    return [['Mùa giải', season.name], ['Thời điểm xuất', `${t.local} / ${t.iso}`], ['Phiên bản dữ liệu', version], ['Trạng thái dữ liệu', status], ['Phạm vi', scope === 'PUBLIC' ? 'Công khai' : 'Riêng tư (chỉ Ban tổ chức)']];
  }
  private async finish(doc: ExportDoc, format: ExportFormat, season: Row, kind: string, scope: ExportFile['scope']): Promise<ExportFile> {
    const slug = String(season.slug ?? 'season').replace(/[^a-z0-9-]/gi, '').slice(0, 60) || 'season';
    const filename = `footleague-${slug}-${kind}-${this.stamp().day}.${format}`;
    return { filename, contentType: format === 'csv' ? 'text/csv; charset=utf-8' : 'application/pdf', body: format === 'csv' ? renderCsv(doc) : await renderPdf(doc), scope };
  }
  private async privateSeason(identity: Identity, seasonId: string): Promise<Row> {
    uuid(seasonId); await this.permissions.authorizeView(identity, 'SEASON', seasonId, 'ORGANIZER');
    const season = (await this.store.pool.query('SELECT id,name,slug,timezone,published_revision,published_schedule_id,status FROM seasons WHERE id=$1', [seasonId])).rows[0];
    if (!season) throw notFound();
    return season;
  }
  private async publicSeason(slug: string): Promise<Row> {
    const season = (await this.store.pool.query('SELECT id,name,slug,timezone,published_revision,published_schedule_id,status FROM seasons WHERE slug=$1 AND is_public', [string(slug, 'slug', 3, 80)])).rows[0];
    if (!season) throw notFound();
    return season;
  }
  /** Private exports contain personal data or unpublished content, so each one is audited. */
  private async audited(identity: Identity, season: Row, what: string, requestId: string, detail: Row = {}) {
    await this.store.transaction(async (c: PoolClient) => { await this.permissions.audit(c, identity.userId, 'DATA_EXPORTED', 'season', season.id, null, { what, ...detail }, 'Private data export', requestId); });
  }

  // ---------- schedule ----------
  private async scheduleDoc(season: Row, scope: 'PUBLIC' | 'PRIVATE', versionId?: string): Promise<ExportDoc> {
    const pool = this.store.pool; let version: Row | undefined;
    if (scope === 'PUBLIC') {
      if (!season.published_schedule_id) throw new AuthError('NOT_FOUND', 'Schedule not published', 404);
      version = (await pool.query('SELECT id,version_no,status,published_at FROM schedule_versions WHERE id=$1', [season.published_schedule_id])).rows[0];
    } else if (versionId) {
      version = (await pool.query('SELECT id,version_no,status,published_at FROM schedule_versions WHERE id=$1 AND season_id=$2', [uuid(versionId), season.id])).rows[0];
      if (!version) throw notFound();
    } else {
      version = (await pool.query('SELECT id,version_no,status,published_at FROM schedule_versions WHERE season_id=$1 ORDER BY (id=$2) DESC,version_no DESC LIMIT 1', [season.id, season.published_schedule_id])).rows[0];
    }
    const published = !!version && version.id === season.published_schedule_id;
    const status = !version ? 'CHƯA CÓ LỊCH' : published ? 'CHÍNH THỨC (đã công bố)' : version.status === 'STALE' ? 'CŨ (đã bị thay thế)' : 'NHÁP / TẠM THỜI (chưa công bố)';
    const rows = (await pool.query(`SELECT m.id,m.round_no,m.status,m.label,g.name AS group_name,
      COALESCE(ht.snapshot->>'name',CASE hs.source_kind WHEN 'GROUP_RANK' THEN 'Hạng '||hs.source_rank||' bảng '||hg.name WHEN 'WINNER' THEN 'Thắng '||COALESCE(hm.label,'') ELSE '' END) AS home,
      COALESCE(at.snapshot->>'name',CASE aws.source_kind WHEN 'GROUP_RANK' THEN 'Hạng '||aws.source_rank||' bảng '||ag.name WHEN 'WINNER' THEN 'Thắng '||COALESCE(am.label,'') ELSE '' END) AS away,
      to_char(a.starts_at AT TIME ZONE $3,'YYYY-MM-DD HH24:MI') AS starts,to_char(a.ends_at AT TIME ZONE $3,'HH24:MI') AS ends,p.name||' – '||v.name AS pitch,rt.name AS crew
      FROM matches m JOIN match_slots hs ON hs.match_id=m.id AND hs.side='HOME' JOIN match_slots aws ON aws.match_id=m.id AND aws.side='AWAY'
      LEFT JOIN season_teams ht ON ht.id=hs.resolved_team_id LEFT JOIN season_teams at ON at.id=aws.resolved_team_id
      LEFT JOIN groups hg ON hg.id=hs.source_group_id LEFT JOIN groups ag ON ag.id=aws.source_group_id LEFT JOIN matches hm ON hm.id=hs.source_match_id LEFT JOIN matches am ON am.id=aws.source_match_id
      LEFT JOIN groups g ON g.id=m.group_id
      ${scope === 'PUBLIC' ? 'JOIN' : 'LEFT JOIN'} schedule_assignments a ON a.match_id=m.id AND a.schedule_version_id=$2
      LEFT JOIN pitches p ON p.id=a.pitch_id LEFT JOIN venues v ON v.id=p.venue_id LEFT JOIN referee_teams rt ON rt.id=a.referee_team_id
      WHERE m.season_id=$1 AND m.draw_id IS NOT NULL ORDER BY a.starts_at NULLS LAST,m.round_no,m.id LIMIT ${MAX_ROWS + 1}`, [season.id, version?.id ?? null, season.timezone])).rows;
    if (rows.length > MAX_ROWS) throw new AuthError('EXPORT_TOO_LARGE', `Export is limited to ${MAX_ROWS} rows`, 422);
    const priv = scope === 'PRIVATE';
    const columns = ['Vòng', 'Bảng', 'Nhãn', 'Đội 1', 'Đội 2', 'Bắt đầu', 'Kết thúc', 'Sân', ...(priv ? ['Tổ trọng tài', 'Trạng thái trận'] : [])];
    return { title: `Lịch thi đấu – ${season.name}`, meta: this.header(season, scope, version ? `Lịch phiên bản ${version.version_no}${version.published_at ? ` (công bố ${new Date(version.published_at).toISOString()})` : ''}` : 'Chưa có phiên bản lịch', status),
      sections: [{ columns, widths: priv ? [0.6, 0.8, 1, 1.6, 1.6, 1.3, 0.8, 1.8, 1.2, 1] : [0.6, 0.8, 1, 1.8, 1.8, 1.3, 0.8, 2], rows: rows.map(r => [r.round_no, r.group_name, r.label, r.home, r.away, r.starts, r.ends, r.pitch, ...(priv ? [r.crew, r.status] : [])] as Cell[]) }] };
  }
  async publicSchedule(slug: string, format: ExportFormat) { const season = await this.publicSeason(slug); return this.finish(await this.scheduleDoc(season, 'PUBLIC'), format, season, 'schedule', 'PUBLIC'); }
  async privateSchedule(identity: Identity, seasonId: string, format: ExportFormat, versionId: string | undefined, requestId: string) {
    const season = await this.privateSeason(identity, seasonId); const doc = await this.scheduleDoc(season, 'PRIVATE', versionId);
    await this.audited(identity, season, 'schedule', requestId, { format, rows: doc.sections[0].rows.length });
    return this.finish(doc, format, season, 'schedule', 'PRIVATE');
  }

  // ---------- standings (official only) ----------
  private async standingsDoc(season: Row, scope: 'PUBLIC' | 'PRIVATE'): Promise<ExportDoc> {
    const rows = (await this.store.pool.query(`SELECT g.name AS group_name,o.ranking,st.snapshot->>'name' AS team,o.played,o.won,o.drawn,o.lost,o.goals_for,o.goals_against,o.points,o.point_adjustment
      FROM official_standings o JOIN season_teams st ON st.id=o.season_team_id LEFT JOIN groups g ON g.id=o.group_id WHERE o.season_id=$1 ORDER BY g.name NULLS FIRST,o.ranking,team LIMIT ${MAX_ROWS + 1}`, [season.id])).rows;
    if (rows.length > MAX_ROWS) throw new AuthError('EXPORT_TOO_LARGE', `Export is limited to ${MAX_ROWS} rows`, 422);
    return { title: `Bảng xếp hạng – ${season.name}`, meta: this.header(season, scope, `Bản công bố mùa giải ${season.published_revision}`, 'CHÍNH THỨC (chỉ tính trận đã được BTC xác nhận)'),
      sections: [{ columns: ['Bảng', 'Hạng', 'Đội', 'Tr', 'T', 'H', 'B', 'BT', 'BB', 'HS', 'Điểm', 'Điều chỉnh'], widths: [0.8, 0.6, 2.6, 0.5, 0.5, 0.5, 0.5, 0.5, 0.5, 0.6, 0.7, 0.9], splitBy: 0, podium: 1, signed: 9, emphasis: 10,
        rows: rows.map(r => [r.group_name, r.ranking, r.team, r.played, r.won, r.drawn, r.lost, r.goals_for, r.goals_against, r.goals_for - r.goals_against, r.points, r.point_adjustment || '']) }] };
  }
  async publicStandings(slug: string, format: ExportFormat) { const season = await this.publicSeason(slug); return this.finish(await this.standingsDoc(season, 'PUBLIC'), format, season, 'standings', 'PUBLIC'); }
  async privateStandings(identity: Identity, seasonId: string, format: ExportFormat, requestId: string) {
    const season = await this.privateSeason(identity, seasonId); const doc = await this.standingsDoc(season, 'PRIVATE');
    await this.audited(identity, season, 'standings', requestId, { format, rows: doc.sections[0].rows.length });
    return this.finish(doc, format, season, 'standings', 'PRIVATE');
  }

  // ---------- team list ----------
  private async publicTeamsDoc(season: Row): Promise<ExportDoc> {
    const rows = (await this.store.pool.query(`SELECT st.snapshot->>'name' AS name,st.snapshot->>'locality' AS locality,st.locked_at,(SELECT count(*)::int FROM season_players sp WHERE sp.season_team_id=st.id) AS players
      FROM season_teams st WHERE st.season_id=$1 ORDER BY st.snapshot->>'name' LIMIT ${MAX_ROWS + 1}`, [season.id])).rows;
    if (rows.length > MAX_ROWS) throw new AuthError('EXPORT_TOO_LARGE', `Export is limited to ${MAX_ROWS} rows`, 422);
    const official = rows.length > 0 && rows.every(r => r.locked_at);
    return { title: `Danh sách đội – ${season.name}`, meta: this.header(season, 'PUBLIC', `Bản công bố mùa giải ${season.published_revision}`, official ? 'CHÍNH THỨC (danh sách đã khóa)' : 'TẠM THỜI (danh sách chưa khóa)'),
      sections: [{ columns: ['STT', 'Đội', 'Địa phương', 'Số cầu thủ'], widths: [0.5, 3, 2, 1], rows: rows.map((r, i) => [i + 1, r.name, r.locality, r.players]) }] };
  }
  private async privateTeamsDoc(season: Row, detail: 'teams' | 'players'): Promise<ExportDoc> {
    const pool = this.store.pool;
    if (detail === 'players') {
      const rows = (await pool.query(`SELECT st.snapshot->>'name' AS team,sp.shirt_no,COALESCE(sp.snapshot->>'name',p.display_name) AS player,sp.position,COALESCE(sp.snapshot->>'birthDate',to_char(v.birth_date,'YYYY-MM-DD')) AS birth,sp.eligibility_status,st.locked_at
        FROM season_players sp JOIN season_teams st ON st.id=sp.season_team_id JOIN players p ON p.id=sp.player_id LEFT JOIN player_private_profiles v ON v.player_id=p.id
        WHERE sp.season_id=$1 ORDER BY st.snapshot->>'name',sp.shirt_no LIMIT ${MAX_ROWS + 1}`, [season.id])).rows;
      if (rows.length > MAX_ROWS) throw new AuthError('EXPORT_TOO_LARGE', `Export is limited to ${MAX_ROWS} rows`, 422);
      const official = rows.length > 0 && rows.every(r => r.locked_at);
      return { title: `Danh sách cầu thủ – ${season.name}`, meta: this.header(season, 'PRIVATE', `Bản công bố mùa giải ${season.published_revision}`, official ? 'CHÍNH THỨC (danh sách đã khóa)' : 'TẠM THỜI (danh sách chưa khóa)'),
        sections: [{ columns: ['Đội', 'Số áo', 'Cầu thủ', 'Vị trí', 'Ngày sinh', 'Tư cách'], widths: [2, 0.6, 2.4, 0.8, 1.2, 1], rows: rows.map(r => [r.team, r.shirt_no, r.player, r.position, r.birth, r.eligibility_status]) }] };
    }
    const rows = (await pool.query(`SELECT t.name,t.locality,t.staff,r.status,r.locked_at,c.email,c.phone,
      CASE WHEN r.status IN ('DRAFT','NEEDS_UPDATE') THEN jsonb_array_length(r.draft_roster) ELSE (SELECT count(*)::int FROM registration_items i WHERE i.registration_id=r.id AND i.submission_version=r.submission_version) END AS players,
      EXISTS(SELECT 1 FROM season_teams st WHERE st.registration_id=r.id AND st.locked_at IS NOT NULL) AS locked
      FROM registrations r JOIN teams t ON t.id=r.team_id LEFT JOIN team_private_contacts c ON c.team_id=t.id WHERE r.season_id=$1 ORDER BY t.name,t.id LIMIT ${MAX_ROWS + 1}`, [season.id])).rows;
    if (rows.length > MAX_ROWS) throw new AuthError('EXPORT_TOO_LARGE', `Export is limited to ${MAX_ROWS} rows`, 422);
    const official = rows.length > 0 && rows.every(r => r.status === 'APPROVED' && r.locked);
    const staff = (v: unknown) => (Array.isArray(v) ? v : []).map((s: Row) => `${s.name} (${s.role})`).join('; ');
    return { title: `Danh sách đội (hồ sơ đầy đủ) – ${season.name}`, meta: this.header(season, 'PRIVATE', `Bản công bố mùa giải ${season.published_revision}`, official ? 'CHÍNH THỨC (tất cả hồ sơ đã duyệt và khóa)' : 'TẠM THỜI (có hồ sơ chưa duyệt hoặc chưa khóa)'),
      sections: [{ columns: ['Đội', 'Địa phương', 'Hồ sơ', 'Số cầu thủ', 'Email liên hệ', 'Điện thoại', 'Ban huấn luyện', 'Đã khóa'], widths: [2, 1.2, 1, 0.8, 2, 1.2, 2.4, 0.7],
        rows: rows.map(r => [r.name, r.locality, REG_VI[r.status] ?? r.status, r.players, r.email, r.phone, staff(r.staff), r.locked ? 'Có' : 'Không']) }] };
  }
  async publicTeams(slug: string, format: ExportFormat) { const season = await this.publicSeason(slug); return this.finish(await this.publicTeamsDoc(season), format, season, 'teams', 'PUBLIC'); }
  async privateTeams(identity: Identity, seasonId: string, format: ExportFormat, detail: unknown, requestId: string) {
    if (detail !== undefined && detail !== 'teams' && detail !== 'players') throw new AuthError('INVALID_INPUT', 'Check the highlighted fields', 422, { detail: ['teams or players'] });
    const season = await this.privateSeason(identity, seasonId); const doc = await this.privateTeamsDoc(season, detail === 'players' ? 'players' : 'teams');
    await this.audited(identity, season, detail === 'players' ? 'players' : 'teams', requestId, { format, rows: doc.sections[0].rows.length });
    return this.finish(doc, format, season, detail === 'players' ? 'players' : 'teams', 'PRIVATE');
  }

  // ---------- match report (biên bản) ----------
  private async reportDoc(season: Row, matchId: string, scope: 'PUBLIC' | 'PRIVATE'): Promise<ExportDoc> {
    const pool = this.store.pool;
    const m = (await pool.query(`SELECT m.id,m.status,m.label,m.round_no,m.phase,m.confirmed_revision_id,g.name AS group_name,hs.resolved_team_id AS home_id,aws.resolved_team_id AS away_id,
      COALESCE(ht.snapshot->>'name','') AS home,COALESCE(at.snapshot->>'name','') AS away,to_char(sa.starts_at AT TIME ZONE $3,'YYYY-MM-DD HH24:MI') AS starts,p.name||' – '||v.name AS pitch,
      rr.version_no AS result_version,rr.published_revision,rr.regular_home,rr.regular_away,rr.extra_home,rr.extra_away,rr.shootout_home,rr.shootout_away,rr.winner_id,rr.outcome_type,rr.decision_home,rr.decision_away
      FROM matches m JOIN match_slots hs ON hs.match_id=m.id AND hs.side='HOME' JOIN match_slots aws ON aws.match_id=m.id AND aws.side='AWAY'
      LEFT JOIN season_teams ht ON ht.id=hs.resolved_team_id LEFT JOIN season_teams at ON at.id=aws.resolved_team_id LEFT JOIN groups g ON g.id=m.group_id
      LEFT JOIN schedule_assignments sa ON sa.match_id=m.id AND sa.schedule_version_id=$4 LEFT JOIN pitches p ON p.id=sa.pitch_id LEFT JOIN venues v ON v.id=p.venue_id
      LEFT JOIN result_revisions rr ON rr.id=m.confirmed_revision_id WHERE m.id=$1 AND m.season_id=$2`, [matchId, season.id, season.timezone, season.published_schedule_id])).rows[0];
    if (!m) throw notFound();
    const confirmed = m.status === 'CONFIRMED' && m.result_version !== null;
    if (scope === 'PUBLIC' && !confirmed) throw notFound(); // provisional content is never public
    const names = new Map<string, string>((await pool.query(`SELECT sp.id,COALESCE(sp.snapshot->>'name',p.display_name) AS name FROM season_players sp JOIN players p ON p.id=sp.player_id WHERE sp.season_team_id IN ($1,$2)`, [m.home_id, m.away_id])).rows.map(r => [r.id, r.name]));
    const teamName = (id: string) => (id === m.home_id ? m.home : id === m.away_id ? m.away : '');
    const { events } = await this.matches.effective(pool, matchId);
    const kicks = await this.matches.kicks(pool, matchId);
    const sections: ExportDoc['sections'] = [];
    const info: Cell[][] = [['Trận', `${m.home || '?'} – ${m.away || '?'}`], ['Vòng / bảng', `${m.round_no}${m.group_name ? ` / ${m.group_name}` : ''}${m.label ? ` / ${m.label}` : ''}`], ['Thời gian / sân (lịch công bố)', [m.starts, m.pitch].filter(Boolean).join(' – ') || 'Chưa xếp lịch'], ['Trạng thái trận', m.status]];
    if (confirmed) {
      info.push(['Kết quả 90 phút', `${m.regular_home} - ${m.regular_away}`]);
      if (m.extra_home || m.extra_away) info.push(['Hiệp phụ', `${m.extra_home} - ${m.extra_away}`]);
      if (m.shootout_home !== null) info.push(['Luân lưu', `${m.shootout_home} - ${m.shootout_away}`]);
      if (m.decision_home !== null) info.push(['Xử thắng/thua hành chính', `${m.decision_home} - ${m.decision_away}`]);
      info.push(['Đội thắng', m.winner_id ? teamName(m.winner_id) : 'Hòa / không có']);
    } else info.push(['Kết quả', 'Chưa xác nhận – số liệu dưới đây chỉ mang tính tạm thời']);
    let reportVersion = 'chưa có biên bản trọng tài';
    if (scope === 'PRIVATE') {
      const rep = (await pool.query('SELECT version_no,status,body FROM match_reports WHERE match_id=$1 ORDER BY version_no DESC LIMIT 1', [matchId])).rows[0];
      if (rep) {
        reportVersion = `biên bản v${rep.version_no} (${rep.status})`;
        if (!confirmed && rep.body?.score) info.push(['Tỷ số theo biên bản trọng tài (tạm thời)', `${rep.body.score.regular?.home ?? '?'} - ${rep.body.score.regular?.away ?? '?'}`]);
        info.push(['Ghi chú trọng tài', String(rep.body?.notes ?? '')]);
        if (Array.isArray(rep.body?.dismissals) && rep.body.dismissals.length) info.push(['Cầu thủ bị truất quyền thi đấu', rep.body.dismissals.map((d: Row) => `${names.get(d.playerId) ?? d.playerId}: ${d.reason}`).join('; ')]);
      } else info.push(['Biên bản trọng tài', 'Chưa có']);
    }
    sections.push({ heading: 'Thông tin trận đấu', columns: ['Hạng mục', 'Giá trị'], widths: [1.2, 3], rows: info });
    sections.push({ heading: 'Diễn biến trận đấu', columns: ['Hiệp', 'Phút', 'Đội', 'Sự kiện', 'Cầu thủ', 'Liên quan'], widths: [1, 0.7, 1.6, 1.2, 2, 2],
      rows: events.map(e => [PERIOD_VI[e.period] ?? e.period, `${e.minute}${e.added ? `+${e.added}` : ''}'`, teamName(e.teamId), EVENT_VI[e.type] ?? e.type, names.get(e.playerId) ?? '', e.relatedId ? names.get(e.relatedId) ?? '' : '']) });
    if (kicks.length) sections.push({ heading: 'Loạt sút luân lưu', columns: ['Lượt', 'Đội', 'Cầu thủ', 'Kết quả'], widths: [0.6, 2, 2.4, 1], rows: kicks.map(k => [k.orderNo, teamName(k.teamId), names.get(k.playerId) ?? '', k.scored ? 'Vào' : 'Trượt']) });
    return { title: `Biên bản trận đấu – ${m.home || '?'} vs ${m.away || '?'}`,
      meta: this.header(season, scope, confirmed ? `Kết quả phiên bản ${m.result_version}, bản công bố mùa giải ${m.published_revision}` : `Chưa xác nhận; ${reportVersion}`, confirmed ? 'CHÍNH THỨC (đã xác nhận)' : 'TẠM THỜI (chưa xác nhận)'), sections };
  }
  async publicReport(slug: string, matchId: string, format: ExportFormat) { const season = await this.publicSeason(slug); uuid(matchId); return this.finish(await this.reportDoc(season, matchId, 'PUBLIC'), format, season, `report-${matchId.slice(0, 8)}`, 'PUBLIC'); }
  async privateReport(identity: Identity, seasonId: string, matchId: string, format: ExportFormat, requestId: string) {
    const season = await this.privateSeason(identity, seasonId); uuid(matchId); const doc = await this.reportDoc(season, matchId, 'PRIVATE');
    await this.audited(identity, season, 'match-report', requestId, { format, matchId });
    return this.finish(doc, format, season, `report-${matchId.slice(0, 8)}`, 'PRIVATE');
  }
}
