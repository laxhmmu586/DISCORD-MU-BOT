const { filterUnavailablePassengerSections, passengerBn } = require('./passengerRecordValidity');
const { withoutContactDetails } = require('./passengerServiceText');
const { checkVisa } = require('./visaRuntime');
const { countryForAirport } = require('./visaDestinations');
const { dateFromToken: visaDateFromToken } = require('./visaEngine');

// A page (>PN) with a PR header is about one passenger, a page with a PD header is a list.
// Adding one to the other would give a boarding number to somebody else on the list.
function isPageOfOtherQuery(cmd, nextLine, content) {
  if (!/^P[NF]\d*$/.test(cmd)) return false;
  const kindOf = (text) => String(text || '').match(/^\s*(?:>\s*)?(PR|PD):/im)?.[1]?.toUpperCase();
  const page = kindOf(nextLine);
  const query = kindOf(content);
  return Boolean(page && query && page !== query);
}

function splitLogicalSections(log) {
  const normalizedLog = String(log || '')
    .replace(/\r\n/g, '\n')
    .replace(/\\n/g, '\n')
    .replace(/[\u0000-\u0009\u000B-\u001F\u007F]/g, '');
  const lines = normalizedLog.split(/\n/);
  const tsRe = /^\d{4}\s+\w+\s+\d{2},.*?\d{2}:\d{2}:\d{2}\s*$/;
  const cmdRe = /^>\s*([A-Z0-9*\/]+)\b/i;
  const sections = [];
  let current = null;
  let pendingTimestamp = null;

  for (const [index, line] of lines.entries()) {
    if (tsRe.test(line.trim())) {
      pendingTimestamp = line.trim();
      continue;
    }

    const cmd = line.match(cmdRe)?.[1]?.toUpperCase() || null;
    // `> SY:` is a response line belonging to the current query, while
    // `> sy ...` is a new query and must start its own logical section. Treating
    // both as continuations merged results for different flights and could make
    // (for example) MU583's CC1816 appear on the MU586 dashboard.
    const isSyResponse = /^>\s*(?:SY|PR)\s*:/i.test(line);
    const isContinuation = cmd ? (isSyResponse || /^(?:PN\d*|PF\d*|ACCEPTED(?:\/|$))/.test(cmd))
      && !isPageOfOtherQuery(cmd, lines[index + 1], current?.content) : false;

    if (cmd && !isContinuation) {
      if (current && current.content.trim()) sections.push(current);
      current = { content: line + '\n', timestamp: pendingTimestamp || null, commandTimestamp: pendingTimestamp || null };
      pendingTimestamp = null;
      continue;
    }

    if (!current) {
      current = { content: '', timestamp: pendingTimestamp || null, commandTimestamp: pendingTimestamp || null };
      pendingTimestamp = null;
    } else if (cmd && isContinuation && pendingTimestamp) {
      const currentTs = parseSectionTimestamp(current.timestamp);
      const pendingTs = parseSectionTimestamp(pendingTimestamp);
      if (pendingTs >= currentTs) current.timestamp = pendingTimestamp;
      pendingTimestamp = null;
    }

    current.content += line + '\n';
  }

  if (current && current.content.trim()) sections.push(current);
  return filterUnavailablePassengerSections(sections, parseSectionTimestamp);
}

function isCcAirportClosedContent(content) {
  const normalized = String(content || '').replace(/\\n/g, '\n').toUpperCase();
  return /^>\s*CC(?:\s*:\s*[^\r\n]*)?\s*$/im.test(normalized)
    && /^>\s*ACCEPTED\s*\/\s*AIRPORT CLOSED\s*$/im.test(normalized);
}

function isCclClosedContent(content) {
  const normalized = String(content || '').replace(/\\n/g, '\n').toUpperCase();
  return /^>\s*CCL\s*:/im.test(normalized)
    && (/\bACCEPTED\b/.test(normalized) || /\bFLIGHT\s+CLOSED\s+FOR\s+LDP\b/.test(normalized));
}

const MONTH_INDEX = {
  JAN: 0, JANUARY: 0, FEB: 1, FEBRUARY: 1, MAR: 2, MARCH: 2,
  APR: 3, APRIL: 3, MAY: 4, JUN: 5, JUNE: 5, JUL: 6, JULY: 6,
  AUG: 7, AUGUST: 7, SEP: 8, SEPTEMBER: 8, OCT: 9, OCTOBER: 9,
  NOV: 10, NOVEMBER: 10, DEC: 11, DECEMBER: 11
};

const MONTH_NUMBER = {
  JAN: '01', JANUARY: '01', FEB: '02', FEBRUARY: '02', MAR: '03', MARCH: '03',
  APR: '04', APRIL: '04', MAY: '05', JUN: '06', JUNE: '06', JUL: '07', JULY: '07',
  AUG: '08', AUGUST: '08', SEP: '09', SEPTEMBER: '09', OCT: '10', OCTOBER: '10',
  NOV: '11', NOVEMBER: '11', DEC: '12', DECEMBER: '12'
};

function normalizeMonthName(monthName) {
  return String(monthName || '').trim().toUpperCase();
}

function parseSectionTimestamp(timestamp) {
  if (!timestamp) return 0;
  const m = timestamp.match(/^(\d{4})\s+([A-Za-z]+)\s+(\d{2}),\s+(\w+),\s+(\d{2}):(\d{2}):(\d{2})$/);
  if (!m) return 0;
  const year = Number(m[1]);
  const month = MONTH_INDEX[normalizeMonthName(m[2])];
  const day = Number(m[3]);
  const hour = Number(m[5]);
  const min = Number(m[6]);
  const sec = Number(m[7]);
  if (month === undefined) return 0;
  return Date.UTC(year, month, day, hour, min, sec);
}


function getPassengerRecordLine(section) {
  return String(section || '').split(/\r?\n/).find((line) => /^\s*\d+\.\s*/.test(line)) || '';
}

function isDeletedPassengerLine(line) {
  return /\bDELETED\b/i.test(String(line || ''));
}

function isDeletedPassengerSection(section) {
  return isDeletedPassengerLine(getPassengerRecordLine(section));
}

function getPassengerNameFromSection(section) {
  const fullName = String(section || "").match(/^\s*NAM\s+([A-Z]+\/[A-Z]+)(?=\s|$)/im)?.[1];
  if (fullName) return fullName.toUpperCase();
  const passengerLine = getPassengerRecordLine(section);
  const lineName = (passengerLine.match(/^\s*\d+\.\s*\d?([A-Z\/]+\+?)/i)?.[1] || '').replace(/\+$/, '').toUpperCase();
  if (lineName) return lineName;
  const paxListName = extractPaxListName(section);
  return paxListName || 'UNKNOWN';
}

function extractPaxListName(section) {
  return (String(section || '').match(/PAXLST\s*:\s*([A-Z]+\/[A-Z]+)/i)?.[1] || '').toUpperCase();
}

const TARGET_PSM_MSG_CODES = ['TSXL', 'JMSQ', 'XCSQ', 'TXLK', 'QTQK', 'EXBG0KG'];

function normalizedOperationalLine(line) {
  return String(line || '').replace(/[\u0000-\u001f]/g, '').trim();
}

function isPsmOrMsgLine(line) {
  return /^(?:PSM|MSG)(?:\b|-)/i.test(normalizedOperationalLine(line));
}

function isOperationalHistoryLine(line) {
  // History entries use a command followed by whitespace (`GOV LAX...`).
  // Passenger attributes can instead begin with `GOV/FCL/...`; treating the
  // slash as a generic word boundary discarded that whole continuation line,
  // including any WCHR/WCHS/WCHC code later on it.
  return /^(?:ACC|API|BAB|BAG|BC|BDB|GOV|MOD)(?:\s|$)/i.test(normalizedOperationalLine(line));
}

function isServiceExtractionLine(line) {
  return !isPsmOrMsgLine(line) && !isOperationalHistoryLine(line);
}

function extractWheelchairCodes(section) {
  // FB passenger attributes are display-wrapped.  In particular, the WCH code
  // can be on a following `*...*` line rather than on the numbered passenger
  // line (for example `*GOV/FCL/CHN ... WCHR FBA/2PC*`).  Search the complete
  // active passenger payload, excluding history/PSM lines, so those wrapped
  // SSRs are not lost.
  const activePayload = withoutContactDetails(section)
    .split(/\r?\n/)
    .filter(isServiceExtractionLine)
    .join('\n');
  return [...new Set(
    [...activePayload.matchAll(/\b(WCHR|WCHS|WCHC)\b/ig)].map((match) => match[1].toUpperCase())
  )];
}

function extractPsmLines(section) {
  return [...new Set(String(section || '')
    .split(/\r?\n/)
    .map(normalizedOperationalLine)
    .filter(isPsmOrMsgLine))];
}

function hasTargetPsm(line) {
  const raw = String(line || '').toUpperCase();
  const normalized = raw.replace(/\s+/g, '');
  return /^\s*(?:PSM|MSG)/i.test(raw) && TARGET_PSM_MSG_CODES.some((code) => normalized.includes(code));
}

function extractInvoluntaryUpgrade(section) {
  const passengerLine = getPassengerRecordLine(section);
  const upgradedCabin = (passengerLine.match(/\b([AO])\s+PVG\b/i)?.[1] || '').toUpperCase();
  const originalCabin = (passengerLine.match(/\bUPG([A-Z])\b/i)?.[1] || '').toUpperCase();
  if (!upgradedCabin || !originalCabin) return null;
  return {
    upgradedCabin,
    originalCabin,
    detail: `Involuntary upgrade from ${originalCabin} to ${upgradedCabin}`
  };
}

function formatPassportExpiryFromSection(section) {
  const passportRawLine = (String(section || '').match(/PASSPORT\s*:\s*([^\n\r]+)/i)?.[1] || '').trim().toUpperCase();
  const value = extractPassportExpiryKeyFromRawLine(passportRawLine);
  if (!value) return '';
  return `${value.slice(4, 6)}/${value.slice(2, 4)}/20${value.slice(0, 2)}`;
}


function extractPassportExpiryKeyFromRawLine(passportRawLine) {
  const parts = String(passportRawLine || '').toUpperCase().split('/').map((x) => x.trim());
  return parts.find((part, index) => index > 0 && /^\d{6}$/.test(part) && (parts[index - 1] || '') === '')
    || parts.find((part, index) => /^\d{6}$/.test(part) && /^[A-Z]{3}$/.test(parts[index + 1] || ''))
    || '';
}

function parsePassportExpiryKey(expField) {
  const value = String(expField || '').trim();
  if (!/^\d{6}$/.test(value)) return null;
  const yy = Number(value.slice(0, 2));
  const mm = Number(value.slice(2, 4));
  const dd = Number(value.slice(4, 6));
  if (mm < 1 || mm > 12 || dd < 1 || dd > 31) return null;
  const date = new Date(Date.UTC(2000 + yy, mm - 1, dd));
  if (date.getUTCFullYear() !== 2000 + yy || date.getUTCMonth() !== mm - 1 || date.getUTCDate() !== dd) return null;
  return date;
}

function addUtcMonths(date, months) {
  const result = new Date(date.getTime());
  const targetMonth = result.getUTCMonth() + months;
  const originalDay = result.getUTCDate();
  result.setUTCDate(1);
  result.setUTCMonth(targetMonth);
  const lastDay = new Date(Date.UTC(result.getUTCFullYear(), result.getUTCMonth() + 1, 0)).getUTCDate();
  result.setUTCDate(Math.min(originalDay, lastDay));
  return result;
}

function isPassportExpiringWithinMonths(expField, referenceUtc, months) {
  const expDate = parsePassportExpiryKey(expField);
  if (!expDate || !Number.isFinite(referenceUtc)) return false;
  const referenceDate = new Date(referenceUtc);
  const referenceDayUtc = Date.UTC(referenceDate.getUTCFullYear(), referenceDate.getUTCMonth(), referenceDate.getUTCDate());
  const expiryUtc = Date.UTC(expDate.getUTCFullYear(), expDate.getUTCMonth(), expDate.getUTCDate());
  const thresholdUtc = addUtcMonths(new Date(referenceDayUtc), months).getTime();
  return expiryUtc >= referenceDayUtc && expiryUtc < thresholdUtc;
}

