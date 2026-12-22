'use strict';
// Reads today's flights out of the complete Eterm log. Pure: used by the worker and the tests.
const { sections, scopedLog, discoverFlights, SUPPORTED_FLIGHTS } = require('./flightContext');
const { findSYInfo } = require('./syParser');
const { parseSpmlLog } = require('./spmlParser');
const { nbrdEntriesFromPd } = require('./boardingNbrd');

// The newest FSC query for exactly this flight date (same rule as the desktop client).
function fscRate(parts, date) {
  let latest = null;
  for (const part of parts) {
    const header = part.text.match(/(?:^|\n)\s*>?\s*FSC\s+\d+(?:\.\d+)?\s*\/CNY\/USD\/[^/\r\n]+\/(\d{2}[A-Z]{3}\d{2})\b/i);
    if (!header || header[1].toUpperCase() !== date) continue;
    const rate = part.text.match(/\bRATE\s+BSR\s+1\s*CNY\s*=\s*(\d+(?:\.\d+)?)\s*USD\b/i)?.[1];
    if (rate && Number(rate) > 0 && (!latest || part.ts >= latest.ts)) latest = { rate, ts: part.ts };
  }
  return latest?.rate || '';
}
function parseEtermLog({ log, date, completed = {} }) {
  const results = {}, rate = fscRate(sections(log), date);
  for (const { flightNo } of discoverFlights(log, { date })) {
    if (!SUPPORTED_FLIGHTS.includes(flightNo)) continue;
    const scoped = scopedLog(log, flightNo, date);
    const sy = findSYInfo(scoped, date, { preferredFlightNo: flightNo, strictPreferredFlight: true, preparationLog: log, completedSteps: completed[flightNo] || {} });
    if (!sy) continue;
    // Crew passports are only for the GD comparison on the server; clients never get them.
    const crew = (sy.crewApis?.gdCheckQuery?.crew || []).map((row, index) => ({ no: index + 1, passport: row.passport || '' }));
    if (sy.crewApis) delete sy.crewApis.gdCheckQuery;
    results[flightNo] = { sy, crew, spml: parseSpmlLog(scoped, { flightNo, flightDate: date }), nbrd: nbrdEntriesFromPd(log, flightNo, date), fscRate: rate };
  }
  return results;
}
module.exports = { parseEtermLog, fscRate };
