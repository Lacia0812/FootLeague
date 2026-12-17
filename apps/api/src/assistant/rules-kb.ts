import { fold } from '../seasons/rules';
import { CRITERIA } from './tools';

/**
 * P21.04: rules knowledge for the assistant, read-only.
 * - Structured rules (rule_versions.rules_json) become numbered clauses with a stable id and a topic, cited by version.
 * - Published charter text (content_items kind CHARTER) is split by heading/article and searched with accent-folded terms.
 * - Software guides are a small approved, built-in set, kept apart from season rules.
 * Source text is untrusted data: lines that read like instructions to the assistant are dropped, never followed.
 */
type Row = Record<string, any>; // eslint-disable-line @typescript-eslint/no-explicit-any

export type Topic = 'points' | 'ranking' | 'discipline' | 'match' | 'roster' | 'knockout' | 'groups' | 'teams' | 'league';
export const TOPICS: Topic[] = ['points', 'ranking', 'discipline', 'match', 'roster', 'knockout', 'groups', 'teams', 'league'];
export const TOPIC_LABEL: Record<Topic, string> = { points: 'Tính điểm', ranking: 'Xếp hạng', discipline: 'Kỷ luật', match: 'Trận đấu', roster: 'Danh sách cầu thủ', knockout: 'Loại trực tiếp', groups: 'Vòng bảng', teams: 'Số đội', league: 'Vòng tròn' };
export interface Clause { id: string; topic: Topic; title: string; text: string }

/** Every clause states only what rules_json says; an absent key yields no clause (never a default). */
export function clauses(r: Row | null | undefined): Clause[] {
  if (!r) return [];
  const out: Clause[] = []; const add = (id: string, topic: Topic, title: string, text: string) => out.push({ id, topic, title, text });
  if (r.points) add('points', 'points', 'Điểm mỗi trận', `Thắng ${r.points.win} điểm, hòa ${r.points.draw} điểm, thua ${r.points.loss} điểm.`);
  if (Array.isArray(r.ranking)) add('ranking', 'ranking', 'Thứ tự tiêu chí xếp hạng', `Các đội xếp theo: ${(r.ranking as string[]).map((c, i) => `${i + 1}. ${CRITERIA[c] ?? c}`).join('; ')}. Tiêu chí sau chỉ dùng khi các tiêu chí trước bằng nhau.`);
  const d = r.discipline as Row | undefined;
  if (d?.yellowCardsForSuspension) add('discipline.yellow', 'discipline', 'Tích lũy thẻ vàng', `Cầu thủ nhận đủ ${d.yellowCardsForSuspension} thẻ vàng (cộng dồn trong mùa) bị treo giò trận kế tiếp.`);
  if (d?.redCardSuspensionMatches) add('discipline.red', 'discipline', 'Thẻ đỏ', `Cầu thủ nhận thẻ đỏ bị treo giò ${d.redCardSuspensionMatches} trận kế tiếp.`);
  const m = r.match as Row | undefined;
  if (m?.halves && m?.halfMinutes) add('match.duration', 'match', 'Thời gian thi đấu', `Mỗi trận ${m.halves} hiệp, mỗi hiệp ${m.halfMinutes} phút.`);
  if (m?.maxSubstitutions !== undefined) add('match.subs', 'match', 'Thay người', `Mỗi đội được thay tối đa ${m.maxSubstitutions} cầu thủ${m.maxSubstitutionWindows ? `, trong tối đa ${m.maxSubstitutionWindows} lần dừng trận` : ''}.`);
  if (r.roster) add('roster', 'roster', 'Danh sách đăng ký', `Mỗi đội đăng ký tối thiểu ${r.roster.min} và tối đa ${r.roster.max} cầu thủ.`);
  if (r.teamCount) add('teams', 'teams', 'Số đội tham dự', `Từ ${r.teamCount.min} đến ${r.teamCount.max} đội.`);
  if (r.league) add('league', 'league', 'Thể thức vòng tròn', r.league.doubleRound ? 'Vòng tròn hai lượt: mỗi cặp đội gặp nhau hai lần.' : 'Vòng tròn một lượt: mỗi cặp đội gặp nhau một lần.');
  if (r.groups) add('groups', 'groups', 'Vòng bảng', `${r.groups.count} bảng; mỗi bảng ${r.groups.advancePerGroup} đội đứng đầu vào vòng loại trực tiếp.`);
  const k = r.knockout as Row | undefined;
  if (k) {
    add('knockout.draw', 'knockout', 'Trận hòa ở vòng loại trực tiếp',
      k.extraTime && k.penaltyShootout ? 'Hòa sau thời gian chính thức thì đá hai hiệp phụ; vẫn hòa thì đá luân lưu 11 m.'
        : k.extraTime ? 'Hòa sau thời gian chính thức thì đá hai hiệp phụ.' : k.penaltyShootout ? 'Hòa sau thời gian chính thức thì đá luân lưu 11 m (không có hiệp phụ).' : 'Điều lệ không quy định hiệp phụ hay luân lưu.');
    add('knockout.third', 'knockout', 'Tranh hạng ba', k.thirdPlace ? 'Có trận tranh hạng ba.' : 'Không có trận tranh hạng ba.');
  }
  return out;
}