function passportNationalityFromRawLine(passportRawLine) {
  const raw = String(passportRawLine || '').toUpperCase();
  return raw.match(/\/NAT\/([A-Z]{3})\//i)?.[1]?.toUpperCase()
    || raw.split('/').map((x) => x.trim()).find((part, index, parts) => index > 0 && parts[index - 1] === 'NAT' && /^[A-Z]{3}$/.test(part))
    || '';
}

function flightDateToUtc(flightDate) {
  const match = String(flightDate || '').toUpperCase().match(/^(\d{2})([A-Z]{3})(\d{2})$/);
  if (!match) return NaN;
  const month = MONTH_INDEX[match[2]];
  if (month === undefined) return NaN;
  return Date.UTC(2000 + Number(match[3]), month, Number(match[1]));
}

function extractTicketNoFromSection(section) {
  const adultTicketNo = String(section || '').match(/(?<![A-Z0-9/])TKNE\/(?!INF)(\d{10,})(?:\/\d+)?\b/i)?.[1] || '';
  const infantTicketNo = String(section || '').match(/\bET\s+TKNE\/INF(\d{10,})\/\d+\b/i)?.[1] || '';
  return adultTicketNo || infantTicketNo;
}

function isSameKnownTicket(a, b) {
  const ticketA = String(a || '').trim();
  const ticketB = String(b || '').trim();
  return Boolean(ticketA && ticketB && ticketA === ticketB);
}

function extractSeatAfterBn(text) {
  return (String(text || '').match(/BN\s*\d{1,3}\b\s+\*?(\d{1,3}[A-Z])\b/i)?.[1] || '').toUpperCase();
}

function cabinFromSeat(seat) {
  const row = Number(String(seat || '').match(/\d{1,3}/)?.[0] || 0);
  if (row >= 1 && row <= 2) return 'First';
  if (row >= 6 && row <= 20) return 'Business';
  if (row >= 31 && row <= 74) return 'Economy';
  return 'Economy';
}

function getOutboundLines(section) {
  return String(section || '').match(/^\s*X?O\/[^\n\r]*/gim) || [];
}

function getActiveOutboundLine(section) {
  return getOutboundLines(section).find((line) => !/\bDELETED\b/i.test(line)) || '';
}

function getPassengerRecordOutboundLine(section) {
  const outboundLines = getOutboundLines(section);
  return outboundLines.find((line) => !/\bDELETED\b/i.test(line)) || outboundLines[0] || '';
}

function getFlightDateFromTimestamp(timestamp) {
  if (!timestamp) return null;
  const m = timestamp.match(/^(\d{4})\s+([A-Za-z]+)\s+(\d{2}),/);
  if (!m) return null;
  const mon = normalizeMonthName(m[2]).slice(0, 3);
  if (MONTH_INDEX[mon] === undefined) return null;
  const yy = m[1].slice(-2);
  return `${m[3]}${mon}${yy}`;
}

function getYmdFromTimestamp(timestamp) {
  if (!timestamp) return null;
  const m = timestamp.match(/^(\d{4})\s+([A-Za-z]+)\s+(\d{2}),/);
  if (!m) return null;
  const mm = MONTH_NUMBER[normalizeMonthName(m[2])];
  if (!mm) return null;
  return `${m[1]}-${mm}-${m[3]}`;
}

function escapeRegExp(value) {
  return String(value || '').replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
}


function flightDateToYmd(flightDate) {
  const m = String(flightDate || '').toUpperCase().match(/^(\d{2})([A-Z]{3})(\d{2})$/);
  if (!m) return null;
  const monMap = { JAN: '01', FEB: '02', MAR: '03', APR: '04', MAY: '05', JUN: '06', JUL: '07', AUG: '08', SEP: '09', OCT: '10', NOV: '11', DEC: '12' };
  const mm = monMap[m[2]];
  if (!mm) return null;
  return `20${m[3]}-${mm}-${m[1]}`;
}


function ymdToUtcDate(ymd) {
  const m = String(ymd || '').match(/^(\d{4})-(\d{2})-(\d{2})$/);
  if (!m) return null;
  return new Date(Date.UTC(Number(m[1]), Number(m[2]) - 1, Number(m[3])));
}

function addDaysUtc(date, days) {
  if (!(date instanceof Date) || Number.isNaN(date.getTime())) return null;
  return new Date(date.getTime() + (days * 86400000));
}

function dateToYmd(date) {
  if (!(date instanceof Date) || Number.isNaN(date.getTime())) return '';
  return `${date.getUTCFullYear()}-${String(date.getUTCMonth() + 1).padStart(2, '0')}-${String(date.getUTCDate()).padStart(2, '0')}`;
}

function dateToDdMon(date) {
  if (!(date instanceof Date) || Number.isNaN(date.getTime())) return '';
  const mons = ['JAN', 'FEB', 'MAR', 'APR', 'MAY', 'JUN', 'JUL', 'AUG', 'SEP', 'OCT', 'NOV', 'DEC'];
  return `${String(date.getUTCDate()).padStart(2, '0')}${mons[date.getUTCMonth()]}`;
}

function dateToDdMonYy(date) {
  if (!(date instanceof Date) || Number.isNaN(date.getTime())) return '';
  return `${dateToDdMon(date)}${String(date.getUTCFullYear()).slice(-2)}`;
}

function dateToEmailSubjectDate(date) {
  if (!(date instanceof Date) || Number.isNaN(date.getTime())) return '';
  const mons = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  return `${mons[date.getUTCMonth()]}-${String(date.getUTCDate()).padStart(2, '0')}`;
}

function subtractMinutesFromTime(hhmm, minutes) {
  const m = String(hhmm || '').match(/^(\d{2})(\d{2})$/);
  if (!m) return '';
  const total = ((Number(m[1]) * 60) + Number(m[2]) - minutes + 1440) % 1440;
  return `${String(Math.floor(total / 60)).padStart(2, '0')}${String(total % 60).padStart(2, '0')}`;
}

const MAINLAND_CHINA_DESTINATIONS = new Set([
  'AAT','AKA','AKU','AQG','AVA','BAV','BHY','BPX','BSD','CAN','CGD','CGO','CGQ','CIF','CIH','CKG','CSX','CTU','CZX','DAT','DAX','DDG','DIG','DLC','DLU','DNH','DOY','DSN','DYG','ENH','FOC','FUG','FUO','HAK','HDG','HEK','HET','HFE','HGH','HIA','HJJ','HLD','HLH','HRB','HSN','HTN','HUZ','HYN','INC','IQM','JDZ','JGN','JHG','JIC','JIL','JIU','JJN','JMU','JNG','JNZ','JSJ','JUZ','KHG','KHN','KMG','KOW','KRL','KRY','KWE','KWL','LCX','LHW','LJG','LLB','LLF','LNJ','LUM','LXA','LYA','LYG','LYI','LZH','LZO','MDG','MIG','MXZ','NAO','NBS','NDG','NGB','NKG','NLT','NNG','NNY','NTG','NZH','PEK','PKX','PVG','SHA','SHE','SIA','SJW','SWA','SYM','SYX','SZX','TAO','TCG','TEN','TFU','TNA','TSN','TVS','TXN','TYN','URC','UYN','WEF','WEH','WHA','WNH','WNZ','WUA','WUH','WUS','WUX','WUZ','XFN','XIC','XIY','XMN','XNN','XUZ','YBP','YCU','YIC','YIH','YIN','YIW','YNJ','YNT','YNZ','YTY','YUS','ZAT','ZHA','ZUH','ZYI'
]);

function normalizeOperationalFlightNo(flightNo) {
  const value = String(flightNo || '').trim().toUpperCase();
  const m = value.match(/^([A-Z]+)0*(\d+)([A-Z]?)$/);
  return m ? `${m[1]}${Number(m[2])}${m[3]}` : value;
}

function sameOperationalFlightNo(left, right) {
  return normalizeOperationalFlightNo(left) === normalizeOperationalFlightNo(right);
}

function isIrregularOperationalFlight(flightNo) {
  const normalized = normalizeOperationalFlightNo(flightNo);
  return normalized === 'MU9586' || /[A-Z]$/.test(normalized);
}

function sectionMatchesFlightOperationDate(sectionObj, targetYmd, flightNo) {
  if (!targetYmd || isIrregularOperationalFlight(flightNo)) return true;
  const sectionYmd = getYmdFromTimestamp(sectionObj?.timestamp);
  return !sectionYmd || sectionYmd === targetYmd;
}

function matchesSyFlightRecord(recordFlightNo, recordFlightDate, syInfo) {
  if (!sameOperationalFlightNo(recordFlightNo, syInfo?.flightNo)) return false;
  // A recovery flight can retain the original scheduled date in SY while
  // subsequent PR/PD entries are stamped with the operating date.
  return isIrregularOperationalFlight(syInfo?.flightNo)
    || String(recordFlightDate || '').toUpperCase() === String(syInfo?.flightDate || '').toUpperCase();
}

function normalizeJcsyFlightNo(flightNo) {
  const m = String(flightNo || '').trim().toUpperCase().match(/^([A-Z]+)0*(\d+)([A-Z]?)$/);
  if (!m) return String(flightNo || '').trim().toUpperCase();
  return `${m[1]}${m[2].padStart(4, '0')}${m[3]}`;
}

function parseJcsyCountTriple(value = '') {
  const match = String(value || '').match(/^(\d{2})\/(\d{2,3})\/(\d{3})/);
  if (!match) return { first: 0, business: 0, economy: 0, total: 0 };
  const first = Number(match[1]) || 0;
  const business = Number(match[2]) || 0;
  const economy = Number(match[3]) || 0;
  return { first, business, economy, total: first + business + economy };
}

function parseJcsyDeparture(raw = '') {
  const value = String(raw || '').trim().toUpperCase();
  const match = value.match(/^(\d{4})(?:\+(\d+))?$/);
  if (!match) return { value, pvgOnly: true, overnight: false, sameDayTransfer: false };
  const minutes = Number(match[1].slice(0, 2)) * 60 + Number(match[1].slice(2));
  const dayOffset = match[2] ? Number(match[2]) : 0;
  return {
    value,
    pvgOnly: false,
    overnight: dayOffset > 2 || (dayOffset === 2 && minutes >= 120),
    sameDayTransfer: dayOffset === 1 || (dayOffset === 2 && minutes < 120)
  };
}

function parseJcsyRows(content) {
  const seen = new Set();
  return String(content || '').split(/\r?\n/).map((line) => {
    const m = line.match(/^\s*([A-Z]{2}\d{3,4})\s+\/([A-Z]{3})\/\s+(?:(\d{4}(?:\+\d)?)\s+)?(\d{2}\/\d{2,3}\/\d{3})\b/i);
    if (!m) return null;
    const booked = parseJcsyCountTriple(m[4]);
    const departure = parseJcsyDeparture(m[3] || '');
    const destination = m[2].toUpperCase();
    const isDomestic = MAINLAND_CHINA_DESTINATIONS.has(destination);
    const row = {
      flightNo: m[1].toUpperCase(),
      destination,
      dest: destination,
      departure: departure.value,
      depart: departure.value,
      first: booked.first,
      business: booked.business,
      economy: booked.economy,
      total: booked.total,
      market: isDomestic ? 'Domestic' : 'International',
      category: departure.pvgOnly ? 'pvgOnly' : (departure.overnight ? 'overnight' : (isDomestic ? 'domestic' : 'international')),
      isDomestic,
      pvgOnly: departure.pvgOnly,
      sameDayTransfer: departure.sameDayTransfer,
      overnight: departure.overnight
    };
    // Terminal logs can contain the same PN page more than once (for example,
    // when an operator copies the response again).  A JCSY itinerary has one
    // row per onward flight, so counting an identical row twice inflates the
    // transfer totals even though the report's ##TOTAL## remains unchanged.
    const signature = [row.flightNo, row.destination, row.departure, row.first, row.business, row.economy].join('|');
    if (seen.has(signature)) return null;
    seen.add(signature);
    return row;
  }).filter(Boolean);
}

function findJcsyInfo(sections, flightNo, flightYmd, formatTime, fallbackYmd = '') {
  const dateCandidates = [flightYmd, fallbackYmd]
    .map((ymd) => dateToDdMon(ymdToUtcDate(ymd)))
    .filter(Boolean);
  const flightDate = dateCandidates[0] || '';
  const jcsyFlightNo = normalizeJcsyFlightNo(flightNo);
  const canonicalFlight = normalizeOperationalFlightNo(flightNo);
  const canonicalParts = canonicalFlight.match(/^([A-Z]+)(\d+)([A-Z]?)$/);
  const flightNoPattern = canonicalParts
    ? `${escapeRegExp(canonicalParts[1])}0*${escapeRegExp(canonicalParts[2])}${escapeRegExp(canonicalParts[3])}`
    : escapeRegExp(jcsyFlightNo);
  const matchesForDate = (flightDateToken) => {
    const flightDatePattern = escapeRegExp(flightDateToken);
    return Boolean(jcsyFlightNo && flightDatePattern) ? sections.filter((sectionObj) => {
      const content = String(sectionObj.content || '').toUpperCase();
      return /^>\s*JCSY\s*:/im.test(content)
        // JCSY only prints ##TOTAL## after the final page. Operators commonly
        // paste the displayed JCSY page(s) before that footer, so requiring it
        // discarded the current rows and left the UI showing older figures.
        && parseJcsyRows(content).length > 0
        && new RegExp(`\\bJCSY:\\s*${flightNoPattern}/${flightDatePattern}/LAX,O\\b`, 'im').test(content);
    }) : [];
  };
  const matches = dateCandidates.reduce((found, flightDateToken) => (found.length ? found : matchesForDate(flightDateToken)), []);
  const sectionObj = matches.sort((a, b) => parseSectionTimestamp(b.timestamp) - parseSectionTimestamp(a.timestamp))[0] || null;
  const rows = parseJcsyRows(sectionObj?.content || '');
  // Rows arrive before PN has reached the final page. Keep them available for
  // the dashboard, but never treat a first-page snapshot as ready to send.
  const totalMatches = [...String(sectionObj?.content || '').matchAll(/^\s*##TOTAL##\s*\/\s*(\d{2}\/\d{2,3}\/\d{3})\b/gim)];
  const bookedTotal = totalMatches.length ? parseJcsyCountTriple(totalMatches.at(-1)[1]) : null;
  const parsedBookedTotal = rows.reduce((sum, row) => ({
    first: sum.first + row.first,
    business: sum.business + row.business,
    economy: sum.economy + row.economy,
    total: sum.total + row.total
  }), { first: 0, business: 0, economy: 0, total: 0 });
  const paginationComplete = Boolean(bookedTotal && rows.length &&
    ['first', 'business', 'economy'].every((cabin) => parsedBookedTotal[cabin] === bookedTotal[cabin]));
  const groups = {
    domestic: rows.filter((row) => row.category === 'domestic'),
    international: rows.filter((row) => row.category === 'international'),
    overnight: rows.filter((row) => row.category === 'overnight'),
    pvgOnly: rows.filter((row) => row.category === 'pvgOnly')
  };
  const domestic = groups.domestic.reduce((sum, row) => sum + row.total, 0);
  const international = groups.international.reduce((sum, row) => sum + row.total, 0);
  return {
    complete: Boolean(sectionObj),
    paginationComplete,
    bookedTotal,
    parsedBookedTotal,
    time: formatTime(sectionObj?.commandTimestamp || sectionObj?.timestamp),
    timestamp: sectionObj?.timestamp || '',
    flightNo: jcsyFlightNo,
    flightDate,
    domestic,
    international,
    overnight: groups.overnight.length,
    pvgOnly: groups.pvgOnly.length,
    total: domestic + international,
    rows,
    groups
  };
}

function parseCrewManifestRowsFromSections(sections, flightNo, flightYmd, operationYmd = flightYmd) {
  const rows = [];
  const seen = new Set();
  const expectedFlight = normalizeOperationalFlightNo(flightNo);
  const expectedDate = flightYmd ? dateToDdMonYy(ymdToUtcDate(flightYmd)) : '';
  sections.forEach((sectionObj) => {
    const ymd = getYmdFromTimestamp(sectionObj.timestamp);
    const content = String(sectionObj.content || '');
    if (operationYmd && ymd && ymd !== operationYmd) return;
    if (!/^>\s*CWD\b/im.test(content) && !/\bCWD\s*:/i.test(content)) return;
    let activeManifest = false;
    content.split(/\r?\n/).forEach((line) => {
      const header = line.match(/\bCWD\s*:\s*([A-Z]{2}0*\d+[A-Z]?)\/(\d{2}[A-Z]{3}\d{2})\b[^\n\r]*?CREW\s+NUMBER\s*:\s*(\d+)/i);
      if (header) {
        const headerFlight = normalizeOperationalFlightNo(header[1]);
        const headerDate = header[2].toUpperCase();
        activeManifest = (!expectedFlight || headerFlight === expectedFlight) && (!expectedDate || headerDate === expectedDate);
        return;
      }
      if (!activeManifest) return;
      const match = line.match(/^\s*(\d+)\.[^\n\r]*?\b([A-Z]{1,3}\d{5,9})\b/i);
      if (!match) return;
      const no = Number(match[1]);
      const passport = match[2].toUpperCase();
      if (seen.has(passport)) return;
      seen.add(passport);
      rows.push({
        no,
        passport
      });
    });
  });
  return rows.sort((a, b) => a.no - b.no);
}

function enrichCrewApisFromLog(log, info, targetYmd, preparationLog = log, completedSteps = {}) {
  const sections = splitLogicalSections(log);
  const flightNo = String(info?.flightNo || '').trim().toUpperCase();
  const flightYmd = flightDateToYmd(info?.flightDate) || targetYmd || null;
  const operationYmd = isIrregularOperationalFlight(flightNo) ? (targetYmd || flightYmd) : flightYmd;
  const sameDaySections = sections.filter((sectionObj) => {
    const ymd = getYmdFromTimestamp(sectionObj.timestamp);
    return Boolean(operationYmd && ymd && ymd === operationYmd);
  });
  const formatTime = (timestamp) => {
    const m = String(timestamp || '').match(/(\d{2}:\d{2}:\d{2})$/);
    return m?.[1] || '';
  };
  const findCommand = (regex, options = {}) => {
    const { requireAccepted = false, isSuccessful = null } = options;
    const matches = sameDaySections.filter((item) => {
      const content = String(item.content || '').toUpperCase();
      regex.lastIndex = 0;
      return regex.test(content)
        && (!requireAccepted || /\bACCEPTED\b/.test(content))
        && (!isSuccessful || isSuccessful(content));
    });
    if (!matches.length) return { complete: false, time: '', timestamp: '' };
    const sectionObj = matches.reduce((latest, item) => (
      parseSectionTimestamp(item.timestamp) >= parseSectionTimestamp(latest.timestamp) ? item : latest
    ), matches[0]);
    return { complete: true, time: formatTime(sectionObj.timestamp), timestamp: sectionObj.timestamp || '' };
  };
  const findAcceptedCommand = (regex) => findCommand(regex, { requireAccepted: true });
  const hasCommand = (regex) => findCommand(regex);
  const lrPrefix = flightNo
    ? `LR\\s+${escapeRegExp(flightNo)}\\/\\.\\/LAX\\/CWI`
    : 'LR\\s+[A-Z0-9]+\\/\\.\\/LAX\\/CWI';
  const checks = completedSteps.crewApis?.complete ? (completedSteps.crewApis.checks || []) : [
    { key: 'ncwl', label: 'NCWL', ...findAcceptedCommand(/^>[ \t]*NCWL[ \t]*(?::[ \t]*)?$/im) },
    { key: 'cwd', label: 'CWD', ...hasCommand(/^>\s*CWD\s*:/im) },
    { key: 'crew1', label: 'LAXAPMU', ...findAcceptedCommand(new RegExp(`^>\\s*${lrPrefix}\\/LAXAPMU\\/PEKKN1E`, 'im')) },
    { key: 'crew2', label: 'CWI/N', ...findAcceptedCommand(new RegExp(`^>\\s*${lrPrefix}\\/N`, 'im')) },
    { key: 'crew3', label: 'BJSCCXH', ...findAcceptedCommand(new RegExp(`^>\\s*${lrPrefix}\\/BJSCCXH`, 'im')) }
  ];
  const crewApisPrimaryCheck = checks.find((item) => item.key === 'crew2') || null;
  const crewApisComplete = Boolean(completedSteps.crewApis?.complete || crewApisPrimaryCheck?.complete);
  const crewApisTime = completedSteps.crewApis?.time || crewApisPrimaryCheck?.time || '';
  const ccl = completedSteps.ccl?.complete ? completedSteps.ccl : findCommand(/^>\s*CCL\s*:/im, { isSuccessful: isCclClosedContent });
  const ccSections = completedSteps.cc?.complete ? [] : sameDaySections.filter((item) => isCcAirportClosedContent(item.content));
  const ccSection = ccSections.sort((a, b) => parseSectionTimestamp(b.timestamp) - parseSectionTimestamp(a.timestamp))[0] || null;
  const syCcTime = info?.statusCode === 'CC' ? String(info.statusTime || '').trim() : '';
  const cc = completedSteps.cc?.complete ? completedSteps.cc : ccSection
    ? { complete:true, time:formatTime(ccSection.timestamp), timestamp:ccSection.timestamp || '' }
    : syCcTime
      ? { complete:true, time:`${syCcTime.slice(0, 2)}:${syCcTime.slice(2)}`, timestamp:'' }
      : { complete:false, time:'', timestamp:'' };
  const jcsy = findJcsyInfo(sections, flightNo, flightYmd, formatTime, targetYmd);
  const baseYmd = targetYmd || flightYmd;
  const baseDateUtc = ymdToUtcDate(baseYmd);
  const netSearchYmd = flightYmd || baseYmd;
  const netDateUtc = ymdToUtcDate(netSearchYmd);
  const netFlightDate = dateToDdMonYy(netDateUtc);
  const netMatch = !completedSteps.net?.complete && Boolean(flightNo && netFlightDate) ? sections
    .filter((sectionObj) => {
      const ymd = getYmdFromTimestamp(sectionObj.timestamp);
      const content = String(sectionObj.content || '').toUpperCase();
      return ymd === netSearchYmd && /^>\s*PD\*,NET\b/im.test(content);
    })
    .sort((a, b) => parseSectionTimestamp(b.timestamp) - parseSectionTimestamp(a.timestamp))[0] || null : null;
  const netComplete = Boolean(completedSteps.net?.complete || netMatch);
  const netTime = completedSteps.net?.time || formatTime(netMatch?.timestamp);
  const emailBaseDateUtc = ymdToUtcDate(flightYmd || baseYmd);
  const gdEmailDate = dateToDdMonYy(emailBaseDateUtc);
  const gdEmailSubject = flightNo && gdEmailDate ? `GD for ${flightNo}/${gdEmailDate}` : '';
  const crewManifestRows = completedSteps.gdCheck?.complete ? (completedSteps.gdCheck.crew || []) : parseCrewManifestRowsFromSections(sections, flightNo, flightYmd, operationYmd);
  const nextDayDateUtc = addDaysUtc(emailBaseDateUtc, 1);
  const nextDayEmailDate = dateToEmailSubjectDate(nextDayDateUtc);
  const nextDayEmailSubject = flightNo && nextDayEmailDate ? `${flightNo} ${nextDayEmailDate} flight information details` : '';
  const commandBaseDateUtc = ymdToUtcDate(flightYmd || baseYmd);
  const commandDateUtc = addDaysUtc(commandBaseDateUtc, 2);
  const commandDate = dateToDdMon(commandDateUtc);
  const commandFlightDateFull = commandDate && commandDateUtc ? `${commandDate}${String(commandDateUtc.getUTCFullYear()).slice(-2)}` : '';
  // Preparation commands target a future flight date, so read them before dashboard date scoping.
  const preparationSections = completedSteps.initialFlight?.complete && completedSteps.bdtChg?.complete ? [] : preparationLog === log ? sections : splitLogicalSections(preparationLog);
  const commandSections = preparationSections.filter((sectionObj) => {
    const ymd = getYmdFromTimestamp(sectionObj.timestamp);
    return Boolean(baseYmd && ymd && ymd === baseYmd);
  });
  const commandFind = (regex) => {
    const matches = commandSections.filter((sectionObj) => {
      const content = String(sectionObj.content || '').toUpperCase();
      regex.lastIndex = 0;
      return regex.test(content);
    });
    if (!matches.length) return { complete: false, time: '', timestamp: '' };
    const sectionObj = matches.sort((a, b) => parseSectionTimestamp(b.timestamp) - parseSectionTimestamp(a.timestamp))[0];
    return { complete: true, time: formatTime(sectionObj.timestamp), timestamp: sectionObj.timestamp || '' };
  };
  const futureSy = completedSteps.bdtChg?.complete ? null : preparationSections
    .filter((sectionObj) => getYmdFromTimestamp(sectionObj.timestamp) === baseYmd)
    .map((sectionObj) => parseSYSection(sectionObj))
    .filter((item) => item && item.flightNo === flightNo && item.flightDate === commandFlightDateFull)
    .sort((a, b) => String(b.statusDisplay || '').localeCompare(String(a.statusDisplay || '')))[0] || null;
  const commandFlightNo = escapeRegExp(flightNo);
  const commandFlightDate = escapeRegExp(commandDate);
  const initialFlight = completedSteps.initialFlight?.complete ? completedSteps.initialFlight : Boolean(flightNo && commandDate)
    ? commandFind(new RegExp(`^>\\s*IF\\s+${commandFlightNo}/${commandFlightDate}(?:\\s|$)`, 'im'))
    : { complete: false, time: '', timestamp: '' };
  const expectedBdt = subtractMinutesFromTime(futureSy?.sd, 45) || String(futureSy?.bdt || '').trim() || subtractMinutesFromTime(info?.sd, 45) || String(info?.bdt || '').trim();
  const bdtChg = completedSteps.bdtChg?.complete ? completedSteps.bdtChg : Boolean(flightNo && commandDate && expectedBdt)
    ? commandFind(new RegExp(`^>\\s*FU\\s+${commandFlightNo}/${commandFlightDate}/LAX/BDT/${escapeRegExp(expectedBdt)}(?:\\s|$)`, 'im'))
    : { complete: false, time: '', timestamp: '' };
  return {
    complete: crewApisComplete && ccl.complete && cc.complete,
    jcsy,
    gdCheckQuery: {
      flightNo,
      flightDate: gdEmailDate,
      emailSubjectDate: gdEmailDate,
      emailSubject: gdEmailSubject,
      expectedFlight: { flightNo: info.flightNo, flightDate: info.flightDate, aircraftRegistration: info.aircraftRegistration },
      crew: crewManifestRows
    },
    nextDayInfoQuery: {
      flightNo,
      flightDate: nextDayEmailDate,
      emailSubjectDate: nextDayEmailDate,
      emailSubject: nextDayEmailSubject
    },
    steps: [
      {
        key: 'crewApis',
        label: 'Crew APIS',
        complete: crewApisComplete,
        time: crewApisTime,
        tooltip: crewApisTime ? `CWI/N ${crewApisTime}` : 'CWI/N not entered',
        checks
      },
      {
        key: 'gdCheck',
        label: 'GD CHECK',
        complete: Boolean(completedSteps.gdCheck?.complete),
        time: completedSteps.gdCheck?.time || '',
        tooltip: gdEmailSubject ? `GD attachment search pending: ${gdEmailSubject}` : 'GD email subject unavailable',
        searched: false,
        details: {},
        detailText: '',
        crew: crewManifestRows
      },
      {
        key: 'nextDayInfo',
        label: 'NEXTDAY INFO',
        complete: Boolean(completedSteps.nextDayInfo?.complete),
        time: completedSteps.nextDayInfo?.time || '',
        tooltip: nextDayEmailSubject ? `Sent email search pending: ${nextDayEmailSubject}` : 'NEXTDAY INFO email subject unavailable',
        searched: false,
        details: {},
        detailText: ''
      },
      {
        key: 'net',
        label: 'NET',
        complete: netComplete,
        time: netTime,
        tooltip: netComplete ? `PD*,NET ${flightNo}/${netFlightDate} ${netTime}` : `PD*,NET ${flightNo}/${netFlightDate || '------'} not found`
      },
      {
        key: 'ccl',
        label: 'CCL',
        complete: ccl.complete,
        time: ccl.time,
        tooltip: ccl.time ? `CCL ${ccl.time}` : 'CCL not entered'
      },
      {
        key: 'cc',
        label: 'CC',
        complete: cc.complete,
        time: cc.time,
        tooltip: cc.time ? `CC ${cc.time}` : 'CC not entered'
      },
      {
        key: 'initialFlight',
        label: 'Initial flight',
        complete: initialFlight.complete,
        time: initialFlight.time,
        tooltip: initialFlight.complete ? `IF ${flightNo}/${commandDate} ${initialFlight.time}` : `IF ${flightNo}/${commandDate} not entered`
      },
      {
        key: 'bdtChg',
        label: 'BDT CHG',
        complete: bdtChg.complete,
        time: bdtChg.time,
        tooltip: bdtChg.complete ? `FU ${flightNo}/${commandDate}/LAX/BDT/${expectedBdt} ${bdtChg.time}` : `FU ${flightNo}/${commandDate}/LAX/BDT/${expectedBdt || '----'} not entered`
      }
    ]
  };
}

function parseSYSection(sectionObj) {
  const section = sectionObj.content || '';
  const flightMatch = section.match(/SY:\s*([A-Z0-9]+)\/(\d{2}[A-Z]{3}\d{2})/i);
  if (!flightMatch) return null;

  const aircraftMatch = section.match(/\n\s*(\d{3})\/([A-Z0-9]+)\/([A-Z0-9-]+)\b/i);
  const timeMatch = section.match(/\bBDT(\d{4})\s+SD(\d{4})\s+ED(\d{4})\b/i);
  const catLine = section.match(/\bCAT\/[^\n\r]*/i)?.[0] || '';
  const routeLine = section.match(/\*[^\n\r]*\bR\d{3}\/\d{3}\/\d{3}[^\n\r]*/i)?.[0] || '';

  const reservation = section.match(/\bR(\d{3})\/(\d{3})\/(\d{3})\b/i);
  const reservationTicketed = section.match(/\bRET(\d{3})\/(\d{3})\/(\d{3})\b/i);
  const checkedIn = section.match(/\bC(\d{3})\/(\d{3})\/(\d{3})\b/i);
  const checkedInTicketed = section.match(/\bCET(\d{3})\/(\d{3})\/(\d{3})\b/i);
  const bags = section.match(/\bB(\d{4})\/(\d{6})\b/i);

  const chd = section.match(/\bCHD(\d{3})\b/i)?.[1] || null;
  const inf = section.match(/\bI(\d{2})\b/i)?.[1] || null;
  const statusMatch = section.match(/\b(OP|CI\d{4}|CCL\d{4}|CC\d{4})\/NAM\b/i);
  const statusRaw = statusMatch?.[1]?.toUpperCase() || null;
  const statusCode = statusRaw
    ? (statusRaw.startsWith('CCL') ? 'CCL' : statusRaw.startsWith('CC') ? 'CC' : statusRaw.startsWith('CI') ? 'CI' : 'OP')
    : null;
  const statusTime = statusRaw && statusCode !== 'OP' ? statusRaw.slice(statusCode.length) : null;
  const statusDisplay = statusCode ? (statusTime ? `${statusCode}${statusTime}` : statusCode) : null;

  return {
    flightNo: flightMatch[1].toUpperCase(),
    flightDate: flightMatch[2].toUpperCase(),
    aircraftType: aircraftMatch?.[1] ? `${aircraftMatch[1]}-${aircraftMatch[2]}` : null,
    aircraftTypeRaw: aircraftMatch?.[0]?.trim() || null,
    aircraftRegistration: aircraftMatch?.[3] || null,
    gate: section.match(/\bGTD\/(\d{1,4})\b/i)?.[1] || null,
    bdt: timeMatch?.[1] || null,
    sd: timeMatch?.[2] || null,
    ed: timeMatch?.[3] || null,
    rkMessage: catLine || routeLine || null,
    reservation,
    reservationTicketed,
    checkedIn,
    checkedInTicketed,
    bags,
    inf,
    chd,
    statusCode,
    statusTime,
    statusDisplay,
    chdList: []
  };
}

function parseDobYYMMDD(dobRaw, atDateUtc = null) {
  if (!/^\d{6}$/.test(dobRaw || '')) return null;
  const yy = Number(dobRaw.slice(0, 2));
  const mm = Number(dobRaw.slice(2, 4));
  const dd = Number(dobRaw.slice(4, 6));
  if (mm < 1 || mm > 12 || dd < 1 || dd > 31) return null;
  let fullYear = yy >= 70 ? 1900 + yy : 2000 + yy;
  if (atDateUtc && Date.UTC(fullYear, mm - 1, dd) > atDateUtc.getTime()) fullYear -= 100;
  return new Date(Date.UTC(fullYear, mm - 1, dd));
}

function parseDobRaw(dobRaw, atDateUtc = null) {
  const raw = String(dobRaw || '').trim().toUpperCase();
  const monthMap = { JAN: 0, FEB: 1, MAR: 2, APR: 3, MAY: 4, JUN: 5, JUL: 6, AUG: 7, SEP: 8, OCT: 9, NOV: 10, DEC: 11 };
  if (/^\d{6}$/.test(raw)) return parseDobYYMMDD(raw, atDateUtc);
  let m = raw.match(/^(\d{4})(\d{2})(\d{2})$/);
  if (m) return new Date(Date.UTC(Number(m[1]), Number(m[2]) - 1, Number(m[3])));
  m = raw.match(/^(\d{4})-(\d{2})-(\d{2})$/);
  if (m) return new Date(Date.UTC(Number(m[1]), Number(m[2]) - 1, Number(m[3])));
  m = raw.match(/^(\d{2})([A-Z]{3})(\d{2}|\d{4})$/);
  if (m && monthMap[m[2]] !== undefined) {
    const yy = Number(m[3]);
    let fullYear = m[3].length === 4 ? yy : (yy >= 70 ? 1900 + yy : 2000 + yy);
    if (m[3].length === 2 && atDateUtc && Date.UTC(fullYear, monthMap[m[2]], Number(m[1])) > atDateUtc.getTime()) fullYear -= 100;
    return new Date(Date.UTC(fullYear, monthMap[m[2]], Number(m[1])));
  }
  return null;
}

function formatDobDate(dobDate) {
  if (!dobDate) return '';
  return `${dobDate.getUTCFullYear()}-${String(dobDate.getUTCMonth() + 1).padStart(2, '0')}-${String(dobDate.getUTCDate()).padStart(2, '0')}`;
}

function getAgeYearsAtDate(dob, atDateUtc) {
  if (!dob || !atDateUtc) return null;
  let age = atDateUtc.getUTCFullYear() - dob.getUTCFullYear();
  const hasHadBirthday =
    atDateUtc.getUTCMonth() > dob.getUTCMonth() ||
    (atDateUtc.getUTCMonth() === dob.getUTCMonth() && atDateUtc.getUTCDate() >= dob.getUTCDate());
  if (!hasHadBirthday) age -= 1;
  return age;
}

function hasChdServiceCode(section) {
  return /\bCHD1\/\d+\b/i.test(section || '');
}

function enrichCHDListFromLog(log, syInfo, targetYmd = null) {
  if (!log || !syInfo?.flightNo || !syInfo?.flightDate) return [];
  const sections = splitLogicalSections(log);
  const chdByBn = new Map();

  const flightDateMatch = syInfo.flightDate.match(/^(\d{2})([A-Z]{3})(\d{2})$/);
  const monthMap = { JAN: 0, FEB: 1, MAR: 2, APR: 3, MAY: 4, JUN: 5, JUL: 6, AUG: 7, SEP: 8, OCT: 9, NOV: 10, DEC: 11 };
  const atDateUtc = flightDateMatch
    ? new Date(Date.UTC(Number(`20${flightDateMatch[3]}`), monthMap[flightDateMatch[2]], Number(flightDateMatch[1])))
    : null;

  for (const sectionObj of sections) {
    const section = sectionObj.content || '';
    if (!section.includes('PR:')) continue;
    if (!sectionMatchesFlightOperationDate(sectionObj, targetYmd, syInfo.flightNo)) continue;
    const prMatch = section.match(/PR:\s*([A-Z0-9]+)\/(\d{2}[A-Z]{3}\d{2})/i);
    if (!prMatch) continue;
    if (!matchesSyFlightRecord(prMatch[1], prMatch[2], syInfo)) continue;

    const paxMatch = section.match(/\n\s*\d+\.\s*([A-Z\/]+).*?\bBN(\d{1,3})\b.*?(?:\*?(\d+[A-Z]))?/i);
    if (!paxMatch) continue;
    const name = (paxMatch[1] || '').trim();
    const bn = (paxMatch[2] || '').padStart(3, '0');
    const paxInfo = section.match(/PAX INFO\s*:\s*([^\n\r]+)/i)?.[1] || '';
    const dobRaw = paxInfo.match(/DOB\/?\s*[:\/-]?\s*(\d{6,8}|\d{2}[A-Z]{3}\d{2,4}|\d{4}-\d{2}-\d{2})/i)?.[1] || null;
    const dobKey = String(dobRaw || '').toUpperCase();
    const dobDate = parseDobRaw(dobRaw, atDateUtc);
    const ageYears = getAgeYearsAtDate(dobDate, atDateUtc);
    const hasChdCode = hasChdServiceCode(section);
    const isChdByAge = Number.isInteger(ageYears) && ageYears >= 2 && ageYears < 12;
    const isChd = isChdByAge || hasChdCode;
    if (!isChd) continue;

    if (!chdByBn.has(bn)) {
      chdByBn.set(bn, {
        name,
        bn,
        dob: formatDobDate(dobDate) || '-',
        hasChdCode,
        isChdByAge
      });
      continue;
    }

    const existing = chdByBn.get(bn);
    if (hasChdCode && !existing.hasChdCode) {
      existing.hasChdCode = true;
    }
    if (isChdByAge && !existing.isChdByAge) {
      existing.isChdByAge = true;
    }
  }

  return Array.from(chdByBn.values()).sort((a, b) => Number(a.bn) - Number(b.bn));
}

function extractPassportCountryCodes(section) {
  const passportCountryFields = extractPassportCountryFields(section);
  return [
    passportCountryFields.passportNatCode,
    passportCountryFields.passportIssueCode
  ].filter(Boolean);
}

function extractPassportCountryFields(section) {
  const paxPassport = (section.match(/PASSPORT\s*:\s*([^\n\r]+)/i)?.[1] || '').trim().toUpperCase();
  const fields = {
    passportNatCode: '',
    passportIssueCode: ''
  };

  if (paxPassport) {
    const parts = paxPassport.split('/').map((x) => x.trim());
    const natIndex = parts.indexOf('NAT');
    if (natIndex >= 0 && /^[A-Z]{3}$/.test(parts[natIndex + 1] || '')) {
      fields.passportNatCode = parts[natIndex + 1];
    }

    // The host passport layout contains both the document issue date and the
    // expiry date before the issuing-country code.  Looking at the first
    // six-digit field therefore mistakes the issue date for the expiry date
    // and leaves otherwise valid records stuck in WEB/EDI/RS.
    let expiryIndex = -1;
    for (let index = parts.length - 2; index >= 0; index -= 1) {
      if (/^\d{6}$/.test(parts[index]) && /^[A-Z]{3}$/.test(parts[index + 1] || '')) {
        expiryIndex = index;
        break;
      }
    }
    if (expiryIndex >= 0 && /^[A-Z]{3}$/.test(parts[expiryIndex + 1] || '')) {
      fields.passportIssueCode = parts[expiryIndex + 1];
    }
  }

  return fields;
}

function extractBookingName(section) {
  const m = section.match(/\n\s*\d+\.\s*([A-Z]+)\/([A-Z]+)/i);
  if (!m) return null;
  return { last: m[1].toUpperCase(), first: m[2].toUpperCase() };
}

function isReversedNamePair(a, b) {
  if (!a || !b) return false;
  return a.last === b.first && a.first === b.last;
}

const APPROVED_AGENT_CODES = new Set([
  '21472', '21470', '21466', '23239', '24110', '24113', '23242', '21440',
  '23241', '21461', '23299', '21463', '23302', '24103', '21451', '21447',
  '24102', '23240', '23307', '21450', '24108', '21455', '24109', '23243',
  '23305', '23244', '27199', '24648', '28398', '63288'
]);

function extractLatestApiAgent(section) {
  const apiLines = [...String(section || '').matchAll(/^\s*API\s+[^\n\r]*?\bAGT(\d+)\//gim)];
  if (!apiLines.length) return null;
  return apiLines[apiLines.length - 1][1];
}

function enrichCheckinAgentStatsFromLog(log, syInfo, targetYmd = null) {
  if (!log || !syInfo?.flightNo || !syInfo?.flightDate) return { agents: [], total: 0, expectedTotal: 0, matchesCheckin: false };
  const latestByBn = new Map();

  for (const sectionObj of splitLogicalSections(log)) {
    const section = sectionObj.content || '';
    if (!section.includes('PR:') || !sectionMatchesFlightOperationDate(sectionObj, targetYmd, syInfo.flightNo)) continue;
    const prMatch = section.match(/PR:\s*([A-Z0-9]+)\/(\d{2}[A-Z]{3}\d{2})/i);
    const bn = passengerBn(section);
    if (!prMatch || !bn || !matchesSyFlightRecord(prMatch[1], prMatch[2], syInfo)) continue;
    const ts = parseSectionTimestamp(sectionObj.timestamp);
    const previous = latestByBn.get(bn);
    if (!previous || ts >= previous.ts) {
      latestByBn.set(bn, {
        ts,
        deleted: isDeletedPassengerSection(section),
        agent: extractLatestApiAgent(section)
      });
    }
  }

  const bnsByAgent = new Map();
  for (const [bn, record] of latestByBn) {
    if (record.deleted || !record.agent || record.agent.startsWith('9')) continue;
    if (!bnsByAgent.has(record.agent)) bnsByAgent.set(record.agent, []);
    bnsByAgent.get(record.agent).push(bn);
  }
  const agents = [...bnsByAgent.entries()]
    .map(([agent, bns]) => ({ agent, count: bns.length, bns: bns.sort((a, b) => Number(a) - Number(b)) }))
    .sort((a, b) => b.count - a.count || a.agent.localeCompare(b.agent));
  const total = agents.reduce((sum, row) => sum + row.count, 0);
  const expectedTotal = Array.isArray(syInfo.checkedInTicketed)
    ? syInfo.checkedInTicketed.slice(1, 4).reduce((sum, value) => sum + (Number(value) || 0), 0)
    : 0;
  return { agents, total, expectedTotal, matchesCheckin: total === expectedTotal };
}

function hasUnclearedApiSourceRisk(section) {
  const latestApiAgent = extractLatestApiAgent(section);
  return Boolean(latestApiAgent) && !APPROVED_AGENT_CODES.has(latestApiAgent);
}

function infantApiIssueFromSection(section) {
  const lines = String(section || '').split(/\r?\n/);
  const infantLineIndex = lines.findIndex((line) => /^\s*INF-/i.test(line));
  if (infantLineIndex < 0) return null;
  const infantLine = lines[infantLineIndex].trim();
  const secOkRegex = /^\s*SEC\s+TXT-CHN\s+OK\s+TO\s+BOARD\b/i;
  const nextMeaningfulLine = lines.slice(infantLineIndex + 1).find((line) => line.trim());
  const hasDirectInfantApi = secOkRegex.test(nextMeaningfulLine || '');
  const secOkCount = lines.filter((line) => secOkRegex.test(line)).length;
  if (hasDirectInfantApi || secOkCount >= 2) return null;
  const infantName = infantLine
    .replace(/^INF-\s*/i, '')
    .replace(/^T\s+HK\d+\s+/i, '')
    .replace(/^HK\d+\s+/i, '')
    .replace(/\s+\d{1,2}[A-Z]{3}\d{2,4}.*$/i, '')
    .trim();
  return {
    infantName,
    reason: infantName
      ? `INF API not passed for ${infantName}: missing infant SEC TXT-CHN OK TO BOARD`
      : 'INF API not passed: missing infant SEC TXT-CHN OK TO BOARD'
  };
}

function enrichInfantTicketAuditFromLog(log, syInfo, targetYmd = null) {
  if (!log || !syInfo?.flightNo || !syInfo?.flightDate) return [];
  const rows = new Map();
  const put = (row) => {
    const adultName = String(row.adultName || '').replace(/\+$/, '').trim().toUpperCase();
    const infantName = String(row.infantName || '').trim().toUpperCase();
    const adultTicketNo = String(row.adultTicketNo || '').trim();
    const infantTicketNo = String(row.infantTicketNo || '').trim();
    if (!adultName && !adultTicketNo) return;
    // PD truncates names (often with '+'); FB/PR shows the full name.
    // The adult ticket identifies the same passenger across both displays.
    const key = adultTicketNo ? `TKT:${adultTicketNo}` : `NAME:${adultName}`;
    const previous = rows.get(key) || {};
    const hasInfant = row.hasInfant !== false;
    rows.set(key, {
      adultName: previous.adultName?.length > adultName.length ? previous.adultName : adultName || 'UNKNOWN',
      adultTicketNo: adultTicketNo || previous.adultTicketNo || '',
      infantName: hasInfant ? infantName || previous.infantName || '' : '',
      infantTicketNo: hasInfant ? infantTicketNo || previous.infantTicketNo || '' : '',
      hasInfant
    });
  };

  const sections = splitLogicalSections(log).sort((a, b) =>
    parseSectionTimestamp(a.timestamp) - parseSectionTimestamp(b.timestamp));
  for (const sectionObj of sections) {
    const section = sectionObj.content || '';
    if (!sectionMatchesFlightOperationDate(sectionObj, targetYmd, syInfo.flightNo)) continue;
    const flight = section.match(/\bP[DR]:\s*([A-Z0-9]+)\/(\d{2}[A-Z]{3}\d{2})/i);
    if (!flight || !matchesSyFlightRecord(flight[1], flight[2], syInfo)) continue;

    if (/\bPD:/i.test(section) && /(?:^|[\s,])INF(?:[\s,]|$)/i.test(section)) {
      const lines = section.split(/\r?\n/);
      let adultName = '';
      for (const line of lines) {
        const passenger = line.match(/^\s*\d+\.\s*\d?([A-Z][A-Z/]+\+?)/i);
        if (passenger) adultName = passenger[1];
        const tickets = line.match(/ET\s+NUMBER:\s*(\d{10,})\/\d+(?:\s+ET\s+NUMBER:\s*INF(\d{10,})\/\d+)?/i);
        if (tickets && adultName) put({ adultName, adultTicketNo: tickets[1], infantTicketNo: tickets[2] || '' });
      }
      continue;
    }

    if (/\bPR:/i.test(section)) {
      const activePayload = withoutContactDetails(section).split(/\r?\n/).filter(isServiceExtractionLine).join('\n');
      const infantName = activePayload.match(/^\s*INF-\s*([^\s]+(?:\s+[^\s]+)?)/im)?.[1]?.replace(/\s+\d{1,2}[A-Z]{3}\d{2,4}.*$/i, '') || '';
      const passengerLine = getPassengerRecordLine(section);
      const adultName = getPassengerNameFromSection(section);
      const adultTicketNo = activePayload.match(/(?<![A-Z0-9/])TKNE\/(?!INF)(\d{10,})(?:\/\d+)?\b/i)?.[1] || '';
      const infantTicketNo = activePayload.match(/\bET\s+TKNE\/INF(\d{10,})\/\d+\b/i)?.[1] || '';
      const hasInfant = Boolean(infantName || /\bINF1\/\d+\b/i.test(activePayload) || infantTicketNo);
      // A ticketed passenger display can clear an old infant association.
      // History-only pages cannot establish that the infant was removed.
      if (hasInfant || (passengerLine && adultTicketNo)) {
        put({ adultName, adultTicketNo, infantName, infantTicketNo, hasInfant });
      }
    }
  }
  return [...rows.values()].filter((row) => row.hasInfant).sort((a, b) => a.adultName.localeCompare(b.adultName));
}

function passportDobKey(value) {
  const raw = String(value || '').toUpperCase();
  const date = raw.match(/^(\d{2})([A-Z]{3})(\d{2}|\d{4})$/);
  if (!date) return raw;
  const month = ['JAN','FEB','MAR','APR','MAY','JUN','JUL','AUG','SEP','OCT','NOV','DEC'].indexOf(date[2]) + 1;
  return month ? `${date[3].slice(-2)}${String(month).padStart(2, '0')}${date[1]}` : raw;
}

function enrichGovAqqFromLog(log, syInfo, targetYmd = null) {
  if (!log || !syInfo?.flightNo || !syInfo?.flightDate) {
    return { duplicatePassports: [], aqqTclBnList: [], govDtaBnList: [], passportExpBnList: [], passportExpiringSoonBnList: [], wrongPassportBnList: [], missingApiBnList: [], infApiBnList: [], passportCodeIssues: [] };
  }
  const sections = splitLogicalSections(log);
  const paxRecords = [];
  const infantPassports = [];
  const issueByBn = new Map();
  const latestSectionByBn = new Map();
  const passportExpBnList = [];
  const passportExpiringSoonBnList = [];
  const infApiIssues = [];
  const sectionRichnessScore = (text) => {
    const raw = String(text || '');
    let score = 0;
    if (/PAX INFO\s*:/i.test(raw)) score += 3;
    if (/PASSPORT\s*:/i.test(raw)) score += 3;
    if (/\bAPI\s+/i.test(raw)) score += 1;
    if (/\bGOV\s+/i.test(raw)) score += 1;
    if (/\bET\s+TKNE\//i.test(raw)) score += 1;
    return score;
  };
  const now = new Date();
  const todayUtc = flightDateToUtc(syInfo.flightDate) || Date.UTC(now.getUTCFullYear(), now.getUTCMonth(), now.getUTCDate());

  for (const sectionObj of sections) {
    const section = sectionObj.content || '';
    if (!section.includes('PR:')) continue;
    if (!sectionMatchesFlightOperationDate(sectionObj, targetYmd, syInfo.flightNo)) continue;
    const prMatch = section.match(/PR:\s*([A-Z0-9]+)\/(\d{2}[A-Z]{3}\d{2})/i);
    if (!prMatch) continue;
    if (!matchesSyFlightRecord(prMatch[1], prMatch[2], syInfo)) continue;

    const bnMatch = section.match(/PR:\s*[A-Z0-9]+\/\d{2}[A-Z]{3}\d{2}\*[A-Z]{3},BN(\d{1,3})/i);
    if (!bnMatch) continue;
    const bn = bnMatch[1].padStart(3, '0');
    const ts = parseSectionTimestamp(sectionObj.timestamp);
    const score = sectionRichnessScore(section);
    const prev = latestSectionByBn.get(bn);
    if (!prev) {
      latestSectionByBn.set(bn, { ts, section, score });
      continue;
    }
    const hasPassengerLine = Boolean(getPassengerRecordLine(section));
    if (ts > prev.ts) {
      latestSectionByBn.set(bn, {
        ts,
        section: hasPassengerLine ? section : `${prev.section || ''}
${section}`,
        score
      });
    } else if (ts === prev.ts && score >= prev.score) {
      latestSectionByBn.set(bn, { ts, section, score });
    }
  }

  for (const [bn, latest] of latestSectionByBn.entries()) {
    const section = latest.section || '';
    if (isDeletedPassengerSection(section)) continue;
    const passportNo = section.match(/PASSPORT\s*:\s*([A-Z0-9]+)/i)?.[1]?.toUpperCase() || '';
    const paxInfoRawLine = (section.match(/PAX INFO\s*:\s*([^\n\r]+)/i)?.[1] || '').trim().toUpperCase();
    const dobKey = paxInfoRawLine.match(/DOB\/?\s*[:\/-]?\s*(\d{6,8}|\d{2}[A-Z]{3}\d{2,4}|\d{4}-\d{2}-\d{2})/i)?.[1]?.toUpperCase() || '';
    const bookingName = extractBookingName(section);
    const latestApiAgent = extractLatestApiAgent(section);
    const hasApiOperation = /^\s*API\s+/im.test(section);
    const needsReswipeByAgent = hasUnclearedApiSourceRisk(section);
    const hasPassportLine = /PASSPORT\s*:/i.test(section);
    const countryFields = extractPassportCountryFields(section);
    const passportLineCountryCodes = [countryFields.passportNatCode, countryFields.passportIssueCode].filter(Boolean);
    const issueReasons = [];
    if (!hasPassportLine) {
      issueReasons.push('missing PASSPORT line');
    }
    if (passportLineCountryCodes.length !== 2) {
      issueReasons.push(`PASSPORT country code count is ${passportLineCountryCodes.length}, expected 2`);
    }
    const hasCountryCodeRisk =
      issueReasons.includes('missing PASSPORT line') ||
      issueReasons.some((x) => x.startsWith('PASSPORT country code count is'));

    const hasApiSourceRisk = needsReswipeByAgent;
    if (!hasApiOperation) {
      issueReasons.push('missing API item');
    }
    if (hasApiSourceRisk) {
      issueReasons.push(`latest API by AGT${latestApiAgent}`);
    }

    const hasCodeIssue = hasCountryCodeRisk || hasApiSourceRisk || !hasApiOperation;
    const passportRawLine = (section.match(/PASSPORT\s*:\s*([^\n\r]+)/i)?.[1] || '').trim().toUpperCase();
    const expField = extractPassportExpiryKeyFromRawLine(passportRawLine);
    const passportNat = passportNationalityFromRawLine(passportRawLine);
    const expDate = parsePassportExpiryKey(expField);
    const expDateUtc = expDate ? Date.UTC(expDate.getUTCFullYear(), expDate.getUTCMonth(), expDate.getUTCDate()) : 0;
    const hasPassportExpired = Boolean(expDateUtc && expDateUtc < todayUtc);
    const hasPassportExpiringSoon = passportNat !== 'CHN' && isPassportExpiringWithinMonths(expField, todayUtc, 3);
    if (hasPassportExpired) {
      issueReasons.push(`passport expired: ${expField}`);
      passportExpBnList.push(bn);
    } else if (hasPassportExpiringSoon) {
      issueReasons.push(`passport expires within 3 months: ${expField}`);
      passportExpiringSoonBnList.push(bn);
    }
    const hasWrongPassport = Boolean(passportNo) && passportNo.length < 6;
    if (hasWrongPassport) {
      issueReasons.push(`wrong passport: ${passportNo} has fewer than 6 characters`);
    }
    const infApiIssue = infantApiIssueFromSection(section);
    if (infApiIssue) {
      issueReasons.push(infApiIssue.reason);
      infApiIssues.push({ bn, ...infApiIssue });
    }

    // Infant PSPT documents belong to the accompanying adult's BN, but use
    // the infant's identity and ticket rather than the adult's PAX INFO.
    for (const match of section.matchAll(/^\s*PSPT-([A-Z0-9]+)\/([^/\r\n]*)\/([^/\r\n]*)\/[^/\r\n]*\/\/INF\b/gim)) {
      infantPassports.push({
        bn, passportNo: match[1].toUpperCase(), dobKey: passportDobKey(match[3]),
        passportExpiryKey: '', isInfant: true,
        bookingName: section.match(/^\s*INF-\s*([^\r\n]+)/im)?.[1]?.trim() || '',
        ticketNo: section.match(/\bTKNE\/INF(\d{10,})/i)?.[1] || ''
      });
    }

    paxRecords.push({
      bn,
      bookingName,
      passportNo,
      latestApiAgent,
      hasApiOperation,
      needsReswipeByAgent,
      hasAqqTcl: /\bAQQ\/TCL\/USA\b/i.test(section),
      dobKey,
      passportExpiryKey: expField,
      ticketNo: extractTicketNoFromSection(section),
      hasGovDta: /\bGOV\/DTA\/CHN\b/i.test(section),
      hasWrongPassport,
      hasPassportExpiringSoon,
      hasInfApiIssue: Boolean(infApiIssue),
      hasPassportCodeIssue: hasCodeIssue
    });
    if (hasCodeIssue || hasPassportExpired || hasPassportExpiringSoon || hasWrongPassport || infApiIssue) {
      issueByBn.set(bn, issueReasons.join('; '));
    }
  }

  const byPassportIdentity = new Map();
  for (const p of [...paxRecords, ...infantPassports]) {
    if (!p.passportNo) continue;
    const key = p.passportNo;
    const arr = byPassportIdentity.get(key) || [];
    arr.push(p);
    byPassportIdentity.set(key, arr);
  }
  const duplicatePassports = [];
  const duplicateReviewPairs = [];
  for (const [passportNo, records] of byPassportIdentity.entries()) {
    const matches = new Map();
    if (records.length > 1) {
      for (let i = 0; i < records.length; i += 1) {
        for (let j = i + 1; j < records.length; j += 1) {
          const p1 = records[i];
          const p2 = records[j];
          if (p1.bn === p2.bn) continue;
          const infantPair = p1.isInfant || p2.isInfant;
          const dobKey = infantPair ? passportDobKey(p1.dobKey || p2.dobKey) : p1.dobKey || '';
          const passportExpiryKey = p1.passportExpiryKey || p2.passportExpiryKey || '';
          if (infantPair) {
            if (p1.dobKey && p2.dobKey && passportDobKey(p1.dobKey) !== passportDobKey(p2.dobKey)) continue;
          } else if ((p1.dobKey || '') !== (p2.dobKey || '') || (p1.passportExpiryKey || '') !== (p2.passportExpiryKey || '')) continue;
          if (isSameKnownTicket(p1?.ticketNo, p2?.ticketNo)) continue;
          const identityKey = `${dobKey}|${passportExpiryKey}`;
          const duplicateBns = matches.get(identityKey) || new Set();
          duplicateBns.add(p1.bn);
          duplicateBns.add(p2.bn);
          matches.set(identityKey, duplicateBns);
          if (isReversedNamePair(p1?.bookingName, p2?.bookingName)) {
            duplicateReviewPairs.push({
              passportNo,
              dob: dobKey,
              passportExpiry: passportExpiryKey,
              bnA: [p1.bn, p2.bn].sort()[0],
              bnB: [p1.bn, p2.bn].sort()[1],
              reason: 'name reversed / possible name correction'
            });
          }
        }
      }
    }
    for (const [identityKey, duplicateBns] of matches) {
      const [dob, passportExpiry] = identityKey.split('|');
      duplicatePassports.push({ passportNo, dob, passportExpiry, bns: [...duplicateBns].sort() });
    }
  }

  return {
    duplicatePassports: duplicatePassports.sort((a, b) => a.passportNo.localeCompare(b.passportNo)),
    aqqTclBnList: [...new Set(paxRecords.filter((p) => p.hasAqqTcl).map((p) => p.bn))].sort(),
    govDtaBnList: [...new Set(paxRecords.filter((p) => p.hasGovDta).map((p) => p.bn))].sort(),
    passportExpBnList: [...new Set(passportExpBnList)].sort(),
    passportExpiringSoonBnList: [...new Set(passportExpiringSoonBnList)].sort(),
    wrongPassportBnList: [...new Set(paxRecords.filter((p) => p.hasWrongPassport).map((p) => p.bn))].sort(),
    missingApiBnList: [...new Set(paxRecords.filter((p) => !p.hasApiOperation).map((p) => p.bn))].sort(),
    infApiBnList: [...new Set(paxRecords.filter((p) => p.hasInfApiIssue).map((p) => p.bn))].sort(),
    passportCodeIssues: [...new Set(paxRecords.filter((p) => p.hasPassportCodeIssue).map((p) => p.bn))].sort(),
    duplicateReviewPairs,
    infApiIssueDetails: infApiIssues.sort((a, b) => Number(a.bn) - Number(b.bn)),
    passportCodeIssueDetails: [...issueByBn.entries()]
      .sort((a, b) => Number(a[0]) - Number(b[0]))
      .map(([bn, reason]) => ({ bn, reason }))
  };
}

function enrichWchListFromLog(log, syInfo, targetYmd = null) {
  if (!log || !syInfo?.flightNo || !syInfo?.flightDate) return [];
  const sections = splitLogicalSections(log);
  const latestByBn = new Map();

  for (const sectionObj of sections) {
    const section = sectionObj.content || '';
    if (!section.includes('PR:')) continue;
    if (!sectionMatchesFlightOperationDate(sectionObj, targetYmd, syInfo.flightNo)) continue;
    const prMatch = section.match(/PR:\s*([A-Z0-9]+)\/(\d{2}[A-Z]{3}\d{2})/i);
    if (!prMatch) continue;
    if (!matchesSyFlightRecord(prMatch[1], prMatch[2], syInfo)) continue;

    const bn = passengerBn(section);
    if (!bn) continue;
    const nameMatch = section.match(/\n\s*\d+\.\s*([A-Z]+\/[A-Z]+)/i);
    const paxLineMatch = section.match(/\n\s*\d+\.\s*[^\n\r]*/i);
    const paxLine = paxLineMatch?.[0] || '';
    const seatFromPaxLine = extractSeatAfterBn(paxLine);
    const seatFromSection = extractSeatAfterBn(section);
    const seat = (seatFromPaxLine || seatFromSection || '').toUpperCase();
    const codes = extractWheelchairCodes(section);
    // PN/PF pages only continue the preceding FB record's history. An empty
    // continuation must not clear a genuine active wheelchair SSR.
    if (!codes.length && /^(?:PN\d*|PF\d*)$/i.test(sectionObj.command || '')) continue;
    const ts = parseSectionTimestamp(sectionObj.timestamp);
    const prev = latestByBn.get(bn);
    if (prev && prev.ts > ts) continue;
    latestByBn.set(bn, {
      bn,
      name: nameMatch?.[1] || '-',
      seat: seat || '-',
      codes,
      ts
    });
  }

  return [...latestByBn.values()]
    .filter(({ codes }) => codes.length)
    .sort((a, b) => Number(a.bn) - Number(b.bn))
    .map(({ bn, name, seat, codes }) => ({ bn, name, seat, codes }));
}

function enrichMembershipListFromLog(log, syInfo, targetYmd = null) {
  if (!log || !syInfo?.flightNo || !syInfo?.flightDate) return {};
  const sections = splitLogicalSections(log);
  const latestByBn = new Map();
  const cabinRank = 'FAJCDQIOYBMEHKLNRSVTGZX'.split('').reduce((acc, c, i) => {
    acc[c] = i + 1;
    return acc;
  }, {});
  const tierRank = { V: 1, G: 2, S: 3, E: 4, P: 5 };

  for (const sectionObj of sections) {
    const section = sectionObj.content || '';
    if (!section.includes('PR:')) continue;
    if (!sectionMatchesFlightOperationDate(sectionObj, targetYmd, syInfo.flightNo)) continue;
    const prMatch = section.match(/PR:\s*([A-Z0-9]+)\/(\d{2}[A-Z]{3}\d{2})/i);
    if (!prMatch) continue;
    if (!matchesSyFlightRecord(prMatch[1], prMatch[2], syInfo)) continue;

    const paxLine = section.match(/\n\s*\d+\.\s*[^\n\r]*/)?.[0] || '';
    const bn = (paxLine.match(/\bBN(\d{1,3})\b/i)?.[1] || '').padStart(3, '0');
    if (!bn) continue;
    const name = paxLine.match(/\n\s*\d+\.\s*([A-Z]+\/[A-Z]+)/i)?.[1] || '-';
    const seat = extractSeatAfterBn(paxLine);
    const cabin = (paxLine.match(/\b([FAJCDQIOYBMEHKLNRSVTGZX])\s+PVG\b/i)?.[1] || '').toUpperCase();
    const ffMatch = section.match(/\bFF\/([A-Z0-9]{2})\s+([A-Z0-9]+)\/([VGSPE])\b/i);
    if (!ffMatch) continue;
    const ffCarrier = (ffMatch[1] || '').toUpperCase();
    const ffNumber = ffMatch[2] || '';
    const tier = (ffMatch[3] || '').toUpperCase();
    const ts = parseSectionTimestamp(sectionObj.timestamp);
    const prev = latestByBn.get(bn);
    if (prev && prev.ts > ts) continue;
    latestByBn.set(bn, { bn, name, seat: seat || '-', cabin: cabin || '-', ffCarrier, ffNumber, tier, ts });
  }

  const groups = { platinum: [], gold: [], silver: [], skyElite: [], skyElitePlus: [] };
  for (const p of latestByBn.values()) {
    if (p.tier === 'V') groups.platinum.push(p);
    else if (p.tier === 'G') groups.gold.push(p);
    else if (p.tier === 'S') groups.silver.push(p);
    else if (p.tier === 'E') groups.skyElite.push(p);
    else if (p.tier === 'P') groups.skyElitePlus.push(p);
  }

  const sortRows = (arr) => arr.sort((a, b) =>
    (cabinRank[a.cabin] || 999) - (cabinRank[b.cabin] || 999) ||
    Number(a.bn) - Number(b.bn)
  ).map(({ bn, name, seat, cabin, ffCarrier, ffNumber, tier }) => ({ bn, name, seat, cabin, ffCarrier, ffNumber, tier }));

  return {
    platinum: sortRows(groups.platinum),
    gold: sortRows(groups.gold),
    silver: sortRows(groups.silver),
    skyElite: sortRows(groups.skyElite),
    skyElitePlus: sortRows(groups.skyElitePlus),
    counts: Object.fromEntries(Object.entries(groups).map(([k, v]) => [k, v.length]))
  };
}


function enrichSeatMapRecordsFromLog(log, syInfo, targetYmd = null) {
  if (!log || !syInfo?.flightNo || !syInfo?.flightDate) return [];
  const sections = splitLogicalSections(log);
  const latestByKey = new Map();
  let sectionSeq = 0;
  const flightDateMatch = syInfo.flightDate.match(/^(\d{2})([A-Z]{3})(\d{2})$/);
  const monthMap = { JAN: 0, FEB: 1, MAR: 2, APR: 3, MAY: 4, JUN: 5, JUL: 6, AUG: 7, SEP: 8, OCT: 9, NOV: 10, DEC: 11 };
  const atDateUtc = flightDateMatch
    ? new Date(Date.UTC(Number(`20${flightDateMatch[3]}`), monthMap[flightDateMatch[2]], Number(flightDateMatch[1])))
    : null;

  for (const sectionObj of sections) {
    const section = sectionObj.content || '';
    const seq = sectionSeq;
    sectionSeq += 1;
    if (!section.includes('PR:')) continue;
    if (!sectionMatchesFlightOperationDate(sectionObj, targetYmd, syInfo.flightNo)) continue;

    const prMatch = section.match(/PR:\s*([A-Z0-9]+)\/(\d{2}[A-Z]{3}\d{2})/i);
    if (!prMatch) continue;
    if (!matchesSyFlightRecord(prMatch[1], prMatch[2], syInfo)) continue;

    const passengerLine = getPassengerRecordLine(section);
    const passengerName = getPassengerNameFromSection(section);
    const paxListName = extractPaxListName(section);
    const bn = passengerBn(section);
    const seat = (
      extractSeatAfterBn(passengerLine) ||
      passengerLine.match(/\bSNR?\s*(\d{1,3}[A-Z])\b/i)?.[1] ||
      section.match(/^\s*O\/[^\n\r]*\bSNR?\s*(\d{1,3}[A-Z])\b/im)?.[1] ||
      section.match(/^\s*O\/[^\n\r]*\b(?:BN\s*\d{1,3}\s+)?\*?(\d{1,3}[A-Z])\b/im)?.[1] ||
      ''
    ).toUpperCase();
    if (!seat) continue;

    const serviceCodes = ['VIP', 'AVIH', 'BLND', 'DEAF', 'INAD', 'INCP', 'PETC', 'PTEC', 'UM', 'STCR', 'MAAS', 'PPOC', 'WCHR', 'WCHS', 'WCHC'];
    const nonPsmSection = withoutContactDetails(section).split(/\r?\n/).filter(isServiceExtractionLine).join('\n');
    const specialServices = serviceCodes.filter((code) => new RegExp(`(?:\\s|\\/|^)${code}(?:\\s|\\/|$)`, 'i').test(nonPsmSection));
    const specialMeals = [...section.matchAll(/\bSPML-([A-Z]{4})\b/gi)].map((m) => m[1].toUpperCase());
    const ffMatch = section.match(/\bFF\/([A-Z0-9]{2})\s+([A-Z0-9]+)\/([VGSPE])\b/i);
    const adultTicketNo = section.match(/(?<![A-Z0-9/])TKNE\/(?!INF)(\d{10,})(?:\/\d+)?\b/i)?.[1] || '';
    const infantTicketNo = section.match(/\bET\s+TKNE\/INF(\d{10,})\/\d+\b/i)?.[1] || '';
    const hasInfant = /\bINF1\/0\b/i.test(section) || Boolean(infantTicketNo);
    const hasBadSeat = /^\s*CKIN\s+BAD\s+SEAT\s+\d{1,3}[A-Z]\b/im.test(section);
    const paxInfo = section.match(/PAX INFO\s*:\s*([^\n\r]+)/i)?.[1] || '';
    const dobRaw = paxInfo.match(/DOB\/?\s*[:\/-]?\s*(\d{6,8}|\d{2}[A-Z]{3}\d{2,4}|\d{4}-\d{2}-\d{2})/i)?.[1] || null;
    const dobKey = String(dobRaw || '').toUpperCase();
    const dobDate = parseDobRaw(dobRaw, atDateUtc);
    const ageYears = getAgeYearsAtDate(dobDate, atDateUtc);
    const hasChdCode = hasChdServiceCode(section);
    const isChild = (Number.isInteger(ageYears) && ageYears >= 2 && ageYears < 12) || hasChdCode;
    const passportNo = section.match(/PASSPORT\s*:\s*([A-Z0-9]+)/i)?.[1]?.toUpperCase() || '';
    const passportRawLine = (section.match(/PASSPORT\s*:\s*([^\n\r]+)/i)?.[1] || '').trim().toUpperCase();
    const expField = extractPassportExpiryKeyFromRawLine(passportRawLine);
    const isOffloaded = isDeletedPassengerLine(passengerLine);
    const ts = parseSectionTimestamp(sectionObj.timestamp);
    const identity = passportNo || passengerName || `${seat}:UNKNOWN`;
    const key = `PAX:${identity}`;
    const prev = latestByKey.get(key);
    if (prev && prev.ts > ts) continue;
    latestByKey.set(key, {
      bn,
      name: passengerName || 'UNKNOWN',
      paxListName,
      seat,
      passportNo,
      passportExpiry: formatPassportExpiryFromSection(section),
      passportExpiryKey: expField,
      dobKey,
      ffCarrier: ffMatch?.[1]?.toUpperCase() || '',
      ffNumber: ffMatch?.[2] || '',
      ffTier: ffMatch?.[3]?.toUpperCase() || '',
      ticketNo: adultTicketNo || infantTicketNo,
      infantTicketNo,
      hasInfant,
      hasBadSeat,
      dob: formatDobDate(dobDate),
      ageYears: Number.isInteger(ageYears) ? ageYears : null,
      hasChdCode,
      isChild,
      specialServices: [...new Set(specialServices)],
      specialMeals: [...new Set(specialMeals)],
      status: isOffloaded ? 'DELETED' : '',
      offloaded: isOffloaded,
      recordTimestamp: ts,
      seq,
      ts
    });
  }

  const latestBySeat = new Map();
  for (const record of latestByKey.values()) {
    const prev = latestBySeat.get(record.seat);
    if (!prev || record.ts > prev.ts || (record.ts === prev.ts && record.seq >= prev.seq)) latestBySeat.set(record.seat, record);
  }

  return [...latestBySeat.values()]
    .sort((a, b) => Number(a.bn || 9999) - Number(b.bn || 9999) || a.seat.localeCompare(b.seat))
    .map(({ ts, seq, ...record }) => record);
}


function extractAsvcSeatPdugDetail(section) {
  if (!/^>[ \t]*FB[ \t]*\d+\b/i.test(section)) return '';

  // PN/PF output can repeat the FB services. Read the FB response only.
  const fb = section.split(/^>[ \t]*(?:PN|PF)\d*\b/im, 1)[0];
  const seatEmd = fb.match(/^[ \t]*ASVC-[ \t]*A\/0B5\/SEAT\/[^\r\n]*?\/EMDA-(\d{13})(?=\/|\s|$)/im)?.[1];
  const pdugEmd = fb.match(/^[ \t]*ASVC-[ \t]*A\/0BJ\/PDUG\/[^\r\n]*?\/EMDA-(\d{13})(?=\/|\s|$)/im)?.[1];
  if (!seatEmd || !pdugEmd) return '';

  return `SEAT EMD ${seatEmd}\nPDUG EMD ${pdugEmd}`;
}


function enrichPsmListFromLog(log, syInfo, targetYmd = null) {
  if (!log || !syInfo?.flightNo || !syInfo?.flightDate) return [];
  const sections = splitLogicalSections(log);
  const latestByBn = new Map();

  for (const sectionObj of sections) {
    const section = sectionObj.content || '';
    if (!section.includes('PR:')) continue;
    if (!sectionMatchesFlightOperationDate(sectionObj, targetYmd, syInfo.flightNo)) continue;

    const prMatch = section.match(/PR:\s*([A-Z0-9]+)\/(\d{2}[A-Z]{3}\d{2})/i);
    if (!prMatch) continue;
    if (!matchesSyFlightRecord(prMatch[1], prMatch[2], syInfo)) continue;

    const psmLines = extractPsmLines(section).filter(hasTargetPsm);
    const involuntaryUpgrade = extractInvoluntaryUpgrade(section);
    const asvcDetail = extractAsvcSeatPdugDetail(section);
    if (!psmLines.length && !involuntaryUpgrade && !asvcDetail) continue;

    const bn = passengerBn(section);
    if (!bn) continue;

    const passengerLine = getPassengerRecordLine(section);
    if (isDeletedPassengerLine(passengerLine)) continue;

    const seat = (
      extractSeatAfterBn(passengerLine) ||
      section.match(/\bSN\s*(\d{1,3}[A-Z])\b/i)?.[1] ||
      ''
    ).toUpperCase();
    const bagLine = section.match(/BAGTAG\s*\/([^\n\r]+)/i)?.[1] || '';
    const bagtags = [...bagLine.matchAll(/(?:^|\s)\/?\s*((?:[A-Z]{1,3}\s*)?\d{5,12})\s*\/\s*([A-Z]{3})\b/gi)]
      .map((m) => `${String(m[1] || '').replace(/\s+/g, ' ').trim()}/${String(m[2] || '').toUpperCase()}`);
    const ts = parseSectionTimestamp(sectionObj.timestamp);
    const baseRow = { bn, name: getPassengerNameFromSection(section), seat: seat || '---', bagtags, ts };
    const candidates = [];
    if (psmLines.length) candidates.push({ ...baseRow, psmLines });
    if (involuntaryUpgrade) candidates.push({
      ...baseRow,
      type: 'Involuntary upgrade',
      detail: involuntaryUpgrade.detail,
      psmLines: []
    });
    if (asvcDetail) candidates.push({
      ...baseRow,
      type: 'ASVC SEAT/PDUG',
      detail: asvcDetail,
      psmLines: []
    });
    for (const candidate of candidates) {
      const key = `${bn}|${candidate.type || 'PSM/MSG'}`;
      const prev = latestByBn.get(key);
      if (!prev || prev.ts <= ts) latestByBn.set(key, candidate);
    }
  }

  return [...latestByBn.values()]
    .sort((a, b) => Number(a.bn) - Number(b.bn))
    .map(({ ts, ...row }) => row);
}


function govAqqIssueBnSet(govAqq) {
  const issueBns = new Set();
  const addBn = (value) => {
    const digits = String(value || '').replace(/\D/g, '');
    if (digits) issueBns.add(digits.padStart(3, '0'));
  };
  (govAqq?.duplicatePassports || []).forEach((item) => (item?.bns || []).forEach(addBn));
  ['aqqTclBnList', 'govDtaBnList', 'passportExpBnList', 'wrongPassportBnList', 'missingApiBnList', 'infApiBnList', 'passportCodeIssues'].forEach((key) => {
    (govAqq?.[key] || []).forEach(addBn);
  });
  return issueBns;
}

function enrichBnAuditFromLog(log, syInfo, targetYmd = null) {
  if (!log || !syInfo?.flightNo || !syInfo?.flightDate) return [];
  const sections = splitLogicalSections(log);
  const latestByBn = new Map();
  const flightDateMatch = syInfo.flightDate.match(/^(\d{2})([A-Z]{3})(\d{2})$/);
  const monthMap = { JAN: 0, FEB: 1, MAR: 2, APR: 3, MAY: 4, JUN: 5, JUL: 6, AUG: 7, SEP: 8, OCT: 9, NOV: 10, DEC: 11 };
  const atDateUtc = flightDateMatch
    ? new Date(Date.UTC(Number(`20${flightDateMatch[3]}`), monthMap[flightDateMatch[2]], Number(flightDateMatch[1])))
    : null;
  const sectionRichnessScore = (text) => {
    const s = String(text || '');
    let score = 0;
    if (/\bET\s+TKNE\//i.test(s)) score += 2;
    if (/\bFBA\/\d+PC\b/i.test(s)) score += 2;
    if (/\bBAGTAG\//i.test(s)) score += 3;
    if (/\bASVC-[^\n\r]*\bXBAG\/\d+PC\b/i.test(s)) score += 2;
    if (/\bASVC-[^\n\r]*\bPDBG\b/i.test(s)) score += 2;
    if (/^\s*CKIN\b/im.test(s)) score += 1;
    if (/^\s*O\/[^\n\r]*/im.test(s)) score += 1;
    return score;
  };

  for (const sectionObj of sections) {
    const section = sectionObj.content || '';
    if (!section.includes('PR:')) continue;
    if (!sectionMatchesFlightOperationDate(sectionObj, targetYmd, syInfo.flightNo)) continue;
    const prMatch = section.match(/PR:\s*([A-Z0-9]+)\/(\d{2}[A-Z]{3}\d{2})/i);
    if (!prMatch) continue;
    if (!matchesSyFlightRecord(prMatch[1], prMatch[2], syInfo)) continue;
    const bn = passengerBn(section);
    if (!bn) continue;
    const ts = parseSectionTimestamp(sectionObj.timestamp);
    const score = sectionRichnessScore(section);
    const isDeletedSection = isDeletedPassengerSection(section);
    const prev = latestByBn.get(bn);
    if (!prev) {
      latestByBn.set(bn, { ts, section, score });
      continue;
    }

    const hasPassengerLine = Boolean(getPassengerRecordLine(section));
    if (ts > prev.ts) {
      latestByBn.set(bn, {
        ts,
        section: isDeletedSection || hasPassengerLine ? section : `${prev.section || ''}
${section}`,
        score
      });
    } else if (ts === prev.ts && score >= prev.score) {
      latestByBn.set(bn, { ts, section, score });
    }
  }

  const chinaDomesticAirports = new Set([
    ...MAINLAND_CHINA_DESTINATIONS,
    'PVG', 'PEK', 'PKX', 'TSN', 'SJW', 'TYN', 'HET', 'SHE', 'DLC', 'HRB', 'CGQ', 'JMU', 'DQA', 'YNZ', 'NKG',
    'HGH', 'NGB', 'WNZ', 'TAO', 'JJN', 'XMN', 'FOC', 'YTY', 'CZX', 'WUX', 'HFE', 'TNA', 'WEH', 'YNT',
    'KHN', 'HUZ', 'JDZ', 'SYX', 'WUH', 'CSX', 'CGD', 'ENH', 'ZHA', 'YIH', 'LYG', 'CGO', 'CAN', 'SZX', 'ZUH', 'HAK',
    'KWL', 'NNG', 'BHY', 'CTU', 'CKG', 'KMG', 'LJG', 'DLU', 'LYI', 'XIY', 'TFU', 'GYS', 'XIC', 'KWE', 'ZAT',
    'JHG', 'LHW', 'XNN', 'INC', 'URC', 'KRL', 'AAT', 'KHG', 'HTN', 'TCG'
  ]);

  const auditRows = [...latestByBn.entries()].sort((a, b) => Number(a[0]) - Number(b[0])).map(([bn, payload]) => {
    const section = payload.section || '';
    const hasCkinOkOverride = /^\s*CKIN\s+OK\s*$/im.test(section);
    const outboundLine = getActiveOutboundLine(section);
    const outboundDest = outboundLine.match(/\b([A-Z]{3})\b(?:\s*\+)?\s*$/i)?.[1]?.toUpperCase() || '';
    const hasOutbound = Boolean(outboundDest);
    const hasCheckedOutbound = hasOutbound && (
      /\bBN\s*\d{1,3}\b/i.test(outboundLine)
      || /\b(?:SN|SNR)\s*\d{1,3}[A-Z]\b/i.test(outboundLine)
      || /\b\*?\d{1,3}[A-Z]\b/i.test(outboundLine)
    );
    const hasTimeOut = /\bAQQ\/TCL\/USA\b/i.test(section);
    const hasGovFail = /\bGOV\/DTA\/CHN\b/i.test(section);
    const hasReview = /\bWEB\/EDI\/RESWIPE\b/i.test(section);
    const latestApiAgent = extractLatestApiAgent(section);
    const hasApiOperation = /^\s*API\s+/im.test(section);
    const apiNotWhitelisted = hasUnclearedApiSourceRisk(section);
    const passportCountryCodes = extractPassportCountryCodes(section);
    const hasTwoPassportCountryCodes = passportCountryCodes.length === 2;
    const passportRawLine = (section.match(/PASSPORT\s*:\s*([^\n\r]+)/i)?.[1] || '').trim().toUpperCase();
    const passportNo = section.match(/PASSPORT\s*:\s*([A-Z0-9]+)/i)?.[1]?.toUpperCase() || '';
    const expField = extractPassportExpiryKeyFromRawLine(passportRawLine);
    const now = new Date();
    const todayUtc = flightDateToUtc(syInfo.flightDate) || Date.UTC(now.getUTCFullYear(), now.getUTCMonth(), now.getUTCDate());
    const expDate = parsePassportExpiryKey(expField);
    const expDateUtc = expDate ? Date.UTC(expDate.getUTCFullYear(), expDate.getUTCMonth(), expDate.getUTCDate()) : 0;
    const isPassportExpired = Boolean(expDateUtc && expDateUtc < todayUtc);
    const passportNat = passportNationalityFromRawLine(passportRawLine);
    const isPassportExpiringSoon = passportNat !== 'CHN' && isPassportExpiringWithinMonths(expField, todayUtc, 3);
    const passengerLine = getPassengerRecordLine(section);
    const passengerName = getPassengerNameFromSection(section);
    const paxListName = extractPaxListName(section);
    const passengerSeat = (
      extractSeatAfterBn(passengerLine) ||
      section.match(/\bSN\s*(\d{1,3}[A-Z])\b/i)?.[1] ||
      ''
    ).toUpperCase();
    const ffMatch = section.match(/\bFF\/([A-Z0-9]+)\s+(\d+)\/([A-Z])\b/i);
    const adultTicketNo = section.match(/(?<![A-Z0-9/])TKNE\/(?!INF)(\d{10,})(?:\/\d+)?\b/i)?.[1] || '';
    const infantTicketNo = section.match(/\bET\s+TKNE\/INF(\d{10,})\/\d+\b/i)?.[1] || '';
    const ticketNo = adultTicketNo || infantTicketNo || '';
    const bagLine = section.match(/BAGTAG\s*\/([^\n\r]+)/i)?.[1] || '';
    const bagtags = [...bagLine.matchAll(/(?:^|\s)\/?\s*((?:[A-Z]{1,3}\s*)?\d{5,12})\s*\/\s*([A-Z]{3})\b/gi)]
      .map((m) => `${String(m[1] || '').replace(/\s+/g, ' ').trim()}/${String(m[2] || '').toUpperCase()}`);
    const inboundMatch = section.match(/^\s*I\/\s*([A-Z0-9]+)\s*\/\s*(\d{2}[A-Z]{3}(?:\d{2})?).*?\b([A-Z]{3})\s*$/im);
    const inbound = inboundMatch ? { flight: inboundMatch[1], date: inboundMatch[2], origin: inboundMatch[3] } : null;
    const outboundLineForRecord = getPassengerRecordOutboundLine(section);
    const outboundMatch = outboundLineForRecord.match(/X?O\/\s*([A-Z0-9]+)\s*\/\s*(\d{2}[A-Z]{3}(?:\d{2})?)(?:.*?\bBN\s*(\d+))?(?:.*?\b(\d+[A-Z]))?.*?\b([A-Z]{3})\s*$/i);
    const isOffloaded = isDeletedPassengerLine(passengerLine);
    const outbound = outboundMatch ? {
      flight: outboundMatch[1],
      date: outboundMatch[2],
      bn: outboundMatch[3] || null,
      seat: outboundMatch[4] || null,
      destination: outboundMatch[5],
      status: /\bDELETED\b/i.test(outboundLineForRecord) ? 'DELETED' : ''
    } : null;
    const ssrCodes = ['VIP', 'AVIH', 'BLND', 'DEAF', 'INAD', 'INCP', 'PETC', 'PTEC', 'UM', 'STCR', 'MAAS', 'PPOC', 'WCHR', 'WCHS', 'WCHC'];
    const nonPsmSection = withoutContactDetails(section).split(/\r?\n/).filter(isServiceExtractionLine).join('\n');
    const specialServices = ssrCodes.filter((code) => new RegExp(`(?:\\s|\\/|^)${code}(?:\\s|\\/|$)`, 'i').test(nonPsmSection));
    const umNumber = section.match(/\bUM(\d{1,2})\b/i)?.[1];
    if (umNumber && !specialServices.includes('UM')) specialServices.push('UM');
    const wheelchair = ['WCHR', 'WCHS', 'WCHC'].find((code) => specialServices.includes(code));
    const filteredSpecialServices = specialServices.filter((code) => !['WCHR', 'WCHS', 'WCHC'].includes(code));
    if (wheelchair) filteredSpecialServices.push(wheelchair);
    const specialMeals = [...section.matchAll(/\bSPML-([A-Z]{4})\b/gi)].map((m) => m[1].toUpperCase());
    const paxInfo = section.match(/PAX INFO\s*:\s*([^\n\r]+)/i)?.[1] || '';
    const dobRaw = paxInfo.match(/DOB\/?\s*[:\/-]?\s*(\d{6,8}|\d{2}[A-Z]{3}\d{2,4}|\d{4}-\d{2}-\d{2})/i)?.[1] || null;
    const dobKey = String(dobRaw || '').toUpperCase();
    const dobDate = parseDobRaw(dobRaw, atDateUtc);
    const ageYears = getAgeYearsAtDate(dobDate, atDateUtc);
    const hasChdCode = hasChdServiceCode(section);
    const isChild = (Number.isInteger(ageYears) && ageYears >= 2 && ageYears < 12) || hasChdCode;
    const psmLines = extractPsmLines(section);
    const paidProductsShort = (section.match(/^\s*ASVC-[^\n\r]+/gim) || []).map((line) => {
      const fullLine = line.replace(/^ASVC-\s*/i, '').trim();
      const serviceCode = (fullLine.match(/(?:^|\/)\s*([A-Z]{4})\s*(?:\/|\s)/i)?.[1] || fullLine.match(/\b(\d+[A-Z]|[0-9]+PC)\b/i)?.[1] || '').toUpperCase();
      const emda = fullLine.match(/\bEMDA-\d{13}\b/i)?.[0]?.toUpperCase() || '';
      return serviceCode && emda ? `${serviceCode}/${emda}` : fullLine;
    }).filter(Boolean);
    const hasInfFlag = /\bINF1\/0\b/i.test(section);
    const hasBadSeat = /^\s*CKIN\s+BAD\s+SEAT\s+\d{1,3}[A-Z]\b/im.test(section);
    const hasAdultTk = Boolean(adultTicketNo);
    const hasInfTk = Boolean(infantTicketNo);
    const passengerRecord = {
      bn,
      name: passengerName || 'UNKNOWN',
      paxListName,
      seat: passengerSeat || '---',
      cabin: cabinFromSeat(passengerSeat),
      flight: syInfo.flightNo || '',
      flightDate: syInfo.flightDate || '',
      passportNo,
      passportExpiry: formatPassportExpiryFromSection(section),
      passportExpiryKey: expField,
      dobKey,
      ffCarrier: ffMatch?.[1]?.toUpperCase() || '',
      ffNumber: ffMatch?.[2] || '',
      ffTier: ffMatch?.[3]?.toUpperCase() || '',
      ticketNo,
      infantTicketNo,
      hasInfant: hasInfFlag || hasInfTk,
      hasBadSeat,
      dob: formatDobDate(dobDate),
      ageYears: Number.isInteger(ageYears) ? ageYears : null,
      hasChdCode,
      isChild,
      bagtags,
      inbound,
      outbound,
      specialServices: filteredSpecialServices,
      specialMeals: [...new Set(specialMeals)],
      paidProductsShort,
      psmLines,
      status: isOffloaded ? 'DELETED' : '',
      offloaded: isOffloaded,
      recordTimestamp: payload.ts || 0
    };
    const isVisaIrrelevantCkinLine = (line) => {
      const normalized = String(line || '').trim().toUpperCase().replace(/\s+/g, ' ');
      return /\/CHKLEG\b/.test(normalized)
        || /^CKIN\s+HK\d+\s+LKCK\/\d+\/[A-Z]$/.test(normalized)
        || /^CKIN\s+MTCK\/MAP\/MU\b/.test(normalized)
        || /^CKIN\s+(?:STSP|GE|KATE|YUIKA|BY\s+YUIKA|BY\s+NORMA|GLENN|NH|RP|TIAN|TAMSUN)\b/.test(normalized)
        || /^CKIN\s+HK\d+\s+VICO\d+\b/.test(normalized);
    };
    const ckinLineList = section.split(/\r?\n/).filter((line) => /^\s*CKIN\b/i.test(line)).map((line) => line.trim());
    const operationLineList = section.split(/\r?\n/)
      .map((line) => line.trim())
      .filter((line) => /^(?:API|GOV|ACC|MOD|BAG|BC|BAB|RES)\b/i.test(line));
    const gateComments = [...new Set(ckinLineList.filter((item) => /^CKIN\s+NBRD\b/i.test(item)))];
    passengerRecord.gateComments = gateComments;
    passengerRecord.checkinDetails = operationLineList;
    const visaRelevantCkinLineList = ckinLineList.filter((line) => !isVisaIrrelevantCkinLine(line));
    const visaDest = hasCheckedOutbound ? outboundDest : 'PVG';
    const toChinaDomestic = chinaDomesticAirports.has(visaDest);
    const destinationCountry = toChinaDomestic ? 'CHN' : countryForAirport(visaDest);
    const ckinText = visaRelevantCkinLineList.join(' ');
    const entryDates=[...new Set([...ckinText.matchAll(/\bENTRY(?:\s+DATE)?\s*[:=]?\s*(\d{4}-\d{2}-\d{2}|\d{1,2}\s*[A-Z]{3}\s*(?:\d{4}|\d{2}))\b/gi)].map(m=>visaDateFromToken(m[1])))];
    const entryDate=entryDates.length===1?entryDates[0]:undefined;
    const departureDateText=section.match(/PR:\s*[A-Z]{2}\d+\/(\d{2}[A-Z]{3}\d{2})/i)?.[1]||syInfo.flightDate;
    const departureDate=visaDateFromToken(departureDateText||'');
    const origin=section.match(/PR:\s*[A-Z]{2}\d+\/\d{2}[A-Z]{3}\d{2}\*([A-Z]{3})\b/i)?.[1]?.toUpperCase();
    const addDays=days=>new Date(Date.parse(departureDate+'T00:00:00Z')+days*86400000).toISOString().slice(0,10);
    // LAX-to-mainland flights cross the calendar boundary. Without an explicit
    // entry date, neither visa expiry nor a policy cutoff can use LAX departure day.
    const arrivalRange=departureDate&&origin==='LAX'&&toChinaDomestic&&!entryDate?{entryDateEarliest:addDays(1),entryDateLatest:addDays(2)}:{};
    const visaDecision = checkVisa({nationality:passportNat,destinationCountry,travelDate:departureDateText,entryDate,
      entryDateConflict:entryDates.length>1||entryDates.includes(null)||Boolean(departureDate&&origin==='LAX'&&toChinaDomestic&&entryDate&&entryDate<addDays(1)),...arrivalRange,
      passportType:/^[^/]+\/P\//i.test(passportRawLine)?'ordinary':'unknown',ckinLines:visaRelevantCkinLineList,
      allowImplicitChinaVisa:toChinaDomestic,allowImplicitDestinationVisa:hasCheckedOutbound&&destinationCountry==='VNM'});
    Object.assign(visaDecision,{nationality:passportNat||'UNK',destination:visaDest,destinationCountry});
    let visaStatus = visaDecision.status;
    let visaReason = visaDecision.reason;

    if (gateComments.length) {
      visaStatus = 'review';
      visaReason = `CKIN/NBRD: ${gateComments.join(' | ')}`;
    }

    const tkStatus = hasInfFlag ? (hasAdultTk && hasInfTk ? 'pass' : 'fail') : (hasAdultTk ? 'pass' : 'fail');
    const tkReason = hasInfFlag
      ? (!hasAdultTk && !hasInfTk ? 'INF requires both adult and infant tickets; both are missing'
        : !hasAdultTk ? `INF requires an adult ticket; infant ticket ${infantTicketNo} is present`
        : !hasInfTk ? `INF requires an infant ticket; adult ticket ${adultTicketNo} is present`
        : `Adult ticket ${adultTicketNo} and infant ticket ${infantTicketNo} are present`)
      : (!hasAdultTk ? 'Adult TKNE ticket is missing' : `Adult ticket ${adultTicketNo} is present`);

    const compoundBagWaiver = section.match(/^\s*PSM-(PSMEXBG0PC(?:TSXL|XCSQ|TXLK|QTQK|JMSQ))(?=\s|$)/im)?.[1]?.toUpperCase();
    const waived = Boolean(compoundBagWaiver) || /\bPSM-EXBG0PC/i.test(section);
    const fbaPcParsed = Number(section.match(/\bFBA\/(\d+)PC\b/i)?.[1] || 0);
    const fbaPc = fbaPcParsed || 2;
    const xbagPcValues = [...section.matchAll(/\bXBAG\s*\/\s*(\d+)\s*PC\b/gi)].map((m) => Number(m[1] || 0));
    const asvcXbagPcValues = [...section.matchAll(/^\s*ASVC-[^\n\r]*\bXBAG\s*\/\s*(\d+)\s*PC\b/gim)].map((m) => Number(m[1] || 0));
    const xbagPc = Math.max(0, ...xbagPcValues, ...asvcXbagPcValues);
    // ASVC PDBG quantities are additional pieces, not one piece per product.
    // Repeated displays of the same service must not grant the allowance twice.
    const asvcLines = section.match(/^\s*ASVC-[^\n\r]+/gim) || [];
    const uniqueAsvcLines = new Set(asvcLines.map((line) => line.trim().replace(/\s+/g, ' ').toUpperCase()));
    let asvcPdbgPc = 0;
    for (const line of uniqueAsvcLines) {
      for (const match of line.matchAll(/\bPDBG\b/g)) {
        const suffix = line.slice(match.index + match[0].length).trimStart();
        if (suffix.startsWith('/')) {
          const pieces = suffix.match(/^\/\s*(\d+)\s*PC(?=\s|$)/);
          asvcPdbgPc += Number(pieces?.[1] || 0);
        } else {
          asvcPdbgPc += 1;
        }
      }
    }
    const legacyPdbgCount = [...section.replace(/^\s*ASVC-[^\n\r]+/gim, '').matchAll(/\bPDBG\b/gi)].length;
    const pdbgPc = asvcPdbgPc + legacyPdbgCount;
    const hasExtraBaggageByTier = /\bFF\/MU\s+\d+\/(?:V|G|S)\b/i.test(section) || /\*1|\*2/.test(section);
    const tierExtraPc = hasExtraBaggageByTier ? 1 : 0;
    const infExtraPc = hasInfTk ? 1 : 0;
    const paidExtraPc = Math.max(0, xbagPc - fbaPc) + pdbgPc;
    const purchasedExtra = paidExtraPc + tierExtraPc + infExtraPc;
    const bagTagRaw = [...section.matchAll(/BAGTAG\/([^\n\r]+)/gi)]
      .map((m) => m[1] || '')
      .join(' ');
    const bagPieceMatches = [...bagTagRaw.matchAll(/([A-Z]{0,2}\s*\d{6,10})\/([A-Z]{3})\b/gi)];
    const uniqueBagPieces = new Map();
    for (const m of bagPieceMatches) {
      const tag = String(m[1] || '').replace(/\s+/g, '').toUpperCase();
      const dest = String(m[2] || '').toUpperCase();
      if (!tag || !dest) continue;
      uniqueBagPieces.set(`${tag}/${dest}`, dest);
    }
    const bagDestinations = uniqueBagPieces.size
      ? [...uniqueBagPieces.values()]
      : [...bagTagRaw.matchAll(/\/([A-Z]{3})\b/gi)].map((m) => (m[1] || '').toUpperCase());
    const bagTagCount = bagDestinations.length;
    const allowance = fbaPc + purchasedExtra;
    const bagTagSummary = uniqueBagPieces.size ? [...uniqueBagPieces.keys()].join(', ') : (bagDestinations.length ? bagDestinations.join(', ') : 'none');
    const bagDestinationSummary = bagDestinations.length ? [...new Set(bagDestinations)].join('/') : 'none';
    const bagAllowanceParts = [`FBA ${fbaPc}PC`];
    if (paidExtraPc > 0) bagAllowanceParts.push(`paid extra ${paidExtraPc}PC`);
    if (tierExtraPc > 0) bagAllowanceParts.push(`membership extra ${tierExtraPc}PC`);
    if (infExtraPc > 0) bagAllowanceParts.push(`INF extra ${infExtraPc}PC`);
    const bagBaseReason = () => `Allowance: ${bagAllowanceParts.join(' + ')} = ${allowance}PC; checked bags: ${bagTagCount}PC (${bagTagSummary}); bag destination: ${bagDestinationSummary}`;
    let bagStatus = waived ? 'pass' : (bagTagCount > allowance ? 'fail' : 'pass');
    let bagReason = waived ? `Bag check passed: ${compoundBagWaiver || 'EXBG0PC'} waiver found` : bagBaseReason();
    if (!waived && bagTagCount > allowance) {
      bagReason = `${bagBaseReason()}; bag count exceeds allowance`;
    }
    const hasMsgPvgOnly = /\bMSG-[^\n\r]*\bPVG\s+ONLY\b/i.test(section);
    const hasCkinPvgOnly = /\bCKIN[^\n\r]*\bPVG\s+ONLY\b/i.test(section);
    const allBagsToPvg = bagDestinations.length > 0 && bagDestinations.every((d) => d === 'PVG');
    const hasEdi = /\bEDI\b/i.test(section);
    const hasInbound = /^\s*I\/[^\n\r]*/im.test(section);
    if (!waived && hasEdi && hasInbound) {
      bagStatus = 'pass';
      bagReason = `${bagBaseReason()}; passed because EDI with inbound is allowed`;
    }
    if (!waived) {
      if ((hasMsgPvgOnly || hasCkinPvgOnly) && allBagsToPvg) {
        bagStatus = 'pass';
        bagReason = `${bagBaseReason()}; destination matches PVG ONLY instruction`;
      } else
      if (hasOutbound && bagDestinations.length > 0) {
        const allMatchOutbound = bagDestinations.every((d) => d === outboundDest.toUpperCase());
        bagStatus = allMatchOutbound ? bagStatus : (bagStatus === 'fail' ? 'fail' : 'review');
        bagReason = allMatchOutbound
          ? `${bagBaseReason()}; destination matches outbound ${outboundDest}`
          : `${bagBaseReason()}; bag destination does not match outbound ${outboundDest}`;
      } else if (!hasOutbound && bagDestinations.length > 0) {
        const allToPvg = bagDestinations.every((d) => d === 'PVG');
        bagStatus = allToPvg ? bagStatus : (bagStatus === 'fail' ? 'fail' : 'review');
        bagReason = allToPvg
          ? `${bagBaseReason()}; no outbound found, all bags go to PVG`
          : `${bagBaseReason()}; no outbound found, bag destination must be PVG`;
      }
    }

    let apiStatus = 'pass';
    const apiReasons = [];
    if (hasTimeOut) { apiStatus = 'fail'; apiReasons.push('USA TIME OUT'); }
    if (hasGovFail) { apiStatus = 'fail'; apiReasons.push('CHN GOV FAIL'); }
    if (isPassportExpired) { apiStatus = 'fail'; apiReasons.push(`Passport expired: ${expField}`); }
    else if (isPassportExpiringSoon) { apiStatus = 'fail'; apiReasons.push(`Passport expires within 3 months: ${expField}`); }
    if (passportNo && passportNo.length < 7) { apiStatus = 'fail'; apiReasons.push(`Wrong Passport: ${passportNo} has fewer than 7 characters`); }
    if (hasReview && apiStatus !== 'fail') { apiStatus = 'review'; apiReasons.push('WEB/EDI/Reswipe'); }
    if (!hasApiOperation && apiStatus !== 'fail') {
      apiStatus = 'review';
      apiReasons.push('missing API item');
    }
    if (apiNotWhitelisted && apiStatus !== 'fail') {
      apiStatus = 'review';
      apiReasons.push(`latest API AGT${latestApiAgent} not in whitelist`);
    }
    if (!hasTwoPassportCountryCodes && apiStatus !== 'fail') {
      apiStatus = 'review';
      apiReasons.push(`PASSPORT country code count is ${passportCountryCodes.length}, expected 2`);
    }

    if (isOffloaded) {
      return { bn, apiStatus: '', tkStatus: '', visaStatus: '', bagStatus: '', apiReason: 'Passenger record is DELETED/offloaded', tkReason: '', visaReason: '', bagReason: '', passportNo: '', dobKey, passportExpiryKey: expField, passengerRecord, offloaded: true };
    }

    if (hasCkinOkOverride) {
      return { bn, apiStatus: 'pass', tkStatus: 'pass', visaStatus: 'pass', bagStatus: 'pass', apiReason: '', tkReason: '', visaReason: 'CKIN OK override', bagReason, passportNo, dobKey, passportExpiryKey: expField, passengerRecord, offloaded: false };
    }

    return { bn, apiStatus, tkStatus, visaStatus, visaDecision, bagStatus, apiReason: apiReasons.join('; '), tkReason, visaReason, bagReason, passportNo, dobKey, passportExpiryKey: expField, passengerRecord, offloaded: false };
  });

  const duplicateGroups = syInfo.govAqq?.duplicatePassports || [];
  const govIssueBns = govAqqIssueBnSet(syInfo.govAqq);
  auditRows.forEach((row) => {
    if (row.offloaded) return;
    const dupList = [...new Set(duplicateGroups.filter(group => group.bns.includes(row.bn)).flatMap(group => group.bns))].sort();
    if (dupList.length > 1) {
      if (row.apiStatus !== 'fail') row.apiStatus = 'review';
      row.apiReason = row.apiReason ? `${row.apiReason}; Duplicate Passport (${dupList.join(',')})` : `Duplicate Passport (${dupList.join(',')})`;
    }
    if (!govIssueBns.has(row.bn)) {
      row.apiStatus = 'pass';
      row.apiReason = '';
    } else if (row.apiStatus === 'pass') {
      row.apiStatus = 'review';
      row.apiReason = 'GOV/AQQ needs review';
    }
    if (!row.apiReason && row.apiStatus === 'review') {
      row.apiReason = 'Need review';
    }
  });

  return auditRows.map(({ passportNo, ...rest }) => rest);
}


function enrichBadSeatListFromLog(log, syInfo, targetYmd = null) {
  if (!log || !syInfo?.flightNo || !syInfo?.flightDate) return [];
  const latestByBn = new Map();
  for (const sectionObj of splitLogicalSections(log)) {
    const section = sectionObj.content || '';
    if (!/\bPD\s*:/i.test(section) || !/CKIN\/BAD/i.test(section)) continue;
    if (!sectionMatchesFlightOperationDate(sectionObj, targetYmd, syInfo.flightNo)) continue;
    const pdMatch = section.match(/PD:\s*([A-Z0-9]+)\/(\d{2}[A-Z]{3}\d{2})/i);
    if (!pdMatch) continue;
    if (!matchesSyFlightRecord(pdMatch[1], pdMatch[2], syInfo)) continue;
    const ckinBadMatch = section.match(/^\s*CKIN\s+BAD\s+SEAT\s+([0-9]{1,3}[A-Z])\b/im);
    if (!ckinBadMatch) continue;
    const passengerLine = getPassengerRecordLine(section);
    const bn = passengerBn(section);
    if (!bn) continue;
    const ts = parseSectionTimestamp(sectionObj.timestamp);
    const row = {
      bn,
      name: getPassengerNameFromSection(section) || (passengerLine.match(/^\s*\d+\.\s*([A-Z/]+)/i)?.[1] || 'UNKNOWN'),
      seat: ckinBadMatch[1].toUpperCase(),
      hasBadSeat: true,
      badSeatReason: `CKIN BAD SEAT ${ckinBadMatch[1].toUpperCase()}`,
      ts
    };
    const prev = latestByBn.get(bn);
    if (!prev || ts >= prev.ts) latestByBn.set(bn, row);
  }
  return [...latestByBn.values()]
    .sort((a, b) => Number(a.bn) - Number(b.bn))
    .map(({ ts, ...row }) => row);
}

function sortSYMatches(matches, preferredFlightNo = '') {
  const preferred = String(preferredFlightNo || '').trim().toUpperCase();
  return matches.slice().sort((a, b) => {
    if (preferred) {
      const aPreferred = sameOperationalFlightNo(a.info?.flightNo, preferred) ? 1 : 0;
      const bPreferred = sameOperationalFlightNo(b.info?.flightNo, preferred) ? 1 : 0;
      if (aPreferred !== bPreferred) return bPreferred - aPreferred;
    }
    return parseSectionTimestamp(b.section.timestamp) - parseSectionTimestamp(a.section.timestamp);
  });
}



// BND provides the authoritative BN snapshot; SY supplies the infant count.
// BOX requires both SY and BND; individual passenger lookups never supply BOX data.
function findBoardingBoxInfo(log, flightNo, flightDate) {
  const sections = splitLogicalSections(log);
  const match = sections.map(section => ({ section, info: parseSYSection(section) }))
    .filter(({ section, info }) => /^>\s*SY\b/im.test(section.content || '') && info
      && matchesSyFlightRecord(info.flightNo, info.flightDate, { flightNo, flightDate }))
    .sort((a, b) => parseSectionTimestamp(b.section.timestamp) - parseSectionTimestamp(a.section.timestamp))[0];
  if (!match) return null;
  const operationDay = getYmdFromTimestamp(match.section.timestamp);
  let bnd = null;
  const chronological = sections.map((section, index) => ({ section, index }))
    .sort((a, b) => parseSectionTimestamp(a.section.timestamp) - parseSectionTimestamp(b.section.timestamp) || a.index - b.index);
  for (const { section } of chronological) {
    const text = section.content || '';
    if (!sectionMatchesFlightOperationDate(section, operationDay, flightNo)) continue;
    const bndHeader = text.match(/^\s*(?:>\s*)?BND:\s*([A-Z0-9]+)\/(\d{2}[A-Z]{3}\d{2})LAX\b/im);
    if (bndHeader && matchesSyFlightRecord(bndHeader[1], bndHeader[2], { flightNo, flightDate })) {
      const range = text.match(/BOARDING NUMBER RANGE:\s*(\d{1,3})\s*--?\s*(\d{1,3})\b/i);
      const deletion = text.match(/(\d+)\s+BOARDING NUMBER\(S\) DELETED:\s*\n((?:[ \t]*\d[^\n]*\n?)*)/i);
      const removed = [];
      // With no deleted BNs the terminal omits the deletion block entirely.
      // NONLAX marks the next field, so a range-only truncated response still
      // cannot masquerade as a complete snapshot with zero deletions.
      const noDeletions = !/BOARDING NUMBER\(S\) DELETED/i.test(text) && /^\s*NONLAX:/im.test(text);
      let validDeletion = Boolean(deletion) || noDeletions;
      // BND compresses consecutive deleted BNs, e.g. 72-76 means five passes.
      for (const token of (deletion?.[2] || '').trim().split(/\s+/).filter(Boolean)) {
        const numbers = token.match(/^(\d{1,3})(?:-(\d{1,3}))?$/);
        const first = Number(numbers?.[1]), last = Number(numbers?.[2] ?? numbers?.[1]);
        if (!numbers || last < first) { validDeletion = false; break; }
        for (let bn = first; bn <= last; bn++) removed.push(bn);
      }
      const start = Number(range?.[1]), end = Number(range?.[2]);
      if (range && start > 0 && end >= start && validDeletion && removed.length === (noDeletions ? 0 : Number(deletion?.[1]))
        && new Set(removed).size === removed.length && removed.every(bn => bn >= start && bn <= end)) {
        bnd = { start, end, removed, ts: parseSectionTimestamp(section.timestamp) };
      }
    }
  }
  if (!bnd) return null;
  const triple = match.info.checkedIn?.slice(1, 4);
  const expectedPassengers = triple?.length === 3 ? triple.reduce((sum, value) => sum + Number(value), 0) : null;
  // SY omits I00 when there are no infants. Only infer zero when its
  // checked-in passenger counts are present; an incomplete SY stays unknown.
  const expectedInfants = match.info.inf == null ? (expectedPassengers == null ? null : 0) : Number(match.info.inf);
  const maxBn = bnd.end;
  const bns = Array.from({ length: bnd.end - bnd.start + 1 }, (_, i) => bnd.start + i).filter(bn => !bnd.removed.includes(bn));
  const passengers = bns.length;
  const infants = expectedInfants;
  // Identify each SY capture, including a newer capture with unchanged counts.
  const syRevision = require('node:crypto').createHash('sha256')
    .update(`${match.section.timestamp}\n${match.section.content}`).digest('hex');
  return { flightNo, flightDate, maxBn, source: 'BND', syRevision, bns, infantBns: [],
    passengers, infants, total: infants == null ? null : passengers + infants, expectedPassengers, expectedInfants,
    expectedTotal: expectedPassengers == null || expectedInfants == null ? null : expectedPassengers + expectedInfants,
    matched: expectedPassengers != null && expectedInfants != null && passengers === expectedPassengers && infants === expectedInfants
      && (maxBn == null || bns.every(bn => bn <= maxBn)) };
}

function findSYInfo(log, queryDate, options = {}) {
  const sections = splitLogicalSections(log);
  const preferredFlightNo = String(options.preferredFlightNo || '').trim().toUpperCase();
  const strictPreferredFlight = Boolean(options.strictPreferredFlight && preferredFlightNo);
  const sySections = sections.filter(s => /^>\s*SY(?:\/\d{2}[A-Z]{3}(?:\d{2})?)?/im.test(s.content || '') && /SY:\s*[A-Z0-9]+\/(\d{2}[A-Z]{3}\d{2})/i.test(s.content || ''));

  if (!sySections.length) return null;

  if (queryDate) {
    const matched = sortSYMatches(sySections
      .map(s => ({ section: s, info: parseSYSection(s) }))
      .filter(x => x.info)
      .filter(x => !strictPreferredFlight || sameOperationalFlightNo(x.info.flightNo, preferredFlightNo))
      .filter(x => x.info.flightDate?.startsWith(queryDate)), preferredFlightNo);
    if (matched.length) {
      const info = matched[0].info;
      const targetYmd = getYmdFromTimestamp(matched[0].section.timestamp);
      info.chdList = enrichCHDListFromLog(log, info, targetYmd);
      info.govAqq = enrichGovAqqFromLog(log, info, targetYmd);
      info.wchList = [];
      info.badSeatList = enrichBadSeatListFromLog(log, info, targetYmd);
      info.membershipList = enrichMembershipListFromLog(log, info, targetYmd);
      info.seatMapRecords = enrichSeatMapRecordsFromLog(log, info, targetYmd);
      info.bnAudit = enrichBnAuditFromLog(log, info, targetYmd);
      info.checkinAgentStats = enrichCheckinAgentStatsFromLog(log, info, targetYmd);
      info.psmList = enrichPsmListFromLog(log, info, targetYmd);
      info.infTicketAudit = enrichInfantTicketAuditFromLog(log, info, targetYmd);
      info.crewApis = enrichCrewApisFromLog(log, info, targetYmd, options.preparationLog, options.completedSteps);
      info.jcsy = info.crewApis?.jcsy || null;
      return info;
    }
  }

  const parsed = sySections
    .map(s => ({ section: s, info: parseSYSection(s) }))
    .filter(x => x.info)
    .filter(x => !strictPreferredFlight || sameOperationalFlightNo(x.info.flightNo, preferredFlightNo));

  const latestLogSection = sections
    .slice()
    .sort((a, b) => parseSectionTimestamp(b.timestamp) - parseSectionTimestamp(a.timestamp))[0];

  const fallbackToday = new Date();
  const fallbackMon = ['JAN', 'FEB', 'MAR', 'APR', 'MAY', 'JUN', 'JUL', 'AUG', 'SEP', 'OCT', 'NOV', 'DEC'][fallbackToday.getMonth()];
  const fallbackDd = String(fallbackToday.getDate()).padStart(2, '0');
  const fallbackYy = String(fallbackToday.getFullYear()).slice(-2);
  const fallbackFlightDate = `${fallbackDd}${fallbackMon}${fallbackYy}`;

  const todayFlightDate = getFlightDateFromTimestamp(latestLogSection?.timestamp) || fallbackFlightDate;

  const targetFlightDate = options.preferNextDay
    ? (() => {
        const m = todayFlightDate.match(/^(\d{2})([A-Z]{3})(\d{2})$/);
        if (!m) return todayFlightDate;
        const monthMap = { JAN: 0, FEB: 1, MAR: 2, APR: 3, MAY: 4, JUN: 5, JUL: 6, AUG: 7, SEP: 8, OCT: 9, NOV: 10, DEC: 11 };
        const monIdx = monthMap[m[2]];
        if (monIdx === undefined) return todayFlightDate;
        const d = new Date(Number(`20${m[3]}`), monIdx, Number(m[1]));
        d.setDate(d.getDate() + 1);
        const mons = ['JAN','FEB','MAR','APR','MAY','JUN','JUL','AUG','SEP','OCT','NOV','DEC'];
        return `${String(d.getDate()).padStart(2, '0')}${mons[d.getMonth()]}${String(d.getFullYear()).slice(-2)}`;
      })()
    : todayFlightDate;
  const todayMatches = sortSYMatches(
    parsed.filter(x => x.info.flightDate === targetFlightDate),
    preferredFlightNo
  );

  if (todayMatches.length) {
    const info = todayMatches[0].info;
    const targetYmd = getYmdFromTimestamp(todayMatches[0].section.timestamp);
    info.chdList = enrichCHDListFromLog(log, info, targetYmd);
    info.govAqq = enrichGovAqqFromLog(log, info, targetYmd);
    info.wchList = [];
    info.badSeatList = enrichBadSeatListFromLog(log, info, targetYmd);
    info.membershipList = enrichMembershipListFromLog(log, info, targetYmd);
    info.seatMapRecords = enrichSeatMapRecordsFromLog(log, info, targetYmd);
    info.bnAudit = enrichBnAuditFromLog(log, info, targetYmd);
    info.checkinAgentStats = enrichCheckinAgentStatsFromLog(log, info, targetYmd);
    info.psmList = enrichPsmListFromLog(log, info, targetYmd);
    info.infTicketAudit = enrichInfantTicketAuditFromLog(log, info, targetYmd);
    info.crewApis = enrichCrewApisFromLog(log, info, targetYmd, options.preparationLog, options.completedSteps);
    info.jcsy = info.crewApis?.jcsy || null;
    return info;
  }

  return null;
}

module.exports = { findBoardingBoxInfo, findSYInfo, parseSYSection, normalizeOperationalFlightNo, normalizeJcsyFlightNo, sectionMatchesFlightOperationDate, matchesSyFlightRecord, extractPassportCountryCodes, parseJcsyRows, hasUnclearedApiSourceRisk, extractInvoluntaryUpgrade, enrichCheckinAgentStatsFromLog, hasChdServiceCode, isCcAirportClosedContent, isCclClosedContent };
