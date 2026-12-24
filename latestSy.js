'use strict';
// The newest SY of one of today's flights, for the SY button on the app's Flights cards.
// The text comes from the day store: SY sections of the Eterm log on Google Drive and of MUFC Desktop.
const { operationalDate, normalizeSupportedFlight } = require('./flightContext');
const { parseSYSection } = require('./syParser');

const MONTHS = ['JAN', 'FEB', 'MAR', 'APR', 'MAY', 'JUN', 'JUL', 'AUG', 'SEP', 'OCT', 'NOV', 'DEC'];

// "2026 December 23, Wednesday, 05:35:13" (the terminal's own clock) -> "23DEC26 05:35:13".
function updatedText(stamp) {
  const m = String(stamp || '').match(/^(\d{4})\s+([A-Za-z]{3})[A-Za-z]*\s+(\d{1,2}),.*?(\d{2}:\d{2}:\d{2})/);
  const month = m?.[2].toUpperCase();
  return m && MONTHS.includes(month) ? `${m[3].padStart(2, '0')}${month}${m[1].slice(-2)} ${m[4]}` : '';
}
// The RK message starts at CAT/ and can wrap onto more lines before the route line (*LAXPVG R...).
function rkMessage(lines) {
  const start = lines.findIndex(line => /\bCAT\//i.test(line));
  if (start < 0) return '';
  const rest = lines.slice(start + 1), end = rest.findIndex(line => !line.trim() || /^\s*\*[A-Z]{6}\s/i.test(line) || /\bR\d{3}\/\d{3}\/\d{3}\b/i.test(line));
  return [lines[start].slice(lines[start].search(/\bCAT\//i)), ...(end < 0 ? [] : rest.slice(0, end))].map(line => line.trim()).join(' ');
}
function describeSy(raw) {
  const [stamp, ...body] = String(raw || '').split('\n');
  // Terminal markers around the RK message arrive as control or replacement characters.
  const lines = body.map(line => line.replace(/[^\x20-\x7e]+/g, ' ').replace(/^\s*>\s?/, ' ').trimEnd());
  const content = lines.join('\n'), info = parseSYSection({ content });
  if (!info) return null;
  const count = name => content.match(new RegExp(`\\b${name}(\\d{2,3})\\b`))?.[1] || '';
  return {
    flightNo: info.flightNo, flightDate: info.flightDate, updated: updatedText(stamp),
    status: info.statusDisplay || '', rk: rkMessage(lines),
    reservation: info.reservation?.[0] || '', reservationTicketed: info.reservationTicketed?.[0] || '',
    checkedIn: info.checkedIn?.[0] || '', checkedInTicketed: info.checkedInTicketed?.[0] || '',
    bags: info.bags?.[0] || '', bagPieces: info.bags ? Number(info.bags[1]) : null, bagWeightKg: info.bags ? Number(info.bags[2]) : null,
    aircraftType: info.aircraftType || '', aircraftRegistration: info.aircraftRegistration || '', gate: info.gate || '',
    bdt: info.bdt || '', sd: info.sd || '', ed: info.ed || '',
    wch: count('WCH'), inf: count('I'), chd: count('CHD'), um: count('UM')
  };
}
function register(app, { store, touch = async () => {} }) {
  app.get('/flight-sy', async (req, res) => {
    res.set('Cache-Control', 'private, no-store');
    const flight = normalizeSupportedFlight(req.query.flightNo), date = String(req.query.flightDate || operationalDate()).toUpperCase();
    if (!flight || date !== operationalDate()) return res.status(400).json({ error: 'Choose today’s flight.' });
    try {
      await touch(req.query.refresh === '1' ? 8000 : 0);
      return res.json({ sy: describeSy(store.sy(flight)) });
    } catch (error) {
      console.error('Latest SY failed:', error);
      return res.status(503).json({ error: 'Unable to load SY.' });
    }
  });
}
module.exports = { describeSy, register };
