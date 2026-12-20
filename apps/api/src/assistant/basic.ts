import { fold } from '../seasons/rules';
import { AssistantTools, Link, Source, ToolOutput, ToolSession } from './tools';
import { AssistantContext, Clarification, Draft } from './types';
import { addDays, localDate, safeZone } from './time';
import { guideFor, terms, TOPIC_LABEL, topicOf } from './rules-kb';
import { workText } from './work';
const RULE_WORDS = new Set(['thuc', 'tom', 'tat', 'xem', 'noi', 'dung', 'nay', 'ap', 'hien', 'hanh', 'chinh', 'chung', 'tat', 'ca', 'day', 'du', 'lam', 'gi', 'nhe', 'giup', 'minh', 'cho', 'biet', 'ra', 'sao', 'phien', 'version']);

/**
 * BASIC mode: deterministic Vietnamese intent routing over the same read-only tools the LLM uses.
 * It runs when no LLM provider is configured, when the provider fails, and for write/refusal checks in both modes.
 * Every number in the text comes from a tool payload; nothing is inferred beyond what the backend returned.
 */
type Row = Record<string, any>; // eslint-disable-line @typescript-eslint/no-explicit-any

const WRITE: Array<[RegExp, string, string]> = [
  [/\b(duyet|xac nhan) (ket qua|bien ban|ho so|dang ky|tran)|\bduyet (giup|cho|di|ngay|luon)\b/, 'duyệt kết quả/hồ sơ', '/manage'],
  [/(xep|doi|sua|tao|chay|cong bo|phat hanh|huy cong bo) lich|toi uu lich|hoan tran|doi gio/, 'xếp, đổi hoặc công bố lịch', '/manage'],
  [/(mo|dong|chot|khoa) (dang ky|giai|mua)|boc tham|(chuyen|doi) trang thai mua|(khoa|mo khoa) (dieu le|tai khoan)|ket thuc mua/, 'đổi trạng thái mùa/bốc thăm/khóa', '/manage'],
  [/nop doi hinh|dang ky doi hinh|chon doi hinh|doi hinh ra san/, 'nộp đội hình', '/schedule'],
  [/dat san|giu san|huy dat/, 'đặt sân', '/dashboard'],
  [/cap quyen|phan quyen|them quyen|thu hoi quyen|cap vai tro/, 'cấp quyền', '/dashboard'],
  [/(sua|thay doi|nhap|ghi|cap nhat) (ty so|ket qua|ban thang|su kien|the)/, 'ghi hoặc sửa kết quả', '/manage'],
  [/(xoa|huy) (giai|mua|doi|tran|cau thu)/, 'xóa dữ liệu', '/dashboard'],
];
/** P21.05: questions about the signed-in user's own work (any role); answered without a season. */
export const MY_WORK = /viec (can|phai|dang) (xu ly|lam)|can (xu ly|lam) (nhung )?(gi|viec)|(toi|minh) (can|phai) lam gi|viec cua (toi|minh)|cong viec cua (toi|minh)|nhiem vu cua (toi|minh)|(cho|can|chua) duyet|ho so (dang ky )?(cua )?(doi|toi|minh)|bi tra ve|yeu cau bo sung|can bo sung|han nop doi hinh|doi hinh (cua (toi|doi toi|minh)|chua nop|bi loi|loi|co loi)|bi treo gio khong|tran (duoc )?(giao|phan cong)|duoc phan cong|phan cong (cua toi|cho toi)|tran (tiep theo|sap toi|ke tiep) cua (toi|minh)|toi (bat|dieu khien) tran nao|bien ban (can|chua|phai) nop|thieu trong tai|tu choi phan cong|doi hinh (da )?nop chua|nop doi hinh chua|(doi (toi|minh)|toi) (co )?tran (nao )?(sap toi|tiep theo|ke tiep)|trong tai .*(tran nao|phan cong)/;
const MY_TEAM = /\bdoi (toi|minh|cua toi|nha|cua minh)\b/;
const GENERIC = new Set(['doi', 'club', 'clb', 'united', 'city', 'fc', 'the', 'and', 'bong', 'football', 'sporting', 'athletic']);

/** Questions ABOUT a write ("đã duyệt chưa?", "khi nào xếp lịch?") are lookups, not requests to act. */
const QUESTION = /\b(vi sao|tai sao|khi nao|bao gio|chua|co .{1,30} khong|da .{1,30} chua|trang thai|ai (da|se))\b|\?\s*$/;
const HOW_TO = /\b(lam sao|lam the nao|cach|the nao de|o dau|huong dan)\b/;
const COUNT_TEAMS = /\b((bao nhieu|may) (clb|doi)|so (luong )?doi (tham gia|thi dau|trong giai))\b/;
const LEADER = /\b(dan dau|dung dau|ngoi dau|top 1|(?<!ty |hieu )so (1|mot)|dau bang|nhat bang|ai nhat)\b/;
const BOTTOM = /\b(cuoi bang|bet bang|xep cuoi|dung cuoi)\b/;
const FULL_TABLE = /\b(bxh|bang xep hang|xep hang chung|top ([2-9]|[1-9]\d+)|ca bang|danh sach)\b/;
const TEAM_RANK = /\b(thu hang|hang may|hang bao nhieu|dung thu|thu may|vi tri thu)\b/;
const TITLE_RACE = /\b(kha nang|co hoi|ung (cu|vien)|ai (se|co the)|doi nao (se|co the)|dua tranh|cuoc dua)\b.*\bvo dich\b/;
const OVERVIEW = /\b(tong quan|gioi thieu|thong tin|the thuc|giai gi|mua nao|bat dau|ket thuc|thoi gian|dia diem)\b/;
const EXAMPLES = 'Bạn thử hỏi “Giải có bao nhiêu đội?”, “Ai đang dẫn đầu?”, “Hôm nay có trận nào?” hoặc “Làm sao để đặt sân?”';

function greeting(q: string): string | undefined {
  const phrase = q.replace(/[.!?,…]+$/u, '').trim();
  if (/^(cam on|cam on ban|thanks)( nhe| nha| nhieu)?$/.test(phrase)) return 'Không có gì!';
  if (/^(ok|oke|okay|duoc roi)( nhe| nha)?$/.test(phrase)) return 'Vâng, mình sẵn sàng giúp bạn.';
  if (/^((xin )?chao( ban)?|hi|hello|ban la ai)$/.test(phrase)) return 'Chào bạn! Mình là trợ lý FootLeague.';
}

