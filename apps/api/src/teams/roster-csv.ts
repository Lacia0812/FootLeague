import { AuthError } from '../auth/input';
import { fold } from '../seasons/rules';

/** FR-11 limits. The JSON body parser already caps requests at ~100 kB; these are the documented business caps. */
export const IMPORT_LIMITS = { maxBytes: 64 * 1024, maxRows: 100, maxColumns: 12 };
export const POSITIONS = ['GK', 'DEF', 'MID', 'FWD', 'FIELD'];

const fileError = (code: string, message: string, status = 422) => new AuthError(code, message, status, { csv: [message] });

/** Executable/binary signatures that must never be accepted as a "CSV". Compared on the decoded text prefix. */
const MAGIC: [string, string][] = [['MZ', 'Windows executable'], ['\u007fELF', 'ELF executable'], ['PK', 'ZIP/Office archive'], ['%PDF', 'PDF document'], ['#!', 'script'], ['\u0089PNG', 'PNG image'], ['GIF8', 'GIF image'], ['ÿØÿ', 'JPEG image'], ['Êþº¾', 'Java class / Mach-O']];
/** A high surrogate without a following low one, or a low surrogate without a preceding high one (no `u` flag so code units are matched). */
const LONE_SURROGATE = /[\ud800-\udbff](?![\udc00-\udfff])|(?<![\ud800-\udbff])[\udc00-\udfff]/;
const CONTENT_TYPES = ['text/csv', 'text/plain', 'application/csv', 'application/vnd.ms-excel', 'text/comma-separated-values'];

/** Rejects binary/executable/oversize input and returns clean text (BOM removed). Throws AuthError (413/415/422). */
export function checkFile(csv: unknown, fileName?: unknown, contentType?: unknown): string {
  if (typeof csv !== 'string') throw fileError('INVALID_INPUT', 'csv must be a string', 400);
  if (fileName !== undefined && fileName !== null) {
    if (typeof fileName !== 'string' || fileName.length > 200 || !/\.(csv|txt)$/i.test(fileName.trim())) throw fileError('UNSUPPORTED_FILE_TYPE', 'Only .csv or .txt files are accepted', 415);
    // The name is stored in a text column: PostgreSQL rejects NUL and (inside jsonb/UTF-8) lone surrogates, so refuse them up front instead of failing with a 5xx.
    // eslint-disable-next-line no-control-regex -- detecting control characters on purpose
    if (/[\u0000-\u001f\u007f-\u009f]/.test(fileName) || LONE_SURROGATE.test(fileName)) throw fileError('UNSUPPORTED_FILE_TYPE', 'File name contains invalid characters', 415);
  }
  if (contentType !== undefined && contentType !== null) {
    const type = typeof contentType === 'string' ? contentType.split(';')[0].trim().toLowerCase() : '';
    if (!CONTENT_TYPES.includes(type)) throw fileError('UNSUPPORTED_FILE_TYPE', 'Content type must be text/csv or text/plain', 415);
  }
  // Lone UTF-16 surrogates cannot be stored as jsonb (22P02) and are not valid UTF-8 text.
  if (LONE_SURROGATE.test(csv)) throw fileError('INVALID_ENCODING', 'CSV must be valid UTF-8');
  if (Buffer.byteLength(csv, 'utf8') > IMPORT_LIMITS.maxBytes) throw fileError('FILE_TOO_LARGE', `CSV is larger than ${IMPORT_LIMITS.maxBytes / 1024} KB`, 413);
  const text = csv.charCodeAt(0) === 0xfeff ? csv.slice(1) : csv;
  if (!text.trim()) throw fileError('EMPTY_FILE', 'CSV is empty');
  const hit = MAGIC.find(([m]) => text.startsWith(m));
  if (hit) throw fileError('BINARY_CONTENT', `Executable or binary content is not accepted (${hit[1]})`);
  // eslint-disable-next-line no-control-regex -- detecting binary control characters on purpose
  if (/[\u0000-\u0008\u000b\u000c\u000e-\u001f\u007f]/.test(text)) throw fileError('BINARY_CONTENT', 'Binary control characters are not accepted');
  if (text.includes('�')) throw fileError('INVALID_ENCODING', 'CSV must be valid UTF-8');
  return text;
}