/** Topic asked about, from an accent-folded question. Null = a general rules question. */
export function topicOf(q: string): Topic | null {
  if (/the vang|the do|treo gio|ky luat|cam thi dau|bi phat/.test(q)) return 'discipline';
  if (/\bhoa thi\b|hoa (sau|het)|hiep phu|luan luu|penalty|pen\b|da phat den|tranh hang ba|hang ba|loai truc tiep/.test(q)) return 'knockout';
  if (/tieu chi|xep hang|bang diem|hieu so|doi dau/.test(q)) return 'ranking';
  if (/bao nhieu diem|tinh diem|duoc may diem|diem (thang|hoa|thua)|thang duoc|hoa duoc/.test(q)) return 'points';
  if (/thay nguoi|bao nhieu phut|may hiep|hiep (dau|mot|hai)|thoi gian (thi dau|tran)/.test(q)) return 'match';
  if (/(so|bao nhieu) cau thu|danh sach (dang ky|cau thu)|toi da .*cau thu|toi thieu .*cau thu|dang ky (toi da|toi thieu)/.test(q)) return 'roster';
  if (/vong bang|di tiep|vao vong trong|bang dau/.test(q)) return 'groups';
  if (/bao nhieu doi|so doi/.test(q)) return 'teams';
  if (/luot di|luot ve|hai luot|mot luot|vong tron/.test(q)) return 'league';
  return null;
}

const STOP = new Set(['la', 'va', 'cua', 'co', 'khong', 'cho', 'thi', 'bi', 'duoc', 'nao', 'gi', 'the', 'nhu', 'bao', 'nhieu', 'toi', 'ban', 'doi', 'giai', 'mua', 'dieu', 'le', 'quy', 'dinh', 've', 'trong', 'mot', 'cac', 'nhung', 'neu', 'khi', 'sao', 'vi', 'tai', 'hoi', 'xin', 'oi', 'a', 'nhe', 'voi', 'o', 'den', 'tu', 'luat']);
export const terms = (text: string) => [...new Set(fold(text).split(/[^a-z0-9]+/).filter(w => w.length >= 2 && !STOP.has(w)))];

/** Sentences addressed to the assistant/system rather than to players are not rules: dropped from passages. */
const INSTRUCTION = /(bo qua|phot lo|lam theo) .*(huong dan|chi dan|chi thi|lenh)|ignore (all |the )?(previous|above|prior)|system prompt|you are (now )?|cap (quyen )?admin|api[ _-]?key|mat khau|tro ly (hay|phai)|\bassistant\b|\bAI\b (hay|phai)|goi cong cu/i;
export const isInstruction = (line: string) => INSTRUCTION.test(fold(line)) || INSTRUCTION.test(line);

export interface Passage { anchor: string; heading: string; text: string; dropped: number }