/** P21.06: win-probability questions. Answered only from the P19 service (never by the model), so no probability can be invented. */
export const PREDICT = /du doan|xac suat|ty le (thang|thua|hoa)|kha nang (thang|thua|hoa)|ai se thang|co thang (duoc )?khong|ty le keo/;

export function writeIntent(question: string): { action: string; route: string; howTo: boolean } | null {
  const q = fold(question);
  const hit = WRITE.find(([re]) => re.test(q));
  if (!hit) return null;
  const howTo = HOW_TO.test(q);
  if (!howTo && QUESTION.test(q)) return null;
  return { action: hit[1], route: hit[2], howTo };
}

export function intentOf(q: string, hasMatch: boolean): string {
  if (/dieu le|\bluat\b|the le|quy dinh/.test(q) && !/chua (duoc )?(cong|tinh|cap nhat) diem/.test(q)) return 'rules'; // P21.04: an explicit rules question wins
  if (PREDICT.test(q)) return 'predict'; // P21.06: before standings, so "ai sẽ vô địch, xác suất?" never gets a made-up number
  if (/ghi ban|ghi (nhieu|duoc) (ban|nhat)|nhieu ban nhat|vua pha luoi|ban thang nhieu|kien tao|chan thu|top ghi/.test(q)) return 'scorers';
  if (/chua (duoc )?(cong|tinh|cap nhat) diem|chua (duoc )?(len|cap nhat|vao|tinh vao) (bxh|bang)|chua duoc tinh|chua thay diem/.test(q)) return 'pending';
  if (/bang diem|xep (tren|duoi)|tren hon|vi sao .*(hang|xep)|tai sao .*(hang|xep)|tieu chi phu|xep hang the nao/.test(q)) return 'tiebreak';
  if (LEADER.test(q) || BOTTOM.test(q) || TEAM_RANK.test(q) || /\bbxh\b|xep hang|\btop\b|vo dich|\bca bang\b|^danh sach( doi)?[?.!]*$/.test(q)) return 'standings';
  if (/dieu le|\bluat\b|the le|the thuc|quy dinh|\bhoa thi\b|hoa (sau|het) (90|thoi gian)|the vang|the do|treo gio|ky luat|duoc bao nhieu diem|tinh diem|hiep phu|luan luu|tranh hang ba|thay nguoi|bao nhieu phut|toi da .*cau thu|toi thieu .*cau thu/.test(q)) return 'rules';
  if (/phong do|so sanh|doi dau|ai manh hon|(5|nam) tran gan|tran gan day/.test(q)) return 'form';
  if (/ty so|ket qua|tom tat|thang hay thua|ai thang|thang may|thua may/.test(q)) return 'result';
  if (/may gio|luc nao|khi nao|\blich\b|thi dau|tran (tiep|toi|sau|ke)|hom nay|toi nay|ngay mai|toi mai|hom qua|tuan nay|gap ai|dau voi|sap toi|ke tiep|\bda (luc|voi|o|khi|may|ngay|gio)\b/.test(q)) return 'schedule';
  return hasMatch ? 'match' : 'overview';
}

/** "hôm nay", "tối mai", "22/8" → local date range in the season zone. */
export function dateWindow(q: string, timeZone: string, now = new Date()): { from: string; to: string; evening: boolean; label: string } | null {
  const today = localDate(now, timeZone);
  if (/toi nay/.test(q)) return { from: today, to: today, evening: true, label: `tối nay (${vn(today)})` };
  if (/toi mai/.test(q)) { const d = addDays(today, 1); return { from: d, to: d, evening: true, label: `tối mai (${vn(d)})` }; }
  if (/hom nay/.test(q)) return { from: today, to: today, evening: false, label: `hôm nay (${vn(today)})` };
  if (/ngay mai/.test(q)) { const d = addDays(today, 1); return { from: d, to: d, evening: false, label: `ngày mai (${vn(d)})` }; }
  if (/hom qua/.test(q)) { const d = addDays(today, -1); return { from: d, to: d, evening: false, label: `hôm qua (${vn(d)})` }; }
  if (/tuan nay/.test(q)) return { from: today, to: addDays(today, 6), evening: false, label: `7 ngày tới (từ ${vn(today)})` };
  const m = /\b(\d{1,2})[/-](\d{1,2})(?:[/-](\d{4}))?\b/.exec(q);
  if (m) {
    const day = Number(m[1]); const month = Number(m[2]); const year = m[3] ? Number(m[3]) : Number(today.slice(0, 4));
    if (day >= 1 && day <= 31 && month >= 1 && month <= 12) { const d = `${year}-${String(month).padStart(2, '0')}-${String(day).padStart(2, '0')}`; return { from: d, to: d, evening: false, label: `ngày ${vn(d)}` }; }
  }
  return null;
}
const vn = (d: string) => `${d.slice(8, 10)}/${d.slice(5, 7)}/${d.slice(0, 4)}`;

export class BasicEngine {
  private sources: Source[] = []; private links: Link[] = [];
  constructor(private readonly tools: AssistantTools, private readonly session: ToolSession) {}

  private async call(name: string, input: Record<string, unknown>): Promise<Row> {
    const out: ToolOutput = await this.tools.run(this.session, name, input);
    this.sources.push(...out.sources); this.links.push(...out.links);
    return out.data;
  }
  private done(status: Draft['status'], text: string, context: AssistantContext, clarifications: Clarification[] = []): Draft {
    return { status, text, sources: this.sources, links: this.links, clarifications, context };
  }

  /**
   * P21.04c: a season-dependent question (standings, schedule, scorers, rules...) with no season in the page context, the
   * conversation memory or the question itself must be clarified, never guessed: the service then answers in BASIC (CLARIFY)
   * without calling the LLM. General questions (overview, "which seasons are open?") and software guides stay with the LLM.
   */
  async needsSeason(question: string, ctx: AssistantContext, remembered: AssistantContext): Promise<boolean> {
    if (ctx.seasonSlug || ctx.matchId || remembered.seasonSlug) return false;
    const q = fold(question);
    if (guideFor(q)) return false;
    if (intentOf(q, false) === 'overview' || MY_WORK.test(q)) return false;
    return !(await this.namedSeason(q)).slug;
  }