export interface CsvRecord { line: number; cells: string[] }

/** RFC 4180 style parser: quotes, doubled quotes, embedded delimiters and line breaks; delimiter "," or ";" detected from the first line. */
export function parseCsv(text: string): { delimiter: ',' | ';'; records: CsvRecord[] } {
  const firstLine = (() => { let q = false; let i = 0; for (; i < text.length; i++) { const ch = text[i]; if (ch === '"') q = !q; else if (!q && (ch === '\n' || ch === '\r')) break; } return text.slice(0, i); })();
  const count = (d: string) => { let q = false; let n = 0; for (const ch of firstLine) { if (ch === '"') q = !q; else if (!q && ch === d) n++; } return n; };
  const delimiter: ',' | ';' = count(';') > count(',') ? ';' : ',';
  const records: CsvRecord[] = []; let cells: string[] = []; let cell = ''; let quoted = false; let wasQuoted = false; let line = 1; let startLine = 1; let anyContent = false;
  const endCell = () => { cells.push(cell); cell = ''; wasQuoted = false; };
  const endRecord = () => { endCell(); if (anyContent || cells.length > 1 || cells[0] !== '') records.push({ line: startLine, cells }); cells = []; anyContent = false; };
  for (let i = 0; i < text.length; i++) {
    const ch = text[i];
    if (quoted) {
      if (ch === '"') { if (text[i + 1] === '"') { cell += '"'; i++; } else quoted = false; } else { if (ch === '\n') line++; cell += ch; }
      continue;
    }
    if (ch === '"' && cell === '' && !wasQuoted) { quoted = true; wasQuoted = true; anyContent = true; continue; }
    if (ch === delimiter) { endCell(); anyContent = true; continue; }
    if (ch === '\r' || ch === '\n') { if (ch === '\r' && text[i + 1] === '\n') i++; endRecord(); line++; startLine = line; continue; }
    if (wasQuoted) throw fileError('MALFORMED_CSV', `Unexpected character after a closing quote on line ${line}`);
    cell += ch; anyContent = true;
  }
  if (quoted) throw fileError('MALFORMED_CSV', 'A quoted field is not closed');
  if (anyContent || cell !== '' || cells.length) endRecord();
  return { delimiter, records };
}

const HEADER_ALIASES: Record<string, keyof RowFields> = {
  displayname: 'displayName', name: 'displayName', fullname: 'displayName', hoten: 'displayName', tencauthu: 'displayName', ten: 'displayName',
  shirtno: 'shirtNo', shirt: 'shirtNo', number: 'shirtNo', no: 'shirtNo', soao: 'shirtNo',
  position: 'position', vitri: 'position',
  birthdate: 'birthDate', dob: 'birthDate', dateofbirth: 'birthDate', ngaysinh: 'birthDate',
};
export interface RowFields { displayName: string | null; shirtNo: number | null; position: string | null; birthDate: string | null }
export type Field = keyof RowFields;

export function mapHeader(cells: string[]): Field[] {
  if (cells.length > IMPORT_LIMITS.maxColumns) throw fileError('INVALID_CSV_HEADER', `At most ${IMPORT_LIMITS.maxColumns} columns`);
  const mapped: Field[] = []; const unknown: string[] = [];
  for (const raw of cells) {
    const key = fold(raw).replace(/[^a-z0-9]/g, '');
    const field = HEADER_ALIASES[key];
    if (!field) unknown.push(raw.slice(0, 40)); else mapped.push(field);
  }
  if (unknown.length) throw fileError('INVALID_CSV_HEADER', `Unknown column(s): ${unknown.join(', ')}. Allowed: displayName, shirtNo, position, birthDate`);
  if (new Set(mapped).size !== mapped.length) throw fileError('INVALID_CSV_HEADER', 'A column appears more than once');
  for (const need of ['displayName', 'shirtNo'] as Field[]) if (!mapped.includes(need)) throw fileError('INVALID_CSV_HEADER', `Missing required column: ${need}`);
  return mapped;
}

