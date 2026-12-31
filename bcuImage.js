'use strict';
// The finished BCU as a picture for Discord, drawn like the paper sheet of LAXOPS:
// the same columns, colours and rows, with LINE# as BAG, the container numbers and the counts filled in.
const fs = require('node:fs');
const path = require('node:path');
const { renderPng } = require('./attendancePng');

const X = [40, 240, 341, 443, 793, 893, 993, 1297]; // the column borders, as wide as on paper
const ROW = 41, SCALE = 1.3;
const YELLOW = '#ffff00', RED = '#ff0000', BLUE = '#0070c0', NAVY = '#1f3864';
const MONTHS = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
const escape = text => String(text ?? '').replace(/[&<>"']/g, c => `&#${c.charCodeAt(0)};`).replace(/[\u0000-\u0008\u000b-\u001f]/g, '');
const picture = (file, type) => `data:image/${type};base64,${fs.readFileSync(path.join(__dirname, file)).toString('base64')}`;

function inkOf(description) {
  if (/^OV[RN]/i.test(description)) return BLUE;
  if (/INT/i.test(description)) return RED;
  return /^BJ/i.test(description) ? NAVY : '#000';
}

function sheetSvg(sheet) {
  const out = [];
  let y = 330;
  /** One cell from column border `from` to `to`; a long text gets smaller instead of leaving its cell. */
  const cell = (from, to, text = '', { ink = '#000', fill, size = 20, heavy = false, rows = 1 } = {}) => {
    const left = X[from], width = X[to] - left, height = ROW * rows, value = String(text ?? '');
    const fit = Math.min(size, (width - 12) / Math.max(1, value.length * 0.6));
    out.push(`<rect x="${left}" y="${y}" width="${width}" height="${height}" fill="${fill || 'none'}" stroke="#000" stroke-width="${heavy ? 4 : 1.6}"/>`);
    if (value) out.push(`<text x="${left + width / 2}" y="${y + height / 2 + fit * 0.34}" font-size="${fit.toFixed(1)}" fill="${ink}">${escape(value)}</text>`);
  };
  const heavy = { heavy: true };
  const [, month, day] = sheet.date.split('-');

  cell(0, 1, 'PAX COUNT:', heavy); cell(1, 4, sheet.pax, heavy); cell(4, 6, 'GATE:', heavy); cell(6, 7, sheet.gate, heavy); y += ROW;
  cell(0, 7, 'FLIGHT INFORMATION', { ...heavy, ink: RED, fill: YELLOW }); y += ROW;
  // This row has borders of its own on paper.
  const own = [40, 145, 241, 345, 445, 588, 793, 993, 1297];
  ['FLIGHT', sheet.flight, 'DATE:', `${day}-${MONTHS[Number(month) - 1]}`, 'SECTOR:', sheet.sector, 'REGISTRATION', sheet.registration].forEach((text, i) => {
    const width = own[i + 1] - own[i], size = Math.min(20, (width - 10) / Math.max(1, text.length * 0.6));
    out.push(`<rect x="${own[i]}" y="${y}" width="${width}" height="${ROW}" fill="none" stroke="#000" stroke-width="4"/><text x="${own[i] + width / 2}" y="${y + ROW / 2 + 7}" font-size="${size.toFixed(1)}">${escape(text)}</text>`);
  });
  y += ROW;
  cell(0, 7, '', heavy); y += ROW;
  [[0, 1, 'DESCRIPTION'], [1, 2, 'BAG'], [2, 4, 'ULD NUMBER'], [4, 5, 'DEST'], [5, 6, 'COUNT'], [6, 7, '']].forEach(([a, b, text]) => cell(a, b, text, heavy)); y += ROW;

  const tick = () => out.push(`<path d="M${(X[1] + X[2]) / 2 - 11} ${y + 21}l8 9 15-19" fill="none" stroke="#00802b" stroke-width="5" stroke-linecap="round" stroke-linejoin="round"/>`);
  let bags = true;
  for (const row of sheet.rows) {
    if (bags && !row.type) { // the yellow line between the containers and BULK
      bags = false;
      cell(0, 1); cell(1, 5, '', { fill: YELLOW }); cell(5, 6, '', { fill: YELLOW }); cell(6, 7, '', { fill: YELLOW }); y += ROW;
    }
    const ink = inkOf(row.description), style = { ink };
    cell(0, 1, row.description, style);
    if (/^GATE/i.test(row.description)) {
      cell(1, 5, row.note, { fill: '#ffd966', size: 18 });
      cell(5, 6, row.count ?? '', style); cell(6, 7);
    } else {
      const [, type, number] = /^([A-Z]{3})(\d{5}[A-Z]{2})$/.exec(row.uld) || ['', row.type, row.uld]; // a whole label of another type
      cell(1, 2); cell(2, 3, type, style); cell(3, 4, number, style); cell(4, 5, row.dest, style);
      cell(5, 6, row.count ?? '', style); cell(6, 7, row.note, { ink, size: 17 });
    }
    if (row.checked) tick();
    y += ROW;
  }
  for (const total of ['', sheet.total]) {
    [[0, 1], [1, 2], [2, 3], [3, 4], [4, 5]].forEach(([a, b]) => cell(a, b));
    cell(5, 6, total); cell(6, 7); y += ROW;
  }
  const [first = '', ...rest] = sheet.notes;
  cell(0, 1, 'PREPARED BY', heavy); cell(1, 2, '', { ...heavy, fill: '#d9d9d9' }); cell(2, 3, 'TOTAL', heavy); cell(3, 4, sheet.totalText, heavy);
  cell(4, 7, first, { ...heavy, ink: RED, fill: YELLOW }); y += ROW;
  cell(0, 1, sheet.preparedBy, { ...heavy, rows: 2 });
  cell(1, 7, '', { ...heavy, rows: 2 });
  const middle = (X[1] + X[7]) / 2, note = rest.join(' '), size = Math.min(20, 1040 / Math.max(1, note.length * 0.6));
  const [, red = '', black = note] = note.match(/^(PLS LOAD .*?\bBAGS?)\b(.*)$/i) || [];
  out.push(`<text x="${middle}" y="${y + 33}" font-size="20">BULK / SPECIAL ITEMS</text>`);
  out.push(`<text x="${middle}" y="${y + 62}" font-size="${size.toFixed(1)}" xml:space="preserve"><tspan fill="${RED}">${escape(red)}</tspan>${escape(black)}</text>`);
  y += ROW * 2;

  const width = X[7] + 40, height = y + 40;
  return `<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" width="${Math.round(width * SCALE)}" height="${Math.round(height * SCALE)}" viewBox="0 0 ${width} ${height}" font-family="Caladea" font-weight="700" text-anchor="middle">
<rect width="${width}" height="${height}" fill="#fff"/>
<image x="130" y="60" width="400" height="148" xlink:href="${picture('public/public/assets/china-eastern-report-logo.jpg', 'jpeg')}"/>
<image x="700" y="30" width="250" height="201" xlink:href="${picture('assets/has-pbb/templates/hallmark-logo.jpg', 'jpeg')}"/>
<rect x="40" y="250" width="1257" height="42" fill="${YELLOW}"/><text x="668" y="283" font-size="36" fill="${BLUE}">BAGGAGE CONTAINER UTILIZATION</text>
${out.join('\n')}</svg>`;
}

const sheetPng = sheet => renderPng(sheetSvg(sheet));
module.exports = { sheetSvg, sheetPng };