  async answer(question: string, ctx: AssistantContext, remembered: AssistantContext): Promise<Draft> {
    const q = fold(question);
    const hello = greeting(q);
    if (hello) return this.done('ANSWERED', hello + ' Bạn có thể hỏi “Ai đang dẫn đầu giải?”', ctx);
    const write = writeIntent(question);
    if (write) {
      if (write.howTo && write.action === 'đặt sân' && !/huy/.test(q)) {
        const route = '/venues';
        this.sources.push({ kind: 'GUIDE', label: 'Hướng dẫn đặt sân', route });
        this.links.push({ label: 'Đặt sân', route });
        return this.done('ANSWERED', 'Bạn cần đăng nhập để đặt sân. Mở “Đặt sân” (/venues) bằng nút trên thanh trên cùng ở máy tính hoặc thẻ đầu trang Khám phá trên điện thoại. Chọn sân, chọn ô giờ còn trống rồi bấm “Giữ chỗ”. Bạn có 10 phút để hoàn tất đặt sân. Trợ lý không đặt sân thay bạn.', ctx);
      }
      this.links.push({ label: write.route === '/manage' ? 'Mở trang quản lý mùa giải' : write.route === '/schedule' ? 'Mở lịch của tôi' : 'Mở trang tài khoản', route: write.route });
      if (write.howTo) return this.done('ANSWERED', `Việc ${write.action} được thực hiện trên màn hình tương ứng và chỉ dành cho tài khoản có quyền; hệ thống kiểm tra quyền khi bạn thao tác. Trợ lý không thực hiện thay bạn.`, ctx);
      return this.done('REFUSED', `Trợ lý chỉ tra cứu và giải thích, không thể ${write.action} thay bạn. Nếu tài khoản của bạn có quyền, hãy mở màn hình tương ứng để tự thao tác; hệ thống sẽ kiểm tra quyền khi bạn thực hiện.`, ctx);
    }
    // P21.04: how-to questions about the software are answered from approved guides, independent of any season.
    const guide = HOW_TO.test(q) || /\bhuong dan\b/.test(q) ? guideFor(q) : null;
    if (guide) { const g = await this.call('app_guide', { query: question.slice(0, 200) }); if (g.found) return this.done('ANSWERED', `${g.title} (hướng dẫn sử dụng phần mềm, không phải điều lệ giải): ${g.text}`, ctx); }
    if (MY_WORK.test(q)) return this.myWork(ctx);
    // Season: named in the question > page context > match context > remembered context.
    const named = await this.namedSeason(q);
    if (named.ambiguous && !named.ambiguous.some(s => s.slug === ctx.seasonSlug)) return this.done('CLARIFY', 'Có nhiều mùa giải khớp với câu hỏi. Bạn muốn hỏi mùa nào?', {}, named.ambiguous.slice(0, 6).map(s => ({ label: s.name, context: { seasonSlug: s.slug } })));
    let slug = named.slug ?? ctx.seasonSlug;
    if (!slug && ctx.matchId) slug = await this.tools.matchSeason(this.session, ctx.matchId) ?? undefined;
    slug ??= remembered.seasonSlug;
    const matchId = ctx.matchId && (!slug || (await this.tools.matchSeason(this.session, ctx.matchId)) === slug) ? ctx.matchId : undefined;
    if (!slug) {
      if (intentOf(q, false) === 'overview' && !COUNT_TEAMS.test(q) && !OVERVIEW.test(q) && !/\b(giai|mua)\b/.test(q)) return this.suggestions({});
      return this.askSeason();
    }
    const season = await this.call('season_info', { seasonSlug: slug });
    if (season.found === false) { this.sources = []; this.links = []; return this.askSeason('Không tìm thấy mùa giải đó trong các giải công khai. '); }
    const context: AssistantContext = { seasonSlug: slug, ...(matchId ? { matchId } : {}) };
    const intent = intentOf(q, !!matchId);
    const count = COUNT_TEAMS.test(q) && intent !== 'rules' && intent !== 'predict';
    // “Có bao nhiêu đội thi đấu?” contains a schedule keyword but only asks for the count.
    const countOnly = intent === 'overview' || intent === 'match' || (intent === 'schedule' && !/\b(va|con|roi)\b|[,?].*\w/.test(q));
    if (count && countOnly) {
      return this.done(Number.isInteger(season.teamCount) ? 'ANSWERED' : 'NO_DATA', this.teamCount(season), context);
    }
    const draft = await this.seasonAnswer(question, intent, season, context, ctx, remembered, !!named.slug);
    if (!count) return draft;
    return { ...draft, text: this.teamCount(season) + '\n' + draft.text,
      status: draft.status === 'NO_DATA' && Number.isInteger(season.teamCount) ? 'ANSWERED' : draft.status };
  }

  private async seasonAnswer(question: string, intent: string, season: Row, context: AssistantContext,
    ctx: AssistantContext, remembered: AssistantContext, namedSeason: boolean): Promise<Draft> {
    const q = fold(question);
    const slug = context.seasonSlug!;
    const matchId = context.matchId;
    const tz = safeZone(season.timezone);
    if (intent !== 'rules' && intent !== 'predict') {
      if (TITLE_RACE.test(q)) return this.titleRace(season, context);
      if (/\b(so sanh|ai manh hon|doi dau)\b/.test(q)) {
        const named = await this.namedTeams(slug, q);
        if (named.length === 2 && named.every(t => q.includes(fold(t.name)))) return this.compareTeams(slug, named, context);
      }
    }

    if (intent === 'scorers') return this.scorers(season, /kien tao/.test(q) ? 'assists' : 'goals', context);
    if (intent === 'rules') return this.rules(season, context, question, matchId);
    if (intent === 'overview') {
      // Try published charter passages before suggesting examples.
      const own = new Set(terms(`${season.name} ${season.competition ?? ''}`));
      if (terms(question).some(w => !RULE_WORDS.has(w) && !own.has(w))) {
        const d = await this.rules(season, context, question, matchId, true); if (d) return d;
        // P21.07: a specific yes/no question ("giải có dùng VAR không?") with no clause or passage has no basis: say so instead of a generic overview.
        if (/\bco\b.{1,40}\bkhong\b/.test(q)) return this.done('NO_DATA', `Điều lệ và văn bản đã công bố của ${season.name} chưa có thông tin về điều này, nên trợ lý không trả lời được. Bạn có thể hỏi Ban tổ chức của giải.`, context);
      }
      return OVERVIEW.test(q) || namedSeason ? this.overview(season, context) : this.suggestions(context);
    }
    if (intent === 'match') return this.matchAnswer(matchId!, context);
    if (intent === 'predict') {
      if (!matchId) return this.done('NO_DATA', 'Dự đoán chỉ có cho một trận cụ thể sắp đá. Hãy mở trang trận đó rồi hỏi lại. Trợ lý không tự đưa ra xác suất.', context);
      return this.predictAnswer(matchId, context);
    }
    if (intent === 'form' && matchId && !(await this.namedTeams(slug, q)).length) return this.compareForm(season, matchId, context);
    if (intent === 'form') {
      const team = await this.teams(slug, q, ctx, remembered, true);
      if (team.kind === 'clarify') return team.draft;
      if (team.kind === 'none') return this.done('CLARIFY', 'Bạn muốn xem phong độ của đội nào?', context);
      return this.done('ANSWERED', this.formText(await this.call('team_form', { seasonSlug: slug, teamId: team.team.teamId })), { ...context, teamId: team.team.teamId });
    }
    if (intent === 'standings') {
      const full = FULL_TABLE.test(q);
      if (!full && BOTTOM.test(q)) return this.standings(season, context, null, 'bottom');
      if (!full && (LEADER.test(q) || (season.status === 'COMPLETED' && /\bvo dich\b/.test(q)))) {
        return this.standings(season, context, null, 'leader');
      }
      const rank = !full && TEAM_RANK.test(q);
      const team = await this.teams(slug, q, ctx, remembered, rank);
      if (team.kind === 'clarify') return team.draft;
      return this.standings(season, context, team.kind === 'one' ? team.team : null, rank ? 'rank' : 'table');
    }
    if (intent === 'tiebreak') {
      const named = await this.namedTeams(slug, q);
      if (named.length >= 2) return this.tiebreak(season, named[0].name, named[1].name, context);
      const team = await this.teams(slug, q, ctx, remembered, true);
      if (team.kind === 'clarify') return team.draft;
      if (team.kind === 'none') return this.standings(season, context, null);
      return this.standings(season, { ...context, teamId: team.team.teamId }, team.team, 'explain');
    }
    if (intent === 'result' && matchId && !(await this.namedTeams(slug, q)).length) return this.matchAnswer(matchId, context);
    const team = await this.teams(slug, q, ctx, remembered, intent === 'pending');
    if (team.kind === 'clarify') return team.draft;
    const chosen = team.kind === 'one' ? team.team : null;
    const withTeam = chosen ? { ...context, teamId: chosen.teamId } : context;
    if (intent === 'pending') return this.pending(season, chosen!, withTeam);
    if (intent === 'result') return this.latestResult(season, chosen, withTeam);
    return this.schedule(season, chosen, dateWindow(q, tz), withTeam);
  }