/** Cells that Excel/Sheets could interpret as a formula. Leading spaces are ignored, tab and CR are not. */
export const isFormula = (value: string) => /^[=+\-@\t\r]/.test(value.replace(/^ +/, ''));
/** Documented import rule: such text is kept but stored with a leading apostrophe, and the row carries a FORMULA_NEUTRALISED warning. */
export const neutraliseFormula = (value: string) => isFormula(value) ? `'${value}` : value;

export interface Issue { code: string; field?: Field | 'row'; message: string; messageVi: string }
export const ISSUES: Record<string, [string, string]> = {
  COLUMN_COUNT: ['Row has a different number of columns than the header', 'Số cột của dòng không khớp với dòng tiêu đề'],
  NAME_INVALID: ['Name must be 2–100 characters without < > or control characters', 'Họ tên phải dài 2–100 ký tự, không chứa < > hoặc ký tự điều khiển'],
  SHIRT_INVALID: ['Shirt number must be an integer from 1 to 99', 'Số áo phải là số nguyên từ 1 đến 99'],
  POSITION_INVALID: ['Position must be GK, DEF, MID, FWD or FIELD', 'Vị trí phải là GK, DEF, MID, FWD hoặc FIELD'],
  BIRTH_DATE_INVALID: ['Birth date must be YYYY-MM-DD (or DD/MM/YYYY), from 1950 until today', 'Ngày sinh phải theo dạng YYYY-MM-DD (hoặc DD/MM/YYYY), từ năm 1950 đến hôm nay'],
  DUPLICATE_SHIRT_IN_FILE: ['Shirt number is already used by an earlier row in the file', 'Số áo trùng với một dòng trước đó trong tệp'],
  DUPLICATE_PLAYER_IN_FILE: ['Same name and birth date as an earlier row in the file', 'Trùng họ tên và ngày sinh với một dòng trước đó trong tệp'],
  SHIRT_TAKEN_IN_ROSTER: ['Shirt number is already used in the draft roster', 'Số áo đã được dùng trong danh sách nháp'],
  ALREADY_IN_ROSTER: ['Player is already in the draft roster', 'Cầu thủ đã có trong danh sách nháp'],
  PLAYER_ALREADY_IN_SEASON: ['Player is already approved for a team in this season', 'Cầu thủ đã được duyệt cho một đội trong mùa giải này'],
  ROSTER_FULL: ['The roster would exceed the maximum number of players', 'Danh sách sẽ vượt quá số cầu thủ tối đa'],
  TEAM_LIMIT: ['The team already has the maximum number of players', 'Đội đã đạt số cầu thủ tối đa'],
  FORMULA_NEUTRALISED: ['A leading = + - @ tab or CR was neutralised with a leading apostrophe', 'Ký tự đầu = + - @ hoặc tab đã được vô hiệu hóa bằng dấu nháy đơn phía trước'],
  SEASON_DUPLICATE_SUSPECT: ['Same name and birth date as a player already approved in this season; the organizer will review it on submit', 'Trùng họ tên và ngày sinh với cầu thủ đã duyệt trong mùa giải; BTC sẽ xem xét khi nộp hồ sơ'],
  NAME_EXISTS_IN_TEAM: ['A player with this name already exists in the team; a new player will be created', 'Đã có cầu thủ cùng tên trong đội; hệ thống sẽ tạo cầu thủ mới'],
  NAME_REPEATED_IN_FILE: ['Same name appears on an earlier row (no birth date to tell them apart)', 'Họ tên xuất hiện ở dòng trước đó (không có ngày sinh để phân biệt)'],
};
export const issue = (code: string, field?: Issue['field']): Issue => ({ code, ...(field ? { field } : {}), message: ISSUES[code][0], messageVi: ISSUES[code][1] });

