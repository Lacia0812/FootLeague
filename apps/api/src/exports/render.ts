import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import PDFDocument from 'pdfkit';
import { isFormula } from '../teams/roster-csv';

export type Cell = string | number | boolean | null | undefined;
/** PDF-only hints (CSV ignores them): splitBy = column whose value starts a sub-table (e.g. group), podium = rank column
 *  (1–3 get medal colours), signed = column shown with +/− and colour, emphasis = column in bold brand colour. */
export interface Section { heading?: string; columns: string[]; rows: Cell[][]; widths?: number[]; splitBy?: number; podium?: number; signed?: number; emphasis?: number }
/** Common export model: header block (timestamp, season, version, official/provisional) + tables. Rendered to CSV or PDF. */
export interface ExportDoc { title: string; meta: [string, string][]; sections: Section[] }

/** CSV cell rule (FR-33/NFR-security): strings starting with = + - @ tab CR get a leading apostrophe, then RFC 4180 quoting. Numbers are never formulas. */
export function csvCell(value: Cell): string {
  if (value === null || value === undefined) return '';
  let s = typeof value === 'string' ? value : String(value);
  if (typeof value === 'string' && isFormula(s)) s = `'${s}`;
  return /[",;\r\n]/.test(s) || /^\s|\s$/.test(s) ? `"${s.replace(/"/g, '""')}"` : s;
}
const csvLine = (cells: Cell[]) => cells.map(csvCell).join(',');

/** UTF-8 with BOM so Excel opens Vietnamese text correctly; CRLF line endings. */
export function renderCsv(doc: ExportDoc): Buffer {
  const lines: string[] = [csvLine([doc.title]), ...doc.meta.map(([k, v]) => csvLine([k, v])), ''];
  for (const s of doc.sections) { if (s.heading) lines.push(csvLine([s.heading])); lines.push(csvLine(s.columns)); for (const r of s.rows) lines.push(csvLine(r)); lines.push(''); }
  return Buffer.from('﻿' + lines.join('\r\n'), 'utf8');
}

// DejaVu Sans (Bitstream Vera licence, apps/api/assets/fonts) is embedded as a subset TTF: full Vietnamese coverage, works in the Docker image.
const FONT_DIR = join(__dirname, '../../assets/fonts');
let fonts: { regular: Buffer; bold: Buffer } | null = null;
const loadFonts = () => fonts ??= { regular: readFileSync(join(FONT_DIR, 'DejaVuSans.ttf')), bold: readFileSync(join(FONT_DIR, 'DejaVuSans-Bold.ttf')) };

// eslint-disable-next-line no-control-regex -- strips control characters on purpose
const text = (v: Cell) => (v === null || v === undefined ? '' : String(v)).normalize('NFC').replace(/[\u0000-\u0008\u000b-\u001f\u007f]/g, ' ');

const C = { brand: '#d32f3a', brandDeep: '#b81e20', navy: '#1f2330', ink: '#393e4e', muted: '#65718a', canvas: '#f6f7f9', line: '#e6e9ef', green: '#1b873f', amber: '#b54708', gold: '#e0a100', silver: '#8a94a6', bronze: '#b45309', goldTint: '#fff8e1' };
const empty = (v: Cell) => v === null || v === undefined || v === '';
const isNum = (v: Cell) => typeof v === 'number' || (typeof v === 'string' && /^-?\d+(\.\d+)?$/.test(v.trim()));

/** P21.U7: branded PDF – red title band, meta card with status pill, dark table header, zebra rows, medal ranks,
 *  signed goal difference, empty columns hidden, sub-tables per group, page footer. Same ExportDoc as the CSV. */
export function renderPdf(doc: ExportDoc): Promise<Buffer> {
  const f = loadFonts();
  const wide = doc.sections.some(s => s.columns.length > 5);
  const pdf = new PDFDocument({ size: 'A4', layout: wide ? 'landscape' : 'portrait', margin: 36, bufferPages: true, font: f.regular as unknown as string,
    info: { Title: doc.title, Author: 'FootLeague', Creator: 'FootLeague API', Producer: 'FootLeague (pdfkit)', Subject: doc.meta.map(([k, v]) => `${k}: ${v}`).join(' | ').slice(0, 500) } });
  pdf.registerFont('Regular', f.regular); pdf.registerFont('Bold', f.bold);
  const chunks: Buffer[] = [];
  return new Promise<Buffer>((resolve, reject) => {
    pdf.on('data', (c: Buffer) => chunks.push(c)); pdf.on('end', () => resolve(Buffer.concat(chunks))); pdf.on('error', reject);
    try {
      // Characters missing from the font would render as empty boxes; replace them with '?'.
      const font = (pdf as unknown as { _font?: { font?: { hasGlyphForCodePoint?: (cp: number) => boolean } } });
      pdf.font('Regular');
      const has = font._font?.font?.hasGlyphForCodePoint?.bind(font._font.font);
      const clean = (v: Cell) => { const t = text(v); return has ? [...t].map(ch => (ch === ' ' || has(ch.codePointAt(0)!) ? ch : '?')).join('') : t; };
      const left = pdf.page.margins.left; const width = pdf.page.width - left - pdf.page.margins.right; const bottom = pdf.page.height - pdf.page.margins.bottom - 22;

      // ---- title band
      pdf.rect(0, 0, pdf.page.width, 78).fill(C.brand);
      pdf.rect(0, 78, pdf.page.width, 3).fill(C.brandDeep);
      pdf.fillColor('#ffffff').font('Bold').fontSize(8).text('FOOTLEAGUE', left, 16, { width, characterSpacing: 2, lineBreak: false });
      pdf.font('Bold').fontSize(18).text(clean(doc.title), left, 30, { width: width - 150, lineBreak: false, ellipsis: true });
      pdf.font('Regular').fontSize(8).fillColor('#ffe4e6').text('Nền tảng quản lý giải bóng đá phong trào', left, 56, { width, lineBreak: false });
      const status = doc.meta.find(([k]) => /Trạng thái/i.test(k))?.[1];
      if (status) {
        const official = /CHÍNH THỨC/i.test(status); const label = official ? 'CHÍNH THỨC' : /TẠM/i.test(status) ? 'TẠM THỜI' : clean(status).split(' (')[0];
        pdf.font('Bold').fontSize(8); const w = pdf.widthOfString(label) + 22; const x = left + width - w;
        pdf.roundedRect(x, 30, w, 18, 9).fill('#ffffff');
        pdf.circle(x + 9, 39, 2.6).fill(official ? C.green : C.amber);
        pdf.fillColor(official ? C.green : C.amber).text(label, x + 15, 35, { lineBreak: false });
      }

      // ---- meta card (two columns)
      const metaTop = 96; const colW = width / 2; const lineH = 22; const rowsN = Math.ceil(doc.meta.length / 2);
      const metaH = rowsN * lineH + 12;
      pdf.roundedRect(left, metaTop, width, metaH, 8).fill(C.canvas);
      doc.meta.forEach(([k, v], i) => {
        const x = left + 12 + (i % 2) * colW; const y = metaTop + 8 + Math.floor(i / 2) * lineH;
        pdf.font('Regular').fontSize(6.5).fillColor(C.muted).text(clean(k).toUpperCase(), x, y, { width: colW - 24, lineBreak: false, characterSpacing: .4 });
        pdf.font('Bold').fontSize(8.5).fillColor(C.ink).text(clean(v), x, y + 8.5, { width: colW - 24, lineBreak: false, ellipsis: true });
      });
      pdf.y = metaTop + metaH + 16; pdf.x = left;

      const table = (s: Section, heading: string | undefined, rows: Cell[][]) => {
        // hide columns that are empty in every row (and the split column)
        const keep = s.columns.map((_, i) => i !== s.splitBy && (rows.length === 0 || rows.some(r => !empty(r[i]))));
        const idx = s.columns.map((_, i) => i).filter(i => keep[i]);
        const raw = idx.map(i => (s.widths ?? s.columns.map(() => 1))[i]); const sum = raw.reduce((a, b) => a + b, 0);
        const widths = raw.map(x => (x / sum) * width);
        const numeric = idx.map(i => rows.length > 0 && rows.every(r => empty(r[i]) || isNum(r[i])));
        const headRow = () => {
          if (pdf.y + 40 > bottom) pdf.addPage();
          const y = pdf.y; pdf.rect(left, y, width, 18).fill(C.navy);
          let x = left; pdf.font('Bold').fontSize(7.5).fillColor('#ffffff');
          idx.forEach((i, k) => { pdf.text(clean(s.columns[i]), x + 5, y + 5.5, { width: widths[k] - 10, align: numeric[k] ? 'center' : 'left', lineBreak: false }); x += widths[k]; });
          pdf.y = y + 18;
        };
        if (heading) {
          if (pdf.y + 60 > bottom) pdf.addPage();
          const y = pdf.y; pdf.rect(left, y + 1, 3, 13).fill(C.brand);
          pdf.font('Bold').fontSize(11).fillColor(C.navy).text(clean(heading), left + 9, y, { width: width - 9 }); pdf.y = y + 20;
        }
        headRow();
        rows.forEach((r, n) => {
          const values = idx.map(i => {
            const v = r[i];
            if (i === s.signed && isNum(v)) { const x = Number(v); return x > 0 ? `+${x}` : x < 0 ? `−${-x}` : '0'; }
            return clean(v);
          });
          pdf.font('Regular').fontSize(8);
          const h = Math.max(18, ...values.map((v, k) => pdf.heightOfString(v, { width: widths[k] - 10 }) + 8));
          if (pdf.y + h > bottom) { pdf.addPage(); headRow(); }
          const y = pdf.y; const rank = s.podium !== undefined ? Number(r[s.podium]) : NaN;
          const medal = rank === 1 ? C.gold : rank === 2 ? C.silver : rank === 3 ? C.bronze : null;
          if (rank === 1) pdf.rect(left, y, width, h).fill(C.goldTint); else if (n % 2 === 1) pdf.rect(left, y, width, h).fill(C.canvas);
          if (medal) pdf.rect(left, y, 3, h).fill(medal);
          let x = left;
          idx.forEach((i, k) => {
            const v = values[k]; const cw = widths[k];
            if (i === s.podium && medal) {
              pdf.circle(x + cw / 2, y + h / 2, 7).fill(medal);
              pdf.font('Bold').fontSize(7.5).fillColor('#ffffff').text(v, x, y + h / 2 - 4, { width: cw, align: 'center', lineBreak: false });
            } else {
              const signedColor = i === s.signed && isNum(r[i]) ? (Number(r[i]) > 0 ? C.green : Number(r[i]) < 0 ? C.brandDeep : C.muted) : null;
              pdf.font(i === s.emphasis || i === s.signed ? 'Bold' : 'Regular').fontSize(i === s.emphasis ? 9 : 8)
                .fillColor(i === s.emphasis ? C.brand : signedColor ?? C.ink)
                .text(v, x + 5, y + (h - pdf.heightOfString(v, { width: cw - 10 })) / 2, { width: cw - 10, align: numeric[k] ? 'center' : 'left' });
            }
            x += cw;
          });
          pdf.moveTo(left, y + h).lineTo(left + width, y + h).lineWidth(0.4).strokeColor(C.line).stroke();
          pdf.x = left; pdf.y = y + h;
        });
        if (!rows.length) { pdf.font('Regular').fontSize(8).fillColor(C.muted).text(clean('(không có dữ liệu)'), left + 5, pdf.y + 5); pdf.y += 18; }
        pdf.y += 16;
      };

      for (const s of doc.sections) {
        if (s.splitBy === undefined || s.rows.every(r => empty(r[s.splitBy!]))) { table(s, s.heading, s.rows); continue; }
        if (s.heading) table({ ...s, columns: [] }, s.heading, []);
        const groups = new Map<string, Cell[][]>();
        for (const r of s.rows) { const g = text(r[s.splitBy]); (groups.get(g) ?? groups.set(g, []).get(g)!).push(r); }
        for (const [g, rows] of groups) table(s, `${s.columns[s.splitBy]} ${g}`, rows);
      }

      const range = pdf.bufferedPageRange();
      for (let i = 0; i < range.count; i++) {
        pdf.switchToPage(i); const m = pdf.page.margins.bottom; pdf.page.margins.bottom = 0;
        if (i > 0) pdf.rect(0, 0, pdf.page.width, 4).fill(C.brand);
        const fy = pdf.page.height - 26;
        pdf.moveTo(left, fy - 6).lineTo(left + width, fy - 6).lineWidth(0.5).strokeColor(C.line).stroke();
        pdf.font('Regular').fontSize(7).fillColor(C.muted).text(clean(doc.title), left, fy, { width: width * 0.7, lineBreak: false, ellipsis: true });
        pdf.text(`FootLeague – Trang ${i + 1}/${range.count}`, left, fy, { width, align: 'right', lineBreak: false });
        pdf.page.margins.bottom = m;
      }
      pdf.end();
    } catch (e) { reject(e); }
  });
}