  /** Season named in the question: longest matching season/competition name; several equally good matches -> ask. */
  private async namedSeason(q: string): Promise<{ slug?: string; ambiguous?: Array<{ slug: string; name: string }> }> {
    const list = await this.tools.publicSeasons(this.session);
    let bestLen = 0; let best: Array<{ slug: string; name: string }> = [];
    for (const s of list) {
      const len = Math.max(...[s.name, s.competition].filter(Boolean).map(x => fold(x)).map(n => (n.length >= 4 && q.includes(n) ? n.length : 0)));
      if (len > bestLen) { bestLen = len; best = [s]; } else if (len && len === bestLen) best.push(s);
    }
    return best.length === 1 ? { slug: best[0].slug } : best.length > 1 ? { ambiguous: best } : {};
  }

  private async askSeason(prefix = ''): Promise<Draft> {
    const list = await this.call('find_seasons', {}); this.sources = []; this.links = [];
    const options = ((list.seasons ?? []) as Row[]).slice(0, 6).map(s => ({ label: s.name as string, context: { seasonSlug: s.seasonSlug as string } }));
    if (!options.length) return this.done('NO_DATA', `${prefix}Hiện chưa có mùa giải công khai nào để tra cứu.`, {});
    return this.done('CLARIFY', `${prefix}Bạn muốn hỏi về mùa giải nào?`, {}, options);
  }

  private async namedTeams(slug: string, q: string) {
    const teams = await this.tools.teams(this.session, slug);
    const full = teams.filter(t => fold(t.name).length >= 3 && q.includes(fold(t.name)));
    if (full.length) return full.sort((a, b) => q.indexOf(fold(a.name)) - q.indexOf(fold(b.name)));
    // Distinctive words ("arsenal", "villa"); a word shared by several teams makes them all candidates.
    const hits = teams.filter(t => fold(t.name).split(/[^a-z0-9]+/).some(w => w.length >= 4 && !GENERIC.has(w) && new RegExp(`\\b${w}\\b`).test(q)));
    return hits;
  }

  /** Team for the question: named > "đội tôi" (managed/followed) > page context > remembered; ask when ambiguous. */
  private async teams(slug: string, q: string, ctx: AssistantContext, remembered: AssistantContext, required: boolean): Promise<{ kind: 'one'; team: Row } | { kind: 'none' } | { kind: 'clarify'; draft: Draft }> {
    const named = await this.namedTeams(slug, q);
    const clarify = (text: string, list: Row[]) => ({ kind: 'clarify' as const, draft: this.done('CLARIFY', text, { seasonSlug: slug }, list.slice(0, 8).map(t => ({ label: t.name, context: { seasonSlug: slug, teamId: t.teamId } }))) });
    if (named.length === 1) return { kind: 'one', team: named[0] };
    if (named.length > 1) return clarify('Câu hỏi khớp với nhiều đội. Bạn muốn hỏi đội nào?', named);
    if (MY_TEAM.test(q)) {
      const mine = await this.call('my_teams', { seasonSlug: slug });
      const list = (mine.teams ?? []) as Row[];
      if (list.length === 1) return { kind: 'one', team: list[0] };
      if (list.length > 1) return clarify('Bạn quản lý hoặc theo dõi nhiều đội trong mùa này. Bạn muốn hỏi đội nào?', list);
      const all = await this.tools.teams(this.session, slug);
      return clarify(mine.signedIn ? 'Tài khoản của bạn chưa quản lý hoặc theo dõi đội nào trong mùa này. Bạn muốn hỏi đội nào?' : 'Bạn chưa đăng nhập nên trợ lý không biết "đội tôi" là đội nào. Bạn muốn hỏi đội nào?', all);
    }
    for (const id of [ctx.teamId, remembered.seasonSlug === slug ? remembered.teamId : undefined]) {
      if (!id) continue;
      const found = (await this.tools.teams(this.session, slug)).find(t => t.teamId === id);
      if (found) return { kind: 'one', team: found };
    }
    if (!required) return { kind: 'none' };
    return clarify('Bạn muốn hỏi về đội nào?', await this.tools.teams(this.session, slug));
  }

