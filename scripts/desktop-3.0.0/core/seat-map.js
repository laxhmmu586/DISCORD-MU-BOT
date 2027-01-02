'use strict';
// The newest eTerm seat map (SE) of a flight, read from the local logs for Seat Control (LAKE). Only which seat has
// which symbol leaves this file. The line with F, J and Y above the seat numbers gives the columns:
//    12      67 89012567890      12345678901234 12345678901234
//  F       J      1  1    2    Y 3        4     6        7
const { FILE_BOUNDARY } = require('./flight-context');
const MONTHS = ['JAN', 'FEB', 'MAR', 'APR', 'MAY', 'JUN', 'JUL', 'AUG', 'SEP', 'OCT', 'NOV', 'DEC'];
// LAKE's meaning of the symbols. Any other symbol is passed on as it is.
const STATES = { '*': 'free', C: 'free', $: 'free', X: 'locked', V: 'assigned', K: 'assigned', W: 'assigned', '.': 'occupied', '!': 'occupied' };
const CABINS = /^ {0,2}F +J [\d ]*Y [\d ]*$/, DIGITS = /^ *\d[\d ]*$/;

// Column -> row number, and the columns of the seat letters, from the two lines above the map.
function columns(cabins, digits) {
  const rows = new Map(), letters = [];
  let tens = '';
  for (let at = 0; at < digits.length; at++) {
    const mark = cabins[at] || ' ';
    if (/[FJY]/.test(mark)) { letters.push(at); tens = ''; } else if (/\d/.test(mark)) tens = mark;
    if (/\d/.test(digits[at])) rows.set(at, [tens + digits[at], letters.at(-1)]);
  }
  return rows;
}
function seatsOf(lines) {
  const top = lines.findIndex((line, at) => CABINS.test(line) && DIGITS.test(lines[at + 1] || '')), seats = {};
  if (top < 0) return seats;
  const rows = columns(lines[top], lines[top + 1]);
  for (const line of lines.slice(top + 2)) {
    if (!/^[LR]/.test(line)) break;
    for (const [at, [row, letter]] of rows) {
      const name = line[letter], symbol = line[at];
      if (/[A-L]/.test(name || '') && symbol && /[^\s=:]/.test(symbol)) seats[row + name] = STATES[symbol] || symbol;
    }
  }
  return seats;
}
function findSeatMap(log, flightNo, flightDate) {
  const found = [];
  for (const text of String(log || '').split(FILE_BOUNDARY)) {
    let stamp = '', block = null;
    for (const raw of text.replace(/\\n/g, '\n').split(/\r?\n/)) {
      const line = raw.replace(/[\u0000-\u001f\u007f]/g, ''), time = line.match(/^\s*(\d{4})\s+([A-Z]{3})[A-Z]*\s+(\d{1,2}),.*?(\d{2}:\d{2}:\d{2})/i);
      if (time) {
        stamp = `${time[1]}-${String(MONTHS.indexOf(time[2].toUpperCase()) + 1).padStart(2, '0')}-${time[3].padStart(2, '0')} ${time[4]}`;
        block = null; continue;
      }
      const head = line.match(/^[\s>]*SE:\s*([A-Z]{2})0*(\d{1,4})\/(\d{2}[A-Z]{3})(\d{2})?\b/i);
      if (head) {
        const date = (head[3] + (head[4] || stamp.slice(2, 4))).toUpperCase();
        block = (head[1] + head[2]).toUpperCase() === flightNo && date === flightDate ? { stamp, lines: [] } : null;
        if (block) found.push(block);
      } else if (/^\s*>/.test(line)) block = null;
      else block?.lines.push(line);
    }
  }
  let seats = {}, at = '';
  for (const block of found.sort((a, b) => a.stamp < b.stamp ? -1 : a.stamp > b.stamp ? 1 : 0)) {
    const next = seatsOf(block.lines), size = Object.keys(next).length;
    if (!size) continue;
    // A map of a part of the cabin adds to the map before it; a full one takes its place.
    seats = size >= Object.keys(seats).length ? next : { ...seats, ...next };
    at = block.stamp;
  }
  return at ? { at, seats } : null;
}
// Asked every few seconds: the logs are read again only when one of them changed.
function createSeatMap(store) {
  const known = new Map();
  const look = async (day, flightNo, flightDate) => {
    const key = [day, flightNo, flightDate].join(), signature = await store.signature(day), hit = known.get(key);
    if (hit?.signature === signature) return hit.map;
    const map = findSeatMap(await store.read(day), flightNo, flightDate);
    known.delete(key); known.set(key, { signature, map });
    if (known.size > 8) known.delete(known.keys().next().value);
    return map;
  };
  return async (flightNo, flightDate) => {
    if (!/^[A-Z]{2}\d{1,4}$/.test(flightNo) || !/^\d{2}[A-Z]{3}\d{2}$/.test(flightDate)) throw Error('Select a flight first.');
    return { map: await look(null, flightNo, flightDate) || await look(flightDate, flightNo, flightDate).catch(() => null) };
  };
}
module.exports = { createSeatMap, findSeatMap };