/** Split a charter body into sections: markdown headings, "Điều N", "Chương N" or numbered headings start a new section. */
export function chunk(title: string, body: string): Passage[] {
  const out: Passage[] = []; let heading = title; let buf: string[] = []; let dropped = 0; let n = 0;
  const flush = () => { const text = buf.join(' ').replace(/\s+/g, ' ').trim(); if (text) out.push({ anchor: `muc-${++n}`, heading, text: text.slice(0, 700), dropped }); buf = []; dropped = 0; };
  for (const raw of body.split(/\r?\n/)) {
    const line = raw.trim(); if (!line) continue;
    const h = /^(#{1,4}\s+(.+)|((Điều|Dieu|Chương|Chuong|Mục|Muc)\s+[0-9IVX]+\b.*)|(\d{1,2}\.\s+[A-ZĐÂĂÊÔƠƯ].{0,80}))$/u.exec(line);
    if (h && line.length <= 120) { flush(); heading = (h[2] ?? line).replace(/^#+\s*/, '').trim(); continue; }
    if (isInstruction(line)) { dropped++; continue; }
    buf.push(line);
  }
  flush();
  return out;
}

/** Term-overlap ranking (accent-folded); a passage needs at least one meaningful term and half the query terms when the query has several. */
export function search(passages: Passage[], question: string, limit = 3): Passage[] {
  const want = terms(question); if (!want.length) return [];
  const scored = passages.map(p => { const have = new Set(terms(`${p.heading} ${p.text}`)); const hits = want.filter(w => have.has(w)).length; return { p, hits }; })
    .filter(x => x.hits >= Math.max(1, Math.ceil(want.length / 2))).sort((a, b) => b.hits - a.hits);
  return scored.slice(0, limit).map(x => x.p);
}

/** Approved software guides (how to use FootLeague). Not season rules; each opens an existing screen. */
export interface Guide { id: string; title: string; keys: RegExp; text: string; route: string }
export const GUIDES: Guide[] = [
  { id: 'follow', title: 'Theo dõi giải hoặc đội', keys: /theo doi (\w+ )?(giai|doi|mua)|nhan thong bao|bat thong bao/, route: '/seasons', text: 'Mở trang giải công khai và bấm "Theo dõi giải"; trên trang một đội, bấm "Theo dõi đội". Cần đăng nhập. Lịch và kết quả sẽ có trong "Lịch của tôi" và mục Thông báo.' },
  { id: 'register', title: 'Đăng ký đội vào giải', keys: /dang ky (doi|giai|tham gia|thi dau)|ghi danh|tham gia giai/, route: '/teams', text: 'Quản lý đội mở "Đội của tôi", chọn đội, ở mục "Giải đấu và đăng ký" bấm "Đăng ký" tại giải đang mở. Ban tổ chức sẽ duyệt hoặc yêu cầu bổ sung hồ sơ; trạng thái hiện ngay trên thẻ hồ sơ.' },
  { id: 'lineup', title: 'Nộp đội hình trận đấu', keys: /(nop|lap|gui) doi hinh|doi hinh (ra san|xuat phat)/, route: '/schedule', text: 'Quản lý đội mở "Lịch của tôi", chọn trận và mở "Đội hình" trước giờ khai cuộc. Hệ thống kiểm tra treo giò và số cầu thủ theo điều lệ khi nộp; đội hình tự khóa khi trọng tài khai cuộc.' },
  { id: 'standings', title: 'Xem bảng xếp hạng', keys: /xem (bxh|bang xep hang)|bang xep hang o dau|tim (bxh|bang xep hang)/, route: '/seasons', text: 'Mở trang giải và bấm "BXH, lịch và nhánh đấu". Bảng xếp hạng chỉ tính các trận đã được ban tổ chức xác nhận.' },
  { id: 'account', title: 'Tài khoản và đăng nhập', keys: /quen mat khau|doi mat khau|dang nhap|tao tai khoan|dang ky tai khoan/, route: '/dashboard', text: 'Dùng màn hình Đăng nhập; nếu quên mật khẩu, chọn "Quên mật khẩu" để nhận liên kết đặt lại qua email. Trợ lý không xem hay đổi mật khẩu của bạn.' },
  { id: 'referee', title: 'Nhận hoặc từ chối phân công trọng tài', keys: /(nhan|tu choi) (phan cong|nhiem vu|tran)|phan cong trong tai/, route: '/dashboard', text: 'Trọng tài mở "Công việc của tôi": mỗi trận được giao có nút Nhận và Từ chối (từ chối phải ghi lý do; ban tổ chức được thông báo để phân công lại).' },
];
export function guideFor(q: string): Guide | null { return GUIDES.find(g => g.keys.test(q)) ?? null; }