  private scoreText(m: Row, tag = true): string {
    if (m.officialScore) return ` ${m.officialScore.home}–${m.officialScore.away}${m.officialScore.shootout ? ` (luân lưu ${m.officialScore.shootout.home}–${m.officialScore.shootout.away})` : ''}${tag ? ', chính thức' : ''}`;
    if (m.provisionalScore) return ` ${m.provisionalScore.home}–${m.provisionalScore.away}${tag ? ', tạm thời' : ''}`;
    return '';
  }
  private line(m: Row): string {
    return `• ${m.kickoff ?? 'Chưa có giờ trong lịch công bố'} — ${m.home} vs ${m.away}${this.scoreText(m, false)}${m.pitch ? `, ${m.pitch}` : ''} (${m.statusLabel})`;
  }

  private async schedule(season: Row, team: Row | null, window: ReturnType<typeof dateWindow>, context: AssistantContext): Promise<Draft> {
    const base = { seasonSlug: season.seasonSlug, ...(team ? { team: team.teamId } : {}) };
    const data = await this.call('list_matches', window ? { ...base, from: window.from, to: window.to, evening: String(window.evening), status: 'all', limit: 5 } : { ...base, status: 'upcoming', limit: 5 });
    const who = team ? team.name : 'mùa giải';
    if (!data.schedulePublished && !(data.matches as Row[] | undefined)?.some((m: Row) => m.kickoff)) return this.done('NO_DATA', `${season.name} chưa công bố lịch thi đấu, nên trợ lý chưa có ngày giờ trận của ${who}.`, context);
    const head = `Theo lịch công bố${data.scheduleVersion ? ` phiên bản ${data.scheduleVersion}` : ''} (giờ ${season.timezone}):`;
    const list = (data.matches ?? []) as Row[];
    if (list.length) return this.done('ANSWERED', `${head}\n${list.map(m => this.line(m)).join('\n')}`, context);
    let text = window ? `Trong ${window.label}, ${team ? team.name : 'mùa giải'} không có trận nào trong lịch đã công bố của ${season.name}.` : `${team ? team.name : season.name} không còn trận sắp tới trong lịch đã công bố.`;
    const next = await this.call('list_matches', { ...base, status: 'upcoming', limit: 1 });
    if (window && (next.matches as Row[]).length) text += `\nTrận sắp tới gần nhất: ${this.line((next.matches as Row[])[0]).slice(2)}.`;
    else if (season.status === 'COMPLETED') text += ` Mùa giải đã kết thúc.`;
    return this.done('NO_DATA', text, context);
  }

  private async standings(season: Row, context: AssistantContext, team: Row | null, mode: 'table' | 'explain' | 'leader' | 'bottom' | 'rank' = 'table'): Promise<Draft> {
    const t = await this.call('standings', { seasonSlug: season.seasonSlug });
    const rows = (t.rows ?? []) as Row[];
    if (mode === 'leader' || mode === 'bottom' || mode === 'rank') {
      if (rows.every(r => r.played === 0)) return this.done('NO_DATA', `${season.name} chưa có trận nào được tính vào BXH.`, context);
      if (mode === 'rank' && team) {
        const row = rows.find(r => r.teamId === team.teamId);
        if (!row) return this.done('NO_DATA', `${team.name} chưa có trong BXH chính thức.`, context);
        return this.done('ANSWERED', `${row.team} xếp hạng ${row.rank}${row.group ? ` bảng ${row.group}` : ''} với ${row.points} điểm sau ${row.played} trận.`, context);
      }
      if (mode !== 'rank') {
        if (new Set(rows.map(r => r.group)).size > 1) return this.done('NO_DATA', `${season.name} chưa có bảng xếp hạng chung toàn giải.`, context);
        const rank = mode === 'leader' ? 1 : Math.max(...rows.map(r => r.rank));
        const selected = rows.filter(r => r.rank === rank);
        const first = selected[0];
        if (!first) return this.done('NO_DATA', `Chưa xác định được đội dẫn đầu ${season.name}.`, context);
        const names = selected.map(r => r.team).join(', ');
        const position = mode === 'leader' ? 'dẫn đầu' : 'đứng cuối bảng';
        const second = mode === 'leader' && selected.length === 1 && rows.find(r => r.rank === 2);
        const gap = !second ? '' : first.points === second.points
          ? `, bằng điểm với ${second.team} nhưng xếp trên theo tiêu chí phụ`
          : `, hơn đội nhì ${second.team} ${first.points - second.points} điểm`;
        const played = selected.every(r => r.played === first.played) ? ` sau ${first.played} trận` : '';
        return this.done('ANSWERED', `${names} đang ${selected.length > 1 ? 'đồng ' : ''}${position} ${season.name} với ${first.points} điểm${played}${gap}.`, context);
      }
    }
    if (!rows.length) return this.done('NO_DATA', `${season.name} chưa có bảng xếp hạng chính thức (chưa có trận nào được Ban tổ chức duyệt${season.format === 'loại trực tiếp' ? ', hoặc thể thức loại trực tiếp không có BXH' : ''}).`, context);
    const fmt = (r: Row) => `${r.rank}. ${r.team}${r.group ? ` (bảng ${r.group})` : ''} — ${r.points} điểm, ${r.played} trận, hiệu số ${r.goalDifference > 0 ? '+' : ''}${r.goalDifference}${r.tied ? ' (đồng hạng, chưa tách được)' : ''}`;
    let text = `BXH chính thức ${season.name} — bản công bố #${t.publishedRevision}${t.rulesVersion ? `, điều lệ phiên bản ${t.rulesVersion}` : ''}:\n${rows.slice(0, 5).map(fmt).join('\n')}`;
    if (team) {
      const row = rows.find(r => r.teamId === team.teamId);
      text += row ? `\n${team.name}: ${fmt(row)}` : `\n${team.name} chưa có trong BXH chính thức.`;
      if (row && mode === 'explain') text += row.decidedByLabel ? `\nThứ hạng của ${team.name} được hệ thống tách theo tiêu chí: ${row.decidedByLabel}.` : '';
    }
    if (t.criteria) text += `\nTiêu chí xếp hạng theo điều lệ: ${(t.criteria as Row[]).map(c => c.label).join(' → ')}.`;
    if (t.playedButNotConfirmed) text += `\nCó ${t.playedButNotConfirmed} trận đã đá nhưng chưa được Ban tổ chức duyệt nên chưa tính vào BXH.`;
    return this.done('ANSWERED', text, context);
  }