export interface ParsedRow { line: number; values: RowFields; errors: Issue[]; warnings: Issue[] }

function parseDate(raw: string): string | null {
  let y: number; let m: number; let d: number; let match: RegExpMatchArray | null;
  if ((match = raw.match(/^(\d{4})-(\d{2})-(\d{2})$/))) [y, m, d] = [+match[1], +match[2], +match[3]];
  else if ((match = raw.match(/^(\d{1,2})\/(\d{1,2})\/(\d{4})$/))) [d, m, y] = [+match[1], +match[2], +match[3]];
  else return null;
  const date = new Date(Date.UTC(y, m - 1, d));
  if (date.getUTCFullYear() !== y || date.getUTCMonth() !== m - 1 || date.getUTCDate() !== d || y < 1950) return null;
  const iso = date.toISOString().slice(0, 10);
  return iso > new Date().toISOString().slice(0, 10) ? null : iso;
}

/** Syntactic validation and normalisation of a single record. Context rules (duplicates, roster, season) are applied later against the database. */
export function parseRow(record: CsvRecord, header: Field[]): ParsedRow {
  const values: RowFields = { displayName: null, shirtNo: null, position: null, birthDate: null };
  const errors: Issue[] = []; const warnings: Issue[] = [];
  if (record.cells.length !== header.length) return { line: record.line, values, errors: [issue('COLUMN_COUNT', 'row')], warnings };
  const cell = (f: Field) => { const i = header.indexOf(f); return i < 0 ? '' : record.cells[i]; };
  let formula = false;
  const rawName = cell('displayName');
  if (isFormula(rawName)) formula = true;
  const name = neutraliseFormula(rawName).normalize('NFC').replace(/\s+/g, ' ').trim();
  if ([...name].length < 2 || [...name].length > 100 || /[\p{Cc}<>]/u.test(name)) errors.push(issue('NAME_INVALID', 'displayName')); else values.displayName = name;
  const shirt = cell('shirtNo').trim();
  if (/^\d{1,2}$/.test(shirt) && +shirt >= 1 && +shirt <= 99) values.shirtNo = +shirt; else errors.push(issue('SHIRT_INVALID', 'shirtNo'));
  const rawPosition = cell('position');
  if (rawPosition.trim() !== '') {
    if (isFormula(rawPosition)) formula = true;
    const position = rawPosition.trim().toUpperCase();
    if (POSITIONS.includes(position)) values.position = position; else errors.push(issue('POSITION_INVALID', 'position'));
  }
  const rawBirth = cell('birthDate').trim();
  if (rawBirth !== '') { const iso = parseDate(rawBirth); if (iso) values.birthDate = iso; else errors.push(issue('BIRTH_DATE_INVALID', 'birthDate')); }
  if (formula) warnings.push(issue('FORMULA_NEUTRALISED', 'displayName'));
  return { line: record.line, values, errors, warnings };
}

/** Whole-file parse: header + at most maxRows data rows. Blank lines are skipped, original line numbers are kept. */
export function parseRoster(text: string): { delimiter: ',' | ';'; rows: ParsedRow[] } {
  const { delimiter, records } = parseCsv(text);
  if (!records.length) throw fileError('EMPTY_FILE', 'CSV is empty');
  const header = mapHeader(records[0].cells);
  const data = records.slice(1).filter(r => r.cells.some(c => c.trim() !== ''));
  if (!data.length) throw fileError('EMPTY_FILE', 'CSV has a header but no player rows');
  if (data.length > IMPORT_LIMITS.maxRows) throw fileError('TOO_MANY_ROWS', `At most ${IMPORT_LIMITS.maxRows} player rows per file`);
  return { delimiter, rows: data.map(r => parseRow(r, header)) };
}
