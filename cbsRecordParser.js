'use strict';

function bagTagSection(record) {
  const match = String(record || '').match(/(?:^|\n)\s*BAGTAG\/[\s\S]*?(?=\n\s*(?:I\/|O\/|RES\b|ACC\b|GOV\b|MOD\b|PR:|>\s*PR:)|$)/i);
  return match?.[0] || '';
}

function bagTagSectionHasSerial(record, serial) {
  const wanted = String(serial || '').replace(/\D/g, '').slice(-6);
  if (!/^\d{6}$/.test(wanted)) return false;
  const section = bagTagSection(record);
  const numericTags = section.match(/\d{6,10}/g) || [];
  if (numericTags.some((tag) => tag.slice(-6) === wanted)) return true;
  const airlineTags = section.match(/[A-Z][A-Z0-9]\s*\d{6}/gi) || [];
  return airlineTags.some((tag) => tag.replace(/\D/g, '').slice(-6) === wanted);
}

function extractPnrRecordsForBagTag(content, serial) {
  const text = String(content || '').replace(/\r\n?/g, '\n');
  const starts = [...text.matchAll(/^\s*>?\s*PR:\s*/gim)].map((match) => match.index);
  if (!starts.length) return bagTagSectionHasSerial(text, serial) ? [text.trim()] : [];
  return starts.flatMap((start, index) => {
    const end = starts[index + 1] ?? text.length;
    if (!bagTagSectionHasSerial(text.slice(start, end), serial)) return [];
    const before = text.slice(index ? starts[index - 1] : 0, start);
    const timestamp = before.match(/(?:^|\n)(\d{4}\s+[A-Za-z]+\s+\d{1,2},[^\n]*\n(?:\s*>?\s*FB[^\n]*\n)?)[\s\S]*$/i)?.[1] || '';
    return [`${timestamp}${text.slice(start, end)}`.trim()];
  });
}

function splitPnrAndTicketRecord(record) {
  const text = String(record || '').replace(/\r\n?/g, '\n').trim();
  const bagTagIndex = text.search(/(?:^|\n)\s*BAGTAG\//i);
  if (bagTagIndex < 0) return { pnr:text, ticket:'' };
  const transactionPattern = /^\d{4}\s+[A-Za-z]+\s+\d{1,2},[^\n]*\n\s*>\s*([^\n]+)/gim;
  const transactions = [...text.matchAll(transactionPattern)].filter((match) => match.index > bagTagIndex);
  const firstTransaction = transactions[0];
  const pnr = text.slice(0, firstTransaction?.index ?? text.length).trim();
  const ticketStart = transactions.find((match) => /^ETKD\b/i.test(match[1]))?.index;
  if (ticketStart == null) return { pnr, ticket:'' };
  const ticketEnd = transactions.find((match) => match.index > ticketStart)?.index ?? text.length;
  return { pnr, ticket:text.slice(ticketStart, ticketEnd).trim() };
}

// After the date: "*PVG", or one letter and the station ("IPVG", "SPVG", "VPVG", "TPVG", ...).
function pnrRecordMatchesFlight(record, flightNumbers = [], flightDate = '') {
  const header = String(record || '').match(/(?:^|\n)\s*>?\s*PR:\s*(MU\d+)\/(\d{2}[A-Z]{3}\d{2})(?=\*|[A-Z]{4}(?:,|\s|$)|[,\s]|$)/i);
  if (!header || !flightNumbers.includes(header[1].toUpperCase())) return false;
  const months = ['JAN','FEB','MAR','APR','MAY','JUN','JUL','AUG','SEP','OCT','NOV','DEC'];
  const date = String(flightDate).match(/^(\d{4})-(\d{2})-(\d{2})$/);
  if (!date) return false;
  return header[2].toUpperCase() === `${date[3]}${months[Number(date[2]) - 1]}${date[1].slice(-2)}`;
}

module.exports = { pnrRecordMatchesFlight, bagTagSectionHasSerial, extractPnrRecordsForBagTag, splitPnrAndTicketRecord };