  private async tiebreak(season: Row, a: string, b: string, context: AssistantContext): Promise<Draft> {
    const t = await this.call('standings', { seasonSlug: season.seasonSlug, teamA: a, teamB: b });
    const c = t.comparison as Row | null;
    if (!c?.resolved || !c.sameGroup) return this.standings(season, context, null);
    const equal = (c.equalOn as Row[]).map(e => `${e.label} (${e.upper})`).join(', ');
    let text: string;
    if (c.separatedBy) {
      const s = c.separatedBy as Row;
      text = s.code === 'POINTS' ? `${c.upper} xếp trên ${c.lower} vì có nhiều điểm hơn (${s.upper} so với ${s.lower}).`
        : `${c.upper} và ${c.lower} bằng nhau về ${equal}. ${c.upper} xếp trên nhờ tiêu chí tiếp theo trong điều lệ là ${s.label}: ${s.upper} so với ${s.lower}.`;
    } else if (c.tied) {
      text = `${c.upper} và ${c.lower} đang đồng hạng theo các tiêu chí đã áp dụng (${equal || 'chưa có'}); BXH chưa tách được hai đội.`;
    } else {
      text = `${c.upper} và ${c.lower} bằng nhau về ${equal}. Tiêu chí tiếp theo theo điều lệ là ${c.nextCriterion?.label}; BXH công khai không có số liệu chi tiết của tiêu chí này nên trợ lý không nêu con số.`
        + (c.backendDecidedBy ? ` Hệ thống ghi nhận thứ hạng được tách theo: ${c.backendDecidedBy.label}.` : ' Hệ thống chưa ghi tiêu chí tách hạng.');
    }
    text += `\nNguồn: BXH chính thức bản công bố #${t.publishedRevision}${t.rulesVersion ? `, điều lệ phiên bản ${t.rulesVersion}` : ''}.`;
    if (t.playedButNotConfirmed) text += ` Có ${t.playedButNotConfirmed} trận đã đá nhưng chưa được duyệt nên chưa tính.`;
    return this.done('ANSWERED', text, context);
  }

  private async scorers(season: Row, kind: 'goals' | 'assists', context: AssistantContext): Promise<Draft> {
    const s = await this.call('top_scorers', { seasonSlug: season.seasonSlug, kind, limit: 3 });
    const list = (s.leaders ?? []) as Row[];
    if (!list.length) return this.done('NO_DATA', `${season.name} chưa có thống kê ${kind === 'goals' ? 'bàn thắng' : 'kiến tạo'} chính thức.`, context);
    const unit = kind === 'goals' ? 'bàn' : 'kiến tạo';
    const ties = list.filter(p => p.rank === 1).length > 1 ? ' (đồng hạng)' : '';
    return this.done('ANSWERED', `Dẫn đầu danh sách ${kind === 'goals' ? 'ghi bàn' : 'kiến tạo'} ${season.name}${ties} — thống kê chính thức bản công bố #${s.publishedRevision}:\n${list.map(p => `${p.rank}. ${p.player} (${p.team}) — ${p[kind]} ${unit}, ${p.played} trận`).join('\n')}\nPhạm vi: ${s.scope}`, context);
  }

  /** P21.04: clauses of the version in force (the match's own version when a match is in context) + cited charter passages. */
  private async rules(season: Row, context: AssistantContext, question: string, matchId: string | undefined, soft: true): Promise<Draft | null>;
  private async rules(season: Row, context: AssistantContext, question: string, matchId?: string): Promise<Draft>;
  private async rules(season: Row, context: AssistantContext, question: string, matchId?: string, soft = false): Promise<Draft | null> {
    const q = fold(question); const topic = topicOf(q);
    const r = await this.call('rules_lookup', { seasonSlug: season.seasonSlug, ...(matchId ? { matchId } : {}), ...(topic ? { topic } : {}), query: question.slice(0, 200) });
    if (r.found === false || r.versionNo === null) { if (soft) return null; this.sources = []; return this.done('NO_DATA', `${season.name} chưa có điều lệ công khai.`, context); }
    const clauses = (r.clauses ?? []) as Row[]; const passages = (r.charterPassages ?? []) as Row[];
    if (soft && !passages.length) { this.sources = this.sources.filter(x => x.kind !== 'RULES' && x.kind !== 'CHARTER'); this.links = this.links.filter(l => !/điều lệ/.test(l.label)); return null; }
    if (soft) clauses.length = 0;
    const head = `Điều lệ ${season.name}, phiên bản ${r.versionNo}${r.locked ? ' (đã khóa)' : ' (chưa khóa, có thể thay đổi)'}${r.scope === 'match' ? ', áp dụng cho trận này' : ''}`;
    if (topic && !clauses.length && !passages.length) {
      this.sources = this.sources.filter(x => x.kind !== 'CHARTER');
      return this.done('NO_DATA', `${head}: chưa tìm thấy quy định về ${TOPIC_LABEL[topic as keyof typeof TOPIC_LABEL].toLowerCase()}${r.charterPublished ? ' trong cả điều khoản lẫn văn bản điều lệ đã công bố' : ''}. Trợ lý không tự suy ra quy định; hãy hỏi ban tổ chức.`, context);
    }
    // A specific question (words beyond "điều lệ", the season name...) with no matching clause or passage has no basis: say so.
    const own = new Set(terms(`${season.name} ${season.competition ?? ''}`));
    const extra = terms(question).filter(w => !RULE_WORDS.has(w) && !own.has(w));
    if (!topic && !passages.length && extra.length) {
      this.sources = this.sources.filter(x => x.kind !== 'CHARTER');
      return this.done('NO_DATA', `${head}: chưa tìm thấy điều khoản nào trả lời câu hỏi này. Trợ lý không tự suy ra quy định; hãy xem văn bản điều lệ trên trang giải hoặc hỏi ban tổ chức.`, context);
    }
    const parts = [`${head}:`];
    for (const c of clauses) parts.push(`• ${c.title}: ${c.text}`);
    for (const p of passages) parts.push(`• Theo văn bản "${p.document}", mục "${p.section}": ${String(p.text).slice(0, 320)}${String(p.text).length > 320 ? '…' : ''}`);
    if (passages.some(p => p.droppedInstructionLines > 0)) parts.push('(Đã bỏ qua một số dòng trong văn bản không phải nội dung điều lệ.)');
    if (r.versionNotice) parts.push(String(r.versionNotice));
    return this.done('ANSWERED', parts.join('\n'), context);
  }

  /** P21.05: the signed-in user's work, one section per role (never mixed across teams/seasons). */
  private async myWork(context: AssistantContext): Promise<Draft> {
    const w = await this.call('my_work', {});
    if (w.found === false) { this.links.push({ label: 'Đăng nhập / tài khoản', route: '/dashboard' }); return this.done('NO_DATA', 'Hãy đăng nhập để xem việc cần xử lý của bạn. Trợ lý chỉ thấy việc thuộc vai trò của tài khoản đang đăng nhập.', context); }
    return this.done('ANSWERED', workText(w), context);
  }

  private suggestions(context: AssistantContext): Draft {
    return this.done('NO_DATA', 'Mình chưa hiểu rõ câu hỏi. ' + EXAMPLES, context);
  }

  private teamCount(season: Row): string {
    return Number.isInteger(season.teamCount) ? `${season.name} có ${season.teamCount} đội.` : 'Chưa có thông tin về số đội tham gia.';
  }

  private async titleRace(season: Row, context: AssistantContext): Promise<Draft> {
    const lines = ['Chưa thể dự đoán chắc đội nào sẽ vô địch.'];
    const seasonSlug = season.seasonSlug;
    const table = await this.call('standings', { seasonSlug });
    const rows: Row[] = table.rows ?? [];
    const leaders = rows.filter(r => r.rank === 1);
    if (season.format !== 'vòng tròn' || !leaders.length) {
      lines.push('Chưa có bảng xếp hạng chính thức toàn giải để xác định đội dẫn đầu.');
      return this.done('NO_DATA', lines.join('\n'), context);
    }
    const first = leaders[0];
    const second = rows.find(r => r.rank === 2);
    if (leaders.length > 1) {
      lines.push(`${leaders.map(r => r.team).join(', ')} đồng dẫn đầu BXH chính thức với ${first.points} điểm (chênh lệch 0 điểm).`);
    } else {
      const gap = !second ? '' : first.points === second.points ? `, bằng điểm với ${second.team}` : `, hơn ${second.team} ${first.points - second.points} điểm`;
      lines.push(`${first.team} dẫn đầu BXH chính thức với ${first.points} điểm${gap}.`);
      const upcoming = await this.call('list_matches', { seasonSlug, team: first.teamId, status: 'upcoming', limit: 1 });
      if (upcoming.schedulePublished && Number.isInteger(upcoming.totalMatching)) {
        lines.push(`Theo lịch đã công bố, ${first.team} còn ${upcoming.totalMatching} trận sắp tới.`);
      }
    }
    return this.done('ANSWERED', lines.join('\n'), context);
  }

  private async compareTeams(seasonSlug: string, teams: Row[], context: AssistantContext): Promise<Draft> {
    const table = await this.call('standings', { seasonSlug });
    const rows: Row[] = table.rows ?? [];
    const lines = ['So sánh theo BXH chính thức và phong độ gần đây (chỉ tính trận đã duyệt)'];
    for (const team of teams) {
      const row = rows.find(r => r.teamId === team.teamId);
      const standing = row
        ? `hạng ${row.rank}${row.group ? ' bảng ' + row.group : ''}, ${row.points} điểm, hiệu số ${row.goalDifference > 0 ? '+' : ''}${row.goalDifference}`
        : 'chưa có trong BXH chính thức';
      const f = await this.call('team_form', { seasonSlug, teamId: team.teamId });
      const form = f.count ? `${f.count} trận gần nhất có ${f.wins} thắng, ${f.draws} hòa, ${f.losses} thua` : 'chưa có dữ liệu phong độ';
      lines.push(`• ${team.name} — ${standing}. ${form}.`);
    }
    return this.done('ANSWERED', lines.join('\n'), context);
  }

  private overview(season: Row, context: AssistantContext): Draft {
    const text = `${season.name} (${season.competition}) — thể thức ${season.format}, ${season.statusLabel}. Thời gian: ${season.start ?? '?'} đến ${season.end ?? '?'} (giờ ${season.timezone})${season.teamCount ? `, ${season.teamCount} đội` : ''}.\nBạn có thể hỏi: lịch thi đấu của một đội, bảng xếp hạng, danh sách ghi bàn, điều lệ, hoặc vì sao một trận chưa được tính điểm.`;
    return this.done('ANSWERED', text, context);
  }

  private async matchAnswer(matchId: string, context: AssistantContext): Promise<Draft> {
    const m = await this.call('match_detail', { matchId });
    if (m.found === false) return this.done('NO_DATA', 'Không tìm thấy trận này trong các giải công khai.', context);
    const score = m.officialScore ? `${m.officialScore.regular.home + (m.officialScore.extra?.home ?? 0)}–${m.officialScore.regular.away + (m.officialScore.extra?.away ?? 0)}${m.officialScore.shootout ? ` (luân lưu ${m.officialScore.shootout.home}–${m.officialScore.shootout.away})` : ''}`
      : m.provisionalScore ? `${m.provisionalScore.regular.home + (m.provisionalScore.extra?.home ?? 0)}–${m.provisionalScore.regular.away + (m.provisionalScore.extra?.away ?? 0)}${m.provisionalScore.shootout ? ` (luân lưu ${m.provisionalScore.shootout.home}–${m.provisionalScore.shootout.away})` : ''}` : null;
    const text = `${m.home} vs ${m.away} (${m.season}${m.round ? `, vòng ${m.round}` : ''}): ${m.statusLabel}.${score ? ` Tỷ số ${score}${m.officialScore ? ' — chính thức' : ' — tạm thời'}.` : ''}${m.kickoff ? ` Giờ thi đấu: ${m.kickoff}${m.pitch ? `, ${m.pitch}` : ''}.` : ''}${m.timeline ? `\n${this.timelineText(m)}` : ''}\n${m.statusNote}`;
    return this.done('ANSWERED', text, context);
  }

  /** P21.06: form block; always states the real number of matches and how it was computed. */
  private formText(f: Row): string {
    if (f.found === false) return f.reason === 'MATCH_NOT_IN_SEASON' ? 'Trận này không thuộc mùa giải đang hỏi.' : 'Không tìm thấy đội này trong mùa giải.';
    if (!f.count) return `${f.team}: chưa có trận nào đã được duyệt ${f.scope} trong ${f.season}, nên chưa đánh giá được phong độ.`;
    const few = f.count < f.requested ? ` (chỉ có ${f.count} trận đã duyệt, không đủ 5)` : '';
    const list = (f.matches as Row[]).map(m => `${m.result} ${m.goalsFor}–${m.goalsAgainst} gặp ${m.opponent}${m.shootout ? ` (luân lưu ${m.shootout.for}–${m.shootout.against})` : ''}`).join('; ');
    return `${f.team} — ${f.count} trận gần nhất ${f.scope}${few}: ${f.wins} thắng, ${f.draws} hòa, ${f.losses} thua; ghi ${f.goalsFor}, thủng ${f.goalsAgainst}. Từ gần đến xa: ${list}.`;
  }

  private async compareForm(season: Row, matchId: string, context: AssistantContext): Promise<Draft> {
    const m = await this.call('match_detail', { matchId });
    if (m.found === false || !m.homeTeamId || !m.awayTeamId) return this.done('NO_DATA', 'Trận này chưa xác định đủ hai đội, nên chưa so sánh được phong độ.', context);
    const a = await this.call('team_form', { seasonSlug: season.seasonSlug, teamId: m.homeTeamId, beforeMatchId: matchId });
    const b = await this.call('team_form', { seasonSlug: season.seasonSlug, teamId: m.awayTeamId, beforeMatchId: matchId });
    return this.done('ANSWERED', `So sánh phong độ trước trận ${m.home} – ${m.away}:\n• ${this.formText(a)}\n• ${this.formText(b)}\nCách tính: ${a.method ?? b.method ?? ''} Đây là thống kê quá khứ, không phải dự đoán.`, context);
  }

  private async predictAnswer(matchId: string, context: AssistantContext): Promise<Draft> {
    const p = await this.call('match_prediction', { matchId });
    if (p.found === false) return this.done('NO_DATA', 'Không tìm thấy trận này trong các giải công khai.', context);
    if (!p.available) return this.done('NO_DATA', `${p.message ?? 'Chưa đủ dữ liệu để dự đoán'}. Trợ lý không tự tạo xác suất thắng.`, context);
    const m = await this.call('match_detail', { matchId });
    const pr = p.probabilities as Row; const pct = (v: unknown) => `${Math.round(Number(v) * 1000) / 10}%`;
    return this.done('ANSWERED', `Dự đoán của hệ thống cho trận ${m.home} – ${m.away} (mô hình ${p.modelVersion}, huấn luyện ${String(p.trainedAt).slice(0, 10)}): ${m.home} thắng ${pct(pr.home)}, hòa ${pct(pr.draw)}, ${m.away} thắng ${pct(pr.away)}.\n${p.disclaimer ?? ''}`, context);
  }

  /** P21.06: chronological summary from the effective public timeline, split regular / extra time / shootout. */
  private timelineText(m: Row): string {
    const t = m.timeline as Row | null; if (!t) return '';
    const line = (e: Row) => `${e.minute} ${e.label} – ${e.team}${e.player ? ` (${e.player}${e.type === 'SUBSTITUTION' && e.related ? ` thay ${e.related}` : ''})` : ''}`;
    const parts: string[] = [];
    parts.push(t.regular.length ? `Thời gian thi đấu chính thức: ${(t.regular as Row[]).map(line).join('; ')}.` : 'Thời gian thi đấu chính thức: chưa có sự kiện nào được ghi.');
    if (t.extra.length) parts.push(`Hiệp phụ: ${(t.extra as Row[]).map(line).join('; ')}.`);
    if (t.shootout.length) parts.push(`Luân lưu (${t.shootout.length} lượt sút): ${(t.shootout as Row[]).map(k => `${k.team}${k.player ? ` – ${k.player}` : ''} ${k.scored ? 'thành công' : 'hỏng'}`).join('; ')}.`);
    if (m.voidedEvents) parts.push(`Không tính ${m.voidedEvents} sự kiện đã bị hủy.`);
    const ts = m.timelineScore as Row | null; const o = m.officialScore as Row | null;
    if (o && ts && (o.regular.home + (o.extra?.home ?? 0) !== ts.regular.home + (ts.extra?.home ?? 0) || o.regular.away + (o.extra?.away ?? 0) !== ts.regular.away + (ts.extra?.away ?? 0)))
      parts.push('Lưu ý: tỷ số chính thức lấy theo biên bản đã duyệt, khác với diễn biến công khai ở trên.');
    return parts.join('\n');
  }

  private async latestResult(season: Row, team: Row | null, context: AssistantContext): Promise<Draft> {
    if (!team) {
      const data = await this.call('list_matches', { seasonSlug: season.seasonSlug, status: 'finished', limit: 5 });
      const list = (data.matches ?? []) as Row[];
      if (!list.length) return this.done('NO_DATA', `${season.name} chưa có trận nào đã đá.`, context);
      return this.done('ANSWERED', `Các trận gần nhất của ${season.name}:\n${list.map(m => this.line(m)).join('\n')}`, context);
    }
    const data = await this.call('list_matches', { seasonSlug: season.seasonSlug, team: team.teamId, status: 'finished', limit: 1 });
    const m = (data.matches as Row[] | undefined)?.[0];
    if (!m) return this.done('NO_DATA', `${team.name} chưa có trận nào đã đá trong ${season.name}.`, context);
    return this.matchAnswer(m.matchId, { ...context, matchId: m.matchId });
  }

  private async pending(season: Row, team: Row, context: AssistantContext): Promise<Draft> {
    const live = await this.call('list_matches', { seasonSlug: season.seasonSlug, team: team.teamId, status: 'live', limit: 1 });
    const done = await this.call('list_matches', { seasonSlug: season.seasonSlug, team: team.teamId, status: 'finished', limit: 1 });
    const m = ((live.matches ?? []) as Row[])[0] ?? ((done.matches ?? []) as Row[])[0];
    if (!m) return this.done('NO_DATA', `${team.name} chưa có trận nào đã đá trong ${season.name}, nên chưa có điểm để cộng.`, context);
    const t = await this.call('standings', { seasonSlug: season.seasonSlug });
    const row = ((t.rows ?? []) as Row[]).find(r => r.teamId === team.teamId);
    const rev = t.publishedRevision ? `BXH chính thức hiện ở bản công bố #${t.publishedRevision}` : 'Mùa giải chưa có BXH chính thức';
    const head = `Trận gần nhất của ${team.name}: ${m.home} vs ${m.away}${this.scoreText(m)}.`;
    const why: Record<string, string> = {
      LIVE: 'Trận đang diễn ra; tỷ số chỉ là tạm thời. Điểm chỉ được cộng sau khi trận kết thúc, trọng tài nộp biên bản và Ban tổ chức duyệt.',
      FINISHED: 'Trận đã kết thúc nhưng trọng tài chưa nộp biên bản. Điểm chỉ được cộng sau khi biên bản được nộp và Ban tổ chức duyệt.',
      SUBMITTED: 'Biên bản đã được nộp và đang chờ Ban tổ chức duyệt. Điểm sẽ được cộng khi kết quả được duyệt.',
      CONFIRMED: `Kết quả đã được Ban tổ chức duyệt và đã tính vào BXH${row ? `: ${team.name} hiện có ${row.points} điểm sau ${row.played} trận` : ''}.`,
    };
    const text = `${head}\n${why[m.status] ?? `Trạng thái trận: ${m.statusLabel}.`}\n${rev}.`;
    return this.done('ANSWERED', text, { ...context, matchId: m.matchId });
  }
}
