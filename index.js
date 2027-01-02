const { createSendMessageHandler } = require('./sendMessageApi');
const { pnrRecordMatchesFlight } = require('./cbsRecordParser');
const { runWithBoardingFlight, normalizeBoardingFlight } = require('./boardingContext');
const { scopedLog, discoverFlights, operationalDate, normalizeSupportedFlight } = require('./flightContext');
require('dotenv').config();

const express = require('express');
const fs = require('fs/promises');
const path = require('path');
const PirDelivery = require('./public/public/pir-delivery');
const CbsReport = require('./cbsReport');
const CbsEmailLog = require('./cbsEmailLog');
const BaggageGuide = require('./public/public/baggage-guide');
const { BoardingSqliteLive } = require('./boardingSqliteLive');
const { createNbrdConfirmationStore } = require('./nbrdConfirmation');
const { nbrdEntriesFromFb, nbrdEntriesFromPd } = require('./boardingNbrd');

const {

  passengers,

  parseIncrementalLog,

  splitLogicalSections,

  findBySeat,

  findByName,

  findByFFNumber,

  findByBagtag

} = require('./flightParser');
const { matchMuFlight, parseEmergencyBoardScan } = require('./cbsScanParser');
const { parseSpmlLog } = require('./spmlParser');
const { findLinkedRushBagRecords, outboundRushBagRecord } = require('./rushBagNotification');
const { createWchcNotifier } = require('./wchcNotification');

const {

  parsePDLog,

  findPDByFFNumber

} = require('./pdParser');

const {

  getLatestFlightLog: downloadLatestFlightLog,

  getFlightLogByDate,
  getSyBagInfoByDate,
  getSalesReportMeta,
  downloadSalesReportByFlight,
  getSalesDetailsReportRows,
  syncSalesDetailsFromSourceSheet,
  sendNextDayInfoEmail,
  getStoredReportRows,
  getVipReportRows,
  getPsmMsgReportRows,
  getInadReportRows,
  getWheelchairReportRows,
  getSpmlReportRows,
  appendStoredReportRows,
  appendVipReportRows,
  appendPsmMsgReportRows,
  appendSpmlReportRows,
  updatePsmMsgReportRemark,
  pruneStoredReportRows,
  findTestBaggageByTag,
  getTestBaggageReportRows,
  hasOutboundRushBaggage,
  appendTestBaggageRecord,
  updateTestBaggageRecord,
  updateFscExchangeRate,
  extractFscExchangeRate,
  updateSyBookingCounts,
  appendCbsCase,
  getCbsDamageImage,
  appendWrongBaggageSubmission,
  getWrongBaggageSubmissions,
  updateWrongBaggageSubmission,
  appendContactFormSubmission,
  getContactFormSubmissions,
  appendCbsWorldTracerCase,
  getCbsWorldTracerCases,
  updateCbsWorldTracerCase,
  getCbsUnresolvedBaggageCases,
  appendCbsUnresolvedBaggageCase,
  updateCbsUnresolvedBaggageWorldTracer,
  updateCbsUnresolvedBaggageDetails,
  findCbsPnrRecordsByBagTag,
  updateCbsUnresolvedBaggageRush,
  deleteCbsUnresolvedBaggageComment,
  changeCbsUnresolvedBaggageType,
  exchangeCbsUnresolvedBaggageTag,
  resolveCbsUnresolvedBaggageCase,
  reopenCbsUnresolvedBaggageCase,
  getCbsCases,
  getCbsCaseCounts,
  updateCbsCase,
  updateCbsShippingInvoice,
  deleteCbsCaseComment,
  getCbsMissingBagReports,
  markCbsMissingBagCase,
  acknowledgeCbsMissingBag,
  sendCbsCaseEmail,
  recordCbsCaseEmail,
  attachCbsEmailLog,
  sendBagRoomUnloadAlertEmail,
  hasSentBagRoomUnloadAlertEmail,
  readBagRoomUnloadAlertState,
  writeBagRoomUnloadAlertState,
  sendWrongBaggageCaseEmail,
  sendMisconnectionAssistanceEmail,
  getCbsBaggageChartImage,
  getCbsOpenBagAuthorizationPdf,
  appendRecordScanRecord,
  readNotesDriveStore,
  writeNotesDriveStore

} = require('./googleDrive');

const nbrdConfirmations = createNbrdConfirmationStore();
let boardingBoxCache;
const dashboardSySnapshot=new (require('./dashboardSySnapshot').DashboardSySnapshot)({db:require('./db'),completed:(flight,date)=>flightModules.get(flight,date)});
let pendingDashboardLog=null,dashboardSnapshotScheduled=false;
function warmDashboardSnapshot(log){if(!log)return;pendingDashboardLog=log;if(dashboardSnapshotScheduled)return;dashboardSnapshotScheduled=true;setImmediate(()=>{const current=pendingDashboardLog;pendingDashboardLog=null;dashboardSnapshotScheduled=false;try{dashboardSySnapshot.updateFromLog(current,(flight,date)=>Boolean(etermLog.peek(flight,date)));}catch(error){console.warn('Dashboard snapshot:',error.message);}});}
const boardingLive = new BoardingSqliteLive({ db: require('./db'), onReset: scope => {
  if (scope) nbrdConfirmations.clearScope(scope.flight, scope.date);
  else { nbrdConfirmations.clear(); boardingBoxCache?.invalidate(); }
} });
boardingLive.startCleanup();
const flightDayStore=new (require('./flightDayStore').FlightDayStore)({db:require('./db'),beforeAccess:()=>boardingLive.cleanupIfDue()});
require('./flightDayStore').setCurrent(flightDayStore);
// Flight Control reads the complete Eterm log from Google Drive (etermLog.js).
const { EtermLog, MailChecks, driveSource, withoutDocuments } = require('./etermLog');
const flightAnswer = (req, sy) => req.reviewAccount ? withoutDocuments(sy) : sy;
const etermLog = new EtermLog({ source: driveSource(require('./googleDrive').drive), operationalLog: () => flightDayStore.log(),
  completed: (flight, date) => flightModules.get(flight, date), onChange: (date, flights) => flights.forEach(flight => { linkSalesFlight(date, flight); notifyFlightControl(flight); }),
  onSections: text => { if (flightDayStore.ingest(text).changes) operationalLogUpdated(flightDayStore.log()); } });
const mailChecks = new MailChecks({ ...require('./googleDrive'), onChange: flight => notifyFlightControl(flight) });
// Sales Details: the flight of a sold EMD comes from the passenger record that names it.
function linkSalesFlight(date, flight) {
  try {
    const { local, paidEmds, flightDay } = require('./reportSqlite');
    local().linkSalesFlight(flight, flightDay(date), paidEmds(etermLog.current?.flights[flight]?.sy));
  } catch (error) { console.warn('Sales Details flight:', error.message); }
}
// Tells open Flight Control pages to load the flight again; carries no flight data.
function notifyFlightControl(flight) { publishSyRefresh('SY ' + flight, { changed: Date.now() }); }
// Today's SY/BND come from the Eterm log on Google Drive (checked every minute, and when
// someone opens Flights) and from approved desktops; the newest section of a flight wins.
// BAB cleanup owns their retention.
function operationalLogUpdated(log){boardingBoxCache.updateFromLog(log);warmDashboardSnapshot(log);}
const flightListCache={read:async()=>{await etermLog.touch(flightDayStore.snapshot().flights.length?0:8000);return flightDayStore.snapshot();}};
boardingBoxCache = new (require('./boardingBoxCache').BoardingBoxCache)({ db:require('./db'),
  loadLog:async()=>flightDayStore.log(), beforeAccess:() => boardingLive.cleanupIfDue() });
boardingBoxCache.start();
etermLog.start();
async function getLatestFlightLog() {
  const log = await downloadLatestFlightLog();
  return log;
}
const boardingDate = req => String(req.query.flightDate || req.body?.flightDate || operationalDate()).toUpperCase();

const {

  Client,

  GatewayIntentBits

} = require('discord.js');

const fbLookup =
  require('./fbLookup');
const { findSYInfo } = require('./syParser');
const NEXTDAY_INFO_DISCORD_CHANNEL_ID = '1399400605742661702';
const TRANSIT_240_DISCORD_CHANNEL_ID = process.env.TRANSIT_240_DISCORD_CHANNEL_ID || '1365773224276660257';
const WRONG_BAGGAGE_DISCORD_CHANNEL_ID = process.env.WRONG_BAGGAGE_DISCORD_CHANNEL_ID || '1534758804535640227';
const CBS_DELAYED_LOST_DISCORD_CHANNEL_ID = process.env.CBS_DELAYED_LOST_DISCORD_CHANNEL_ID || '1534758703369289821';
const CBS_LOST_DISCORD_ROLE_ID = process.env.CBS_LOST_DISCORD_ROLE_ID || '1268619386948685877';
const CBS_DAMAGED_DISCORD_CHANNEL_ID = process.env.CBS_DAMAGED_DISCORD_CHANNEL_ID || process.env.CBS_ATTACHMENTS_DISCORD_CHANNEL_ID || '1527344986075693167';
const CBS_UPCOMING_RUSH_DISCORD_CHANNEL_ID = process.env.CBS_UPCOMING_RUSH_DISCORD_CHANNEL_ID || '1252032351131799654';
const CBS_RUSH_BAG_DISCORD_CHANNEL_ID = process.env.CBS_RUSH_BAG_DISCORD_CHANNEL_ID || '1574549650311221301';
const CBS_DPR_WORLDTRACER_DISCORD_ROLE_ID = process.env.CBS_DPR_WORLDTRACER_DISCORD_ROLE_ID || '1268619386948685877';
const CONTACT_FORM_DISCORD_CHANNEL_ID = process.env.CONTACT_FORM_DISCORD_CHANNEL_ID || '1531867051755442266';
const CONTACT_FORM_DISCORD_ROLE_ID = process.env.CONTACT_FORM_DISCORD_ROLE_ID || '1252026975279906876';

const DEFAULT_PERMISSIONS = {
  canViewTravelDocs: true,
  canViewMembership: true,
  canViewTicket: true,
  canViewBags: true,
  canViewInbound: true,
  canViewOutbound: true,
  canViewCheckinDetails: true,
  canView240Info: true,
  canViewSpecialService: true,
  canViewSpecialMeals: true,
  canViewLoungeAccess: true,
  canViewGuestAccess: true,
  canViewPaidService: true
};


function isoDateToLogDateParts(isoDate) {
  const match = String(isoDate || '').match(/^(\d{4})-(\d{2})-(\d{2})$/);
  if (!match) return null;
  const months = ['JAN', 'FEB', 'MAR', 'APR', 'MAY', 'JUN', 'JUL', 'AUG', 'SEP', 'OCT', 'NOV', 'DEC'];
  const monthName = months[Number(match[2]) - 1];
  if (!monthName) return null;
  return { date: `${match[3]}${monthName}`, yearSuffix: match[1].slice(-2) };
}

const APP_TIME_ZONE = process.env.APP_TIME_ZONE || 'America/Los_Angeles';

function todayIsoUtc() {
  const parts = new Intl.DateTimeFormat('en-CA', {
    timeZone: APP_TIME_ZONE,
    year: 'numeric',
    month: '2-digit',
    day: '2-digit',
  }).formatToParts(new Date());
  const values = Object.fromEntries(parts.map((part) => [part.type, part.value]));
  return `${values.year}-${values.month}-${values.day}`;
}

function monthNameToNumber(monthName) {
  const months = { JAN: '01', FEB: '02', MAR: '03', APR: '04', MAY: '05', JUN: '06', JUL: '07', AUG: '08', SEP: '09', OCT: '10', NOV: '11', DEC: '12' };
  return months[String(monthName || '').slice(0, 3).toUpperCase()] || '';
}

function flightDateToIsoDate(flightDate) {
  const match = String(flightDate || '').toUpperCase().match(/^(\d{2})([A-Z]{3})(\d{2})$/);
  const month = monthNameToNumber(match?.[2]);
  if (!match || !month) return '';
  return `20${match[3]}-${month}-${match[1]}`;
}

function sectionTimestampToIsoDate(section) {
  const match = String(section || '').match(/^(\d{4})\s+([A-Z][a-z]+)\s+(\d{1,2}),/);
  const month = monthNameToNumber(match?.[2]);
  if (!match || !month) return '';
  return `${match[1]}-${month}-${String(match[3]).padStart(2, '0')}`;
}

function sectionTimestampToMs(section) {
  const match = String(section || '').match(/^(\d{4})\s+([A-Z][a-z]+)\s+(\d{1,2}),\s+[^,]+,\s+(\d{2}):(\d{2}):(\d{2})/);
  const month = monthNameToNumber(match?.[2]);
  if (!match || !month) return 0;
  return Date.UTC(Number(match[1]), Number(month) - 1, Number(match[3]), Number(match[4]), Number(match[5]), Number(match[6]));
}

function addIsoDays(isoDate, days) {
  const match = String(isoDate || '').match(/^(\d{4})-(\d{2})-(\d{2})$/);
  if (!match) return '';
  const date = new Date(Date.UTC(Number(match[1]), Number(match[2]) - 1, Number(match[3]) + Number(days || 0)));
  return `${date.getUTCFullYear()}-${String(date.getUTCMonth() + 1).padStart(2, '0')}-${String(date.getUTCDate()).padStart(2, '0')}`;
}


function isoDateToEmailSubjectDate(isoDate) {
  const match = String(isoDate || '').match(/^(\d{4})-(\d{2})-(\d{2})$/);
  if (!match) return '';
  const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  const month = months[Number(match[2]) - 1];
  return month ? `${month}-${match[3]}` : '';
}

function retCountsFromSyInfo(syInfo) {
  const ret = syInfo?.reservationTicketed;
  if (!ret || ret.length < 4) return null;
  return {
    firstClass: String(Number(ret[1]) || 0),
    businessClass: String(Number(ret[2]) || 0),
    economyClass: String(Number(ret[3]) || 0)
  };
}

function transferCountsFromJcsy(jcsy) {
  const rows = Array.isArray(jcsy?.rows) ? jcsy.rows : [];
  if (!jcsy?.complete || !jcsy?.paginationComplete || !rows.length) return null;
  return rows.reduce((acc, row) => {
    const total = Number(row?.total) || 0;
    const hasDeparture = Boolean(String(row?.departure || row?.depart || '').trim());
    if (!hasDeparture || row?.overnight || row?.category === 'overnight' || row?.category === 'pvgOnly') acc.overnightPassengers += total;
    else if (row?.isDomestic || row?.market === 'Domestic' || row?.category === 'domestic') acc.domesticTransfer += total;
    else acc.internationalTransfer += total;
    return acc;
  }, { internationalTransfer: 0, domesticTransfer: 0, overnightPassengers: 0 });
}

function nextDayInfoDetailsFromSyInfo(syInfo) {
  const cabinCounts = retCountsFromSyInfo(syInfo);
  const transferCounts = transferCountsFromJcsy(syInfo?.jcsy);
  if (!cabinCounts || !transferCounts) return null;
  return Object.fromEntries(Object.entries({ ...cabinCounts, ...transferCounts })
    .map(([key, value]) => [key, String(value)]));
}


function buildNextDayInfoDetailLines(details = {}) {
  return [
    `First Class: ${details.firstClass || '--'}`,
    `Business Class: ${details.businessClass || '--'}`,
    `Economy Class: ${details.economyClass || '--'}`,
    '',
    `International Transfer: ${details.internationalTransfer || '--'}`,
    `Domestic Transfer: ${details.domesticTransfer || '--'}`,
    `Overnight passengers: ${details.overnightPassengers || '--'}`
  ].join('\n');
}

function buildNextDayInfoEmailBody(subjectDate, details) {
  return [
    'To whom it may concern,',
    '',
    `Please see the list below for ${subjectDate} flight information details.`,
    '',
    `First Class:  ${details.firstClass}`,
    `Business Class:  ${details.businessClass}`,
    `Economy Class:  ${details.economyClass}`,
    '',
    '',
    'For Ops:',
    '',
    `International Transfer:  ${details.internationalTransfer}`,
    `Domestic Transfer:  ${details.domesticTransfer}`,
    `Overnight passengers:  ${details.overnightPassengers}`,
    '',
    'Thank you,',
    '',
    'CHINA EASTERN AIRLINES LAX STATION (BOT)'
  ].join('\n');
}

function splitReportSections(log) {
  return String(log || '')
    .split(/(?=\n?\d{4}\s+[A-Z][a-z]+\s+\d{1,2},\s+[A-Z][a-z]+,\s+\d{2}:\d{2}:\d{2}\s*\n>)/g)
    .map((content) => content.trim())
    .filter(Boolean);
}

function cleanVipName(value) {
  return String(value || '')
    .toUpperCase()
    .replace(/\+$/g, '')
    .replace(/\s+/g, '')
    .replace(/\/+$/g, '');
}

function cleanVipPassengerName(value) {
  return cleanVipName(value).replace(/\/+$/g, '');
}

function hasVipServiceMarker(section) {
  const text = require('./passengerServiceText').withoutContactDetails(section);
  return /(?:^|\s)PSM-\/VIP(?:\s|$)/im.test(text)
    || /(?:^|[\s/])VIP(?:[\s/]|$)/i.test(text);
}

function extractVipNameCandidate(section) {
  const text = String(section || '');
  const namMatch = text.match(/^\s*NAM\s+([A-Z][A-Z/]+VIP)\b/im);
  if (namMatch) return { name: cleanVipPassengerName(namMatch[1]), source: 'NAM' };

  const passengerLine = text.match(/^\s*\d+\.\s*([A-Z][A-Z/]+(?:VIP)?\+?)\b.*?\bBN\s*\d{1,3}\b/im);
  const passengerName = cleanVipName(passengerLine?.[1]);
  if (passengerName.endsWith('VIP')) return { name: cleanVipPassengerName(passengerName), source: 'Passenger Line' };

  if (passengerName && hasVipServiceMarker(text)) {
    return { name: cleanVipPassengerName(passengerName), source: 'VIP Service' };
  }

  return null;
}

function extractBagsForVip(section) {
  const bagTags = [];
  const bagTagMatch = String(section || '').match(/\bBAGTAG\/([^\n\r]+)/i);
  if (bagTagMatch) {
    bagTagMatch[1].replace(/\b(\d{6,})(?:\/([A-Z]{3}))?\b/gi, (value, tag, destination) => {
      bagTags.push(`${tag}${destination ? `/${String(destination).toUpperCase()}` : ''}`);
      return value;
    });
  }
  return bagTags.length ? bagTags.join(' /') : '';
}

function extractVipPassengersFromLog(log, isoDate) {
  const latestByPassengerFlight = new Map();

  for (const section of splitReportSections(log)) {
    if (!/\bPR:\s*[A-Z0-9]+\//i.test(section)) continue;
    const vip = extractVipNameCandidate(section);
    if (!vip?.name) continue;

    const sectionIsoDate = sectionTimestampToIsoDate(section);
    if (sectionIsoDate !== isoDate) continue;

    const prMatch = section.match(/\bPR:\s*([A-Z0-9]+)\/(\d{2}[A-Z]{3}\d{2})/i);
    const flightDate = prMatch?.[2]?.toUpperCase() || '';

    const bn = section.match(/\bBN\s*(\d{1,3})\b/i)?.[1]?.replace(/^0+(?=\d)/, '') || '';
    const passengerLine = section.match(/^\s*\d+\.[^\n\r]*/im)?.[0] || '';
    const seat = (
      passengerLine.match(/\bBN\s*\d{1,3}\s+\*?(\d{1,3}[A-Z])\b/i)?.[1] ||
      passengerLine.match(/\bSNR?\s*(\d{1,3}[A-Z])\b/i)?.[1] ||
      ''
    ).toUpperCase();
    const row = {
      date: isoDate,
      flightNo: prMatch?.[1]?.toUpperCase() || '',
      flightDate,
      passenger: vip.name,
      bn,
      seat,
      bags: extractBagsForVip(section),
      source: vip.source,
      timestampMs: sectionTimestampToMs(section)
    };
    if (row.flightNo === 'MU586' && (!row.bn || !row.seat)) continue;
    const key = `${row.flightNo}|${row.flightDate}|${row.passenger}`;
    const existing = latestByPassengerFlight.get(key);
    if (!existing || row.timestampMs >= existing.timestampMs) latestByPassengerFlight.set(key, row);
  }

  return Array.from(latestByPassengerFlight.values())
    .sort((a, b) => (a.flightNo || '').localeCompare(b.flightNo || '') || Number(a.bn || 0) - Number(b.bn || 0) || (a.passenger || '').localeCompare(b.passenger || ''));
}

async function getLogForIsoDate(isoDate) {
  if (isoDate === todayIsoUtc()) return getLatestFlightLog();
  const parts = isoDateToLogDateParts(isoDate);
  if (!parts) return null;
  return getFlightLogByDate(parts.date, parts.yearSuffix);
}

function isoDateToSyDate(isoDate) {
  const parts = isoDateToLogDateParts(isoDate);
  return parts?.date || '';
}

const fscRateSheetSyncCache = new Map();
const syBookingSheetSyncCache = new Map();
const salesDetailsSheetSyncCache = new Map();
const SALES_DETAILS_SYNC_RETRY_MS = 5 * 60 * 1000;
const preflightStepCache = new Map();
const flightModules=new (require('./flightModuleState').FlightModuleState)(require('./db'));

function preflightCacheKey(syInfo, isoDate, stepKey) {
  const parts = [syInfo?.flightNo || 'SY', isoDate || todayIsoUtc(), stepKey];
  return parts.join('|');
}

function findCrewApiStep(syInfo, stepKey) {
  return syInfo?.crewApis?.steps?.find((step) => step.key === stepKey) || null;
}

function rememberCompletedPreflightSteps(syInfo, isoDate) {
  flightModules.remember(syInfo,isoDate);
  (syInfo?.crewApis?.steps || []).forEach((step) => {
    if (step?.key && step.complete) preflightStepCache.set(preflightCacheKey(syInfo, isoDate, step.key), { ...step });
  });
}

function applyCachedCompletedPreflightSteps(syInfo, isoDate) {
  flightModules.apply(syInfo,isoDate);
  (syInfo?.crewApis?.steps || []).forEach((step) => {
    if (step?.key) applyCachedPreflightStep(syInfo, isoDate, step.key);
  });
}

function applyCachedPreflightStep(syInfo, isoDate, stepKey) {
  const step = findCrewApiStep(syInfo, stepKey);
  const completed=flightModules.get(syInfo?.flightNo,isoDate)[stepKey];
  if(step&&completed?.complete){Object.assign(step,completed,{cached:true});return true;}
  const cached = preflightStepCache.get(preflightCacheKey(syInfo, isoDate, stepKey));
  if (!step || !cached?.complete) return false;
  Object.assign(step, { ...cached, cached: true });
  return true;
}

function cacheCompletedPreflightStep(syInfo, isoDate, stepKey) {
  const step = findCrewApiStep(syInfo, stepKey);
  if (step?.complete) {preflightStepCache.set(preflightCacheKey(syInfo, isoDate, stepKey), { ...step });flightModules.remember(syInfo,isoDate);}
}

async function syncFscRateFromTodaySyLog(log, isoDate) {
  if (isoDate !== todayIsoUtc()) return { skipped: true, reason: 'not today' };
  const cached = fscRateSheetSyncCache.get(isoDate);
  if (cached?.rate) return { ...cached, skipped: true, reason: 'already synced' };

  const rate = extractFscExchangeRate(log);
  if (!rate) return { skipped: true, reason: 'rate not found' };

  try {
    const result = await updateFscExchangeRate(rate);
    const synced = { ...result, skipped: false };
    fscRateSheetSyncCache.set(isoDate, synced);
    return synced;
  } catch (err) {
    return { skipped: true, rate, error: err?.message || 'Sheet sync failed' };
  }
}

function syBookingCountsFromRetMatch(matchArray) {
  if (!Array.isArray(matchArray) || matchArray.length < 4) return null;
  return [matchArray[1], matchArray[2], matchArray[3]];
}

async function syncSyBookingFromTodaySy(syInfo, isoDate) {
  if (isoDate !== todayIsoUtc()) return { skipped: true, reason: 'not today' };
  const cached = syBookingSheetSyncCache.get(isoDate);
  if (cached?.counts) return { ...cached, skipped: true, reason: 'already synced' };

  const counts = syBookingCountsFromRetMatch(syInfo?.reservationTicketed);
  if (!counts) return { skipped: true, reason: 'RET booking not found' };

  try {
    const result = await updateSyBookingCounts(counts);
    const synced = { ...result, skipped: false };
    syBookingSheetSyncCache.set(isoDate, synced);
    return synced;
  } catch (err) {
    return { skipped: true, counts: { first: counts[0], business: counts[1], economy: counts[2] }, error: err?.message || 'Sheet sync failed' };
  }
}


async function syncSalesDetailsFromTodaySy(isoDate) {
  if (isoDate !== todayIsoUtc()) return { skipped: true, reason: 'not today' };

  const cached = salesDetailsSheetSyncCache.get(isoDate);
  if (cached && Date.now() - cached.syncedAt < SALES_DETAILS_SYNC_RETRY_MS) {
    return { ...cached, skipped: true, reason: cached.reason || 'recently synced' };
  }

  try {
    const result = await syncSalesDetailsFromSourceSheet(isoDate, isoDate);
    const synced = { ...result, skipped: false, syncedAt: Date.now() };
    salesDetailsSheetSyncCache.set(isoDate, synced);
    return synced;
  } catch (err) {
    return { skipped: true, error: err?.message || 'Sales details sync failed' };
  }
}

function reportPassengerName(row) {
  return row?.name || row?.passengerName || row?.paxName || row?.passenger || '';
}

function extractInadRowsFromSy(syInfo, isoDate) {
  const byBn = new Map([...(syInfo?.seatMapRecords || []), ...(syInfo?.bnAudit || [])]
    .map((row) => [String(row.bn || '').padStart(3, '0'), row.passengerRecord || row]));
  const seen = new Set();
  return [...byBn.entries()].flatMap(([bn, row]) => {
    const services = [
      ...(Array.isArray(row.specialServices) ? row.specialServices : []),
      ...(Array.isArray(row.passengerRecord?.specialServices) ? row.passengerRecord.specialServices : [])
    ].map((code) => String(code || '').toUpperCase());
    if (!services.includes('INAD')) return [];
    const out = {
      date: isoDate,
      flightNo: syInfo.flightNo || '',
      flightDate: syInfo.flightDate || '',
      passenger: reportPassengerName(row),
      bn,
      seat: row.seat || row.passengerRecord?.seat || '',
      ticketNumber: row.ticketNumber || row.ticketNo || row.passengerRecord?.ticketNumber || row.passengerRecord?.ticketNo || '',
      service: 'INAD'
    };
    out.key = `inad|${out.date}|${out.flightNo}|${out.flightDate}|${out.passenger}|${out.bn}|${out.seat}|${out.ticketNumber}|${out.service}`.toUpperCase();
    if (seen.has(out.key)) return [];
    seen.add(out.key);
    return [out];
  });
}

function extractWheelchairRowsFromSy(syInfo, isoDate) {
  const byBn = new Map([...(syInfo?.seatMapRecords || []), ...(syInfo?.bnAudit || [])]
    .map((row) => [String(row.bn || '').padStart(3, '0'), row.passengerRecord || row]));
  return (syInfo?.wchList || []).map((row) => {
    const merged = { ...(byBn.get(String(row.bn || '').padStart(3, '0')) || {}), ...row };
    const wheelchairType = Array.isArray(merged.codes)
      ? merged.codes.join('/')
      : (Array.isArray(merged.specialServices) ? merged.specialServices.filter((code) => /^WCH/i.test(code)).join('/') : (merged.code || merged.wheelchairType || 'WCH'));
    const out = {
      date: isoDate,
      flightNo: syInfo.flightNo || '',
      flightDate: syInfo.flightDate || '',
      passenger: reportPassengerName(merged),
      bn: merged.bn || '',
      seat: merged.seat || '',
      wheelchairType: wheelchairType || 'WCH'
    };
    out.key = `wheelchair|${out.date}|${out.flightNo}|${out.flightDate}|${out.passenger}|${out.bn}|${out.seat}|${out.wheelchairType}`.toUpperCase();
    return out;
  });
}


function compactReportValue(value) {
  if (Array.isArray(value)) return value.filter(Boolean).join(', ');
  return String(value || '').trim();
}

function psmMsgRowsFromSyInfo(syInfo) {
  if (!syInfo?.flightNo || !syInfo?.flightDate) return [];
  return (syInfo.psmList || []).map((row) => {
    const lines = (Array.isArray(row.psmLines) ? row.psmLines : [row.text || row.raw || row.message])
      .filter(Boolean)
      .map((line) => String(line || '').trim())
      .filter((line) => /^\s*(?:PSM|MSG)(?:\b|-)/i.test(line));
    const detail = String(row.detail || '').trim() || lines.join('\n');
    return {
      flightDate: syInfo.flightDate,
      flightNo: syInfo.flightNo,
      passenger: reportPassengerName(row),
      bn: String(row.bn || '').padStart(3, '0'),
      seat: String(row.seat || '').toUpperCase(),
      bags: compactReportValue(row.bagtags || row.bagTags || row.bags),
      type: row.type || (lines.some((line) => /^\s*MSG/i.test(line)) ? 'MSG' : 'PSM'),
      detail
    };
  }).filter((row) => row.passenger && row.detail);
}

async function syncPsmMsgRowsFromSyInfo(syInfo) {
  const rows = psmMsgRowsFromSyInfo(syInfo);
  if (!rows.length) return { appended: 0, found: 0 };
  const result = await appendPsmMsgReportRows(rows);
  return { ...result, found: rows.length };
}

async function syncServiceReportRowsFromSyInfo(syInfo, isoDate) {
  const rows = extractInadRowsFromSy(syInfo, isoDate);
  return {inad:await appendStoredReportRows('inad', isoDate, rows)};
}


async function syncTodayPsmMsgReportRows() {
  const log = await getLatestFlightLog();
  if (!log) return { appended: 0, found: 0 };
  const syInfo = findSYInfo(log, null, { preferredFlightNo: 'MU586' });
  if (!syInfo) return { appended: 0, found: 0 };
  return syncPsmMsgRowsFromSyInfo(syInfo);
}

async function syncVipRowsFromLog(log, isoDate) {
  const rows = extractVipPassengersFromLog(log, isoDate || todayIsoUtc());
  if (!rows.length) return { appended: 0, found: 0 };
  const result = await appendVipReportRows(rows);
  return { ...result, found: rows.length };
}

async function syncVipRowsForIsoDate(isoDate) {
  const log = await getLogForIsoDate(isoDate);
  if (!log) return { appended: 0, found: 0 };
  return syncVipRowsFromLog(log, isoDate);
}

async function syncTodayVipReportRows() {
  return syncVipRowsForIsoDate(todayIsoUtc());
}

async function scanVipReportRows(isoDate) {
  const log = await getLogForIsoDate(isoDate);
  if (!log) return [];
  return extractVipPassengersFromLog(log, isoDate).map((row) => ({
    ...row,
    key: `vip|${row.date}|${row.flightNo}|${row.flightDate}|${row.passenger}`.toUpperCase()
  }));
}

async function scanSyServiceReportRows(type, isoDate) {
  const log = await getLogForIsoDate(isoDate);
  if (!log) return [];
  const syDate = isoDateToSyDate(isoDate);
  if (!syDate) return [];
  const syInfo = findSYInfo(log, syDate, { preferredFlightNo: 'MU586' });
  if (!syInfo) return [];
  return type === 'inad' ? extractInadRowsFromSy(syInfo, isoDate) : extractWheelchairRowsFromSy(syInfo, isoDate);
}

async function loadStoredReportRows(type, isoDate, options = {}) {
  const normalizedType = String(type || '').toLowerCase();
  const stored = await getStoredReportRows(normalizedType, isoDate);
  if (normalizedType === 'vip') return { rows: stored.rows, source: 'sqlite', scanned: true };
  if (stored.scanned && !options.forceRefresh) return { rows: stored.rows, source: 'sqlite', scanned: true };
  const rows = await scanSyServiceReportRows(normalizedType, isoDate);
  await appendStoredReportRows(normalizedType, isoDate, rows);
  const refreshed = await getStoredReportRows(normalizedType, isoDate);
  return { rows: refreshed.rows.length ? refreshed.rows : rows, source: 'scan', scanned: true };
}


async function refreshLocalPreflightChecks(syInfo) { for(const step of syInfo.crewApis?.steps||[]){if(['gdCheck','nextDayInfo'].includes(step.key))Object.assign(step,{complete:false,searched:false,source:'local-client',reason:'No data on the server yet. Check it in MUFC Desktop.'});} }



const deferredSyRefreshes = new Map();

async function refreshDeferredSyData(syInfo, log, isoDate) {
  const key = preflightCacheKey(syInfo, isoDate, 'deferredSyData');
  if (deferredSyRefreshes.has(key)) return deferredSyRefreshes.get(key);

  const work = (async () => {
    try {
      const completedFsc=flightModules.get(syInfo.flightNo,isoDate).fsc;
      syInfo.fscRateSheetSync = completedFsc?.complete?{...completedFsc.sync,cached:true}:await syncFscRateFromTodaySyLog(log, isoDate);
      flightModules.remember(syInfo,isoDate);
    } catch (err) {
      console.warn('FSC exchange rate sheet sync skipped:', err?.message || err);
      syInfo.fscRateSheetSync = { skipped: true, error: err?.message || 'Sheet sync failed' };
    }

    try {
      syInfo.bookingSheetSync = await syncSyBookingFromTodaySy(syInfo, isoDate);
    } catch (err) {
      console.warn('SY booking sheet sync skipped:', err?.message || err);
      syInfo.bookingSheetSync = { skipped: true, error: err?.message || 'Sheet sync failed' };
    }

    try {
      syInfo.psmMsgSheetSync = await syncPsmMsgRowsFromSyInfo(syInfo);
    } catch (err) {
      console.warn('PSM/MSG report sheet sync skipped:', err?.message || err);
      syInfo.psmMsgSheetSync = { appended: 0, found: (syInfo.psmList || []).length, error: err?.message || 'Sheet sync failed' };
    }

    try {
      syInfo.serviceSheetSync = await syncServiceReportRowsFromSyInfo(syInfo, isoDate || todayIsoUtc());
    } catch (err) {
      console.warn('INAD/WCH report sheet sync skipped:', err?.message || err);
      syInfo.serviceSheetSync = { error: err?.message || 'Sheet sync failed' };
    }

    try {
      syInfo.vipSheetSync = await syncVipRowsFromLog(log, isoDate || todayIsoUtc());
    } catch (err) {
      console.warn('VIP report sheet sync skipped:', err?.message || err);
      syInfo.vipSheetSync = { appended: 0, found: 0, error: err?.message || 'Sheet sync failed' };
    }

    await refreshLocalPreflightChecks(syInfo, isoDate);
  })().finally(() => {
    deferredSyRefreshes.delete(key);
  });

  deferredSyRefreshes.set(key, work);
  return work;
}

async function syncTodayReportSheets() {
  try {await syncSalesDetailsFromTodaySy(todayIsoUtc());}catch(err){console.warn('Sales source sync failed:',err.message);}
  for (const type of ['inad']) {
    try {
      await loadStoredReportRows(type, todayIsoUtc(), { forceRefresh: true });
      await pruneStoredReportRows(type);
    } catch (err) {
      console.warn(`${type} report sheet sync skipped:`, err?.message || err);
    }
  }
  try {
    await syncTodayPsmMsgReportRows();
  } catch (err) {
    console.warn('PSM/MSG report sheet sync skipped:', err?.message || err);
  }
  try {
    await syncTodayVipReportRows();
  } catch (err) {
    console.warn('VIP report sheet sync skipped:', err?.message || err);
  }
}

async function resolveAuthContextFromRequest(req) {
  return { permissions: { ...DEFAULT_PERMISSIONS }, uid: null, claims: {} };
}

function applyPermissionFilter(pax, permissions, info240) {
  const filtered = {
    ...pax,
    permissions
  };

  filtered.info240 = info240;

  return filtered;
}

function findPassengerByFFFromRecord(log, query) {
  const ff = query.replace(/\s+/g, '').toUpperCase();
  const sections =
    splitLogicalSections(log).map(section => section.content);

  for (const section of sections) {

    const ffMatch =
      section.match(/FF\/([A-Z0-9]+)\s+(\d+)\/([A-Z])/i);

    if (!ffMatch) continue;

    const currentFF =
      `${ffMatch[1]}${ffMatch[2]}`
        .replace(/\s+/g, '')
        .toUpperCase();

    if (currentFF !== ff) continue;

    const paxMatch =
      section.match(/\n\s*\d+\.\s+\d?([A-Z\/]+\+?)\s+(?:N\d\s+)?(?:BN(\d{1,3}))?\s*(\d+[A-Z])?/i);

    const prMatch =
      section.match(/PR:\s*([A-Z0-9]+)\/(\d{2}[A-Z]{3}\d{2})/i);

    return {
      bn: (paxMatch?.[2] || '---').padStart(3, '0'),
      name: (paxMatch?.[1] || 'UNKNOWN').replace(/\+$/, ''),
      seat: paxMatch?.[3] || '---',
      cabin: /^\d+/.test(paxMatch?.[3] || '') ? 'Economy' : 'Economy',
      flight: prMatch?.[1] || '',
      flightDate: (prMatch?.[2] || '').substring(0, 5),
      ffCarrier: ffMatch[1],
      ffNumber: ffMatch[2],
      ffTier: ffMatch[3],
      lounge: {
        eligible: true,
        guest: ffMatch[3] === 'V'
      }
    };
  }

  return null;
}



function extractSeatAfterBnText(text) {
  return (String(text || '').match(/\bBN\s*\d{1,3}\b\s+\*?(\d{1,3}[A-Z])\b/i)?.[1] || '').toUpperCase();
}

function findPassengerFromPRRecord(log, mode, query) {
  const normalized = String(query || '').trim().toUpperCase();
  const normalizedBN = normalized.replace(/^0+/, '') || '0';

  const sections =
    splitLogicalSections(log).map(section => section.content);

  const targetSection = sections.find(section => {
    const prLine = section.split(/\r?\n/).find(line => line.includes('PR:')) || '';

    if (mode === 'BN') {
      return new RegExp(`,BN0*${normalizedBN}\\b`, 'i').test(prLine);
    }

    if (mode === 'SEAT') {
      return new RegExp(`\\b${normalized}\\b`, 'i').test(section);
    }

    return section.toUpperCase().includes(normalized);
  });

  if (!targetSection) return null;

  const bnMatch = targetSection.match(/\bBN(\d{1,3})\b/i);
  const passengerLine = targetSection.split(/\r?\n/).find(line => /^\s*\d+\.\s*/.test(line)) || '';
  const paxMatch =
    passengerLine.match(/^\s*\d+\.\s+\d?([A-Z\/]+\+?)/i) ||
    targetSection.match(/\d+\.\s+\d?([A-Z\/]+\+?)/i);
  const seatFromRecord =
    extractSeatAfterBnText(passengerLine) ||
    (targetSection.match(/\bSN\s*(\d{1,3}[A-Z])\b/i)?.[1] || '').toUpperCase();
  const prMatch = targetSection.match(/PR:\s*([A-Z0-9]+)\/(\d{2}[A-Z]{3}\d{2})/i);

  return {
    bn: (bnMatch?.[1] || '---').padStart(3, '0'),
    name: (paxMatch?.[1] || 'UNKNOWN').replace(/\+$/, ''),
    seat: seatFromRecord || '---',
    cabin: 'Economy',
    flight: prMatch?.[1] || '',
    flightDate: (prMatch?.[2] || '').substring(0, 5),
    lounge: { eligible: false, guest: false }
  };
}

function findPDPassengerByFFFromLog(log, query) {
  const ff =
    query.replace(/\s+/g, '').toUpperCase();

  const sections =
    log.split(/\d{4}\s+\w+\s+\d{2},.*?\d{2}:\d{2}:\d{2}/g);

  for (const section of sections) {
    if (!section.includes('PD:')) continue;

    const rows =
      section.split(/\r?\n/);

    for (let i = 0; i < rows.length; i++) {
      const line = rows[i];
      const m =
        line.match(/FF\/([A-Z0-9]+)\s+(\d+)\/([A-Z])/i);

      if (!m) continue;

      const current =
        `${m[1]}${m[2]}`
          .replace(/\s+/g, '')
          .toUpperCase();

      if (current !== ff) continue;

      let name = 'PD MEMBER';
      let bn = '---';
      let seat = '---';

      for (let j = i - 1; j >= 0; j--) {
        const pax =
          rows[j].match(/\s*\d+\.\s+\d?([A-Z\/]+\+?)\s+(?:\S+\s+)?(?:BN(\d{1,3}))?\s*(\d+[A-Z])?/i);

        if (pax) {
          name = pax[1]?.replace(/\+$/, '') || name;
          if (pax[2]) bn = pax[2].padStart(3, '0');
          if (pax[3]) seat = pax[3];
          break;
        }
      }

      const flightMatch =
        section.match(/PD:\s*([A-Z0-9]+)\/(\d{2}[A-Z]{3}\d{2})/i);

      return {
        name,
        bn,
        seat,
        cabin: 'Elite',
        flight: flightMatch?.[1] || '',
        flightDate: (flightMatch?.[2] || '').substring(0, 5),
        ffCarrier: m[1],
        ffNumber: m[2],
        ffTier: m[3],
        membershipStatus: m[3] === 'V' ? 'Platinum' : m[3] === 'G' ? 'Gold' : m[3] === 'S' ? 'Silver' : '',
        lounge: {
          eligible: true,
          guest: m[3] === 'V'
        }
      };
    }
  }

  return null;
}

// ===============================
// Express
// ===============================
const app =
  express();
const desktopProtection = require('./desktopProtection');
app.use(desktopProtection.staticGuard);
app.use(require('./employeeDataProtection').middleware);
app.use(require('./reviewAccount').middleware);
app.use(require('./has/static').router());

const allowedOrigins = [
  "https://china-eastern.web.app",
  "https://china-eastern.firebaseapp.com",
  "https://www.mufcapp.net",
  "https://mufcapp.net"
];

app.use((req, res, next) => {
  const origin = req.headers.origin;

  if (allowedOrigins.includes(origin)) {
    res.setHeader("Access-Control-Allow-Origin", origin);
  }

  res.setHeader("Vary", "Origin");
  res.setHeader("Access-Control-Allow-Methods", "GET,POST,OPTIONS");
  res.setHeader("Access-Control-Allow-Headers", "Content-Type, Authorization, X-Workspace-Account");

  if (req.method === "OPTIONS") {
    return res.sendStatus(204);
  }

  next();
});

const JSON_BODY_LIMIT = process.env.JSON_BODY_LIMIT || '60mb';
app.use('/flight-day-sync', express.json({limit:'1100kb',verify:desktopProtection.captureBody}));
// Desktop Notes notebooks carry pasted screenshots (up to 500 MB per notebook).
app.use('/notes-book', express.json({limit:'500mb',verify:desktopProtection.captureBody}));
app.use('/has-pbb-api', express.json({limit:'2mb',verify:desktopProtection.captureBody}));
app.use('/profile-api', express.json({limit:'3mb'}));
app.use('/staff-schedule-api', express.json({limit:'1mb'}));
app.use('/briefing-api/express', express.json({limit:'512kb'}));
app.use('/briefing-api', express.json({limit:'64kb'}));
require('./workspaceRoutes').registerWorkspaceRoutes(app);
app.get(['/briefing.html','/briefing.css','/briefing.js'],(req,res)=>{res.set('Cache-Control','no-store').sendFile(path.join(__dirname,'public','public',path.basename(req.path)));});
app.get(['/schedule.html','/schedule.css','/schedule-requests.css','/schedule-requests.js','/schedule-live.js','/schedule-grid-layout.css','/schedule.js','/schedule-summary.js','/schedule-grid.js'],(req,res)=>{res.set('Cache-Control','no-store').sendFile(path.join(__dirname,'public','public',path.basename(req.path)));});
app.use('/read-sign-api', express.json({limit:'15mb'}));
app.use('/feedback-api', express.json({limit:'24kb'}));
// Attachments travel as base64: 90 MB of files (30 MB each) is about 120 MB of JSON.
app.use(['/contact-form-submissions', '/transit-240'], express.json({limit:'130mb'}));
// Refuse photos: six of 20 MB are about 160 MB of JSON. Nginx needs client_max_body_size 170m on both.
app.use(['/refuse-submissions', '/refuse-report/photos'], express.json({limit:'170mb',verify:desktopProtection.captureBody}));
// Case attachments: six of 10 MB are about 80 MB of JSON. Nginx needs client_max_body_size 90m.
app.use('/case-submissions', express.json({limit:'90mb'}));
const largeAttachments = require('./largeAttachments').createLargeAttachments();
largeAttachments.mount(app);

const visaStore = new (require('./visaStore').VisaStore)(process.env.VISA_DB_PATH);
require('./visaRuntime').setVisaStore(visaStore);
const visaMonitor = new (require('./visaMonitor').VisaMonitor)(visaStore, {
  onChange: event => console.warn('Visa policy needs review:', JSON.stringify(event))
});

app.use(
  express.json({ limit: JSON_BODY_LIMIT, verify:desktopProtection.captureBody })
);
app.use(desktopProtection.createApiGuard());
app.get('/desktop-access',(req,res)=>res.json({approved:true,uid:req.desktopUser.uid}));
require('./notesBook').mountNotesBook(app);
require('./notesBook').mountBroadcastBook(app);
require('./visaRoutes').mountVisaRoutes(app, visaStore, visaMonitor);

// Publish lightweight invalidations instead of making every open dashboard
// poll Sheets. Storage caches coalesce the reads that arrive after an update.
const cbsStreamClients = new Set();
function writeDashboardEvent(res, event, data) { res.write(`event: ${event}\ndata: ${JSON.stringify(data)}\n\n`); }
function broadcastCbsRefresh(pathname) {
  for (const client of cbsStreamClients) writeDashboardEvent(client, 'refresh', { path:pathname, at:new Date().toISOString() });
}
app.use((req, res, next) => {
  const changesCbsData = (req.path.startsWith('/cbs-') && req.path !== '/cbs-record-sync')
    || req.path.startsWith('/wrong-baggage-submissions/');
  if (req.method !== 'GET' && changesCbsData) {
    res.on('finish', () => { if (res.statusCode >= 200 && res.statusCode < 300) broadcastCbsRefresh(req.path); });
  }
  next();
});
// Sending the unload notice changes no CBS row, so it is part of the revision here: every open
// LBS page then reads the Bag Room list again and hides the button.
function withUnloadNoticeState(revision, modules, isoDate = todayIsoUtc()) {
  if (!bagRoomUnloadAlertCompleted.has(isoDate)) return { revision, modules };
  const mark = `-notice-${isoDate}`;
  return { revision:revision + mark, modules:modules && { ...modules, 'bag-room:open':`${modules['bag-room:open'] ?? ''}${mark}` } };
}
app.get('/cbs-revision', async (req,res) => {
  res.set('Cache-Control','no-store');
  try {const storage=require('./cbsStorage');if(!storage.enabled())return res.status(503).json({error:'CBS SQLite migration is pending.'});storage.local().assertReady(storage.book);const caseCounts=await getCbsCaseCounts();return res.json({...withUnloadNoticeState(String(storage.local().revision()),storage.revisions()),summary:{...storage.summary(),caseCounts}});}
  catch(error){return res.status(503).json({error:error.message});}
});
app.get('/cbs-live-stream', (req, res) => {
  res.setHeader('Content-Type', 'text/event-stream');
  res.setHeader('Cache-Control', 'no-cache, no-transform');
  res.setHeader('Connection', 'keep-alive');
  res.setHeader('X-Accel-Buffering', 'no');
  res.flushHeaders?.();
  cbsStreamClients.add(res);
  writeDashboardEvent(res, 'connected', { at:new Date().toISOString() });
  const keepAlive = setInterval(() => res.write(': keep-alive\n\n'), 15000);
  keepAlive.unref?.();
  req.on('close', () => { clearInterval(keepAlive); cbsStreamClients.delete(res); });
});

// The home page used to run the full SY search every 15 seconds in every open
// browser.  Keep the stream payload deliberately small: a completed SY read
// publishes an invalidation only when its result changed, and connected pages
// then silently reconcile their own authenticated view.
const syStreamClients = new Set();
const syStreamSignatures = new Map();
function publishSyRefresh(query, payload) {
  const normalizedQuery = String(query || 'SY').trim().replace(/\s+/g, ' ').toUpperCase();
  const signature = JSON.stringify(payload);
  if (syStreamSignatures.get(normalizedQuery) === signature) return;
  syStreamSignatures.set(normalizedQuery, signature);
  for (const client of syStreamClients) {
    writeDashboardEvent(client, 'refresh', { query:normalizedQuery, at:new Date().toISOString() });
  }
}
app.get('/sy-live-stream', (req, res) => {
  res.setHeader('Content-Type', 'text/event-stream');
  res.setHeader('Cache-Control', 'no-cache, no-transform');
  res.setHeader('Connection', 'keep-alive');
  res.setHeader('X-Accel-Buffering', 'no');
  res.flushHeaders?.();
  syStreamClients.add(res);
  writeDashboardEvent(res, 'connected', { at:new Date().toISOString() });
  const keepAlive = setInterval(() => res.write(': keep-alive\n\n'), 15000);
  keepAlive.unref?.();
  req.on('close', () => { clearInterval(keepAlive); syStreamClients.delete(res); });
});

const telexDb = require('./db');
telexDb.exec(`CREATE TABLE IF NOT EXISTS flight_telex_checks (
  flight TEXT NOT NULL, date TEXT NOT NULL, service TEXT NOT NULL,
  checked_by TEXT NOT NULL, checked_at TEXT NOT NULL,
  PRIMARY KEY (flight, date, service)
)`);
const telexCodes = new Set(['VIP', 'INAD', 'INCP', 'WCHR', 'WCHC', 'AVIH', 'PTEC', 'UM', 'RUSH BAG']);
const readTelex = telexDb.prepare('SELECT service FROM flight_telex_checks WHERE flight = ? AND date = ?');
const markTelex = telexDb.prepare('INSERT OR IGNORE INTO flight_telex_checks VALUES (?, ?, ?, ?, ?)');
const clearTelex = telexDb.prepare('DELETE FROM flight_telex_checks WHERE flight = ? AND date = ? AND service = ?');

async function flightTelex(req, res) {
  res.set('Cache-Control', 'no-store');
  let user;
  try {
    user = await require('./has/server/pbbAuth').authenticate(req);
  } catch {
    return res.status(401).json({ error: 'Sign in required.' });
  }
  const { flightNo, flightDate, service, sent } = req.method === 'POST' ? (req.body || {}) : req.query;
  const flight = normalizeSupportedFlight(flightNo);
  if (!flight || flightDate !== operationalDate()) return res.status(400).json({ error: 'Choose today’s flight.' });
  try {
    if (req.method === 'POST') {
      if (!telexCodes.has(service) || typeof sent !== 'boolean' || (service === 'RUSH BAG' && flight !== 'MU586')) {
        return res.status(400).json({ error: 'Invalid Telex checklist item.' });
      }
      const result = sent ? markTelex.run(flight, flightDate, service, user.uid, new Date().toISOString())
        : clearTelex.run(flight, flightDate, service);
      if (result.changes) {
        for (const client of syStreamClients) writeDashboardEvent(client, 'telex', { flightNo: flight, flightDate });
      }
    }
    return res.json({ checked: readTelex.all(flight, flightDate).map(row => row.service) });
  } catch (error) {
    console.error('Telex checklist update failed:', error);
    return res.status(500).json({ error: 'Unable to load the shared Telex checklist.' });
  }
}
app.get('/flight-telex', flightTelex);
app.post('/flight-telex', flightTelex);

// Keep AHL/DPR and passenger forms current when their shared theme changes.
app.use(['/pir-form.html', '/contact-form.html', '/cbs-form.html'], (req, res, next) => {
  res.setHeader('Cache-Control', 'no-store');
  next();
});

app.use(
  express.static('public')
);

app.use('/assets/feedback', express.static(path.join(__dirname,'public','public','assets','feedback')));
app.get(['/feedback.html','/feedback.css','/feedback-client.js'],(req,res)=>{res.set('Cache-Control','no-store').sendFile(path.join(__dirname,'public','public',path.basename(req.path)));});
app.use('/assets/pbb', express.static(path.join(__dirname,"has","public","assets","pbb")));
app.use('/assets/attendance', express.static(path.join(__dirname,"has","public","assets","attendance")));
app.get(['/attendance-calendar.js','/read-sign.html','/read-sign.css','/read-sign.js','/people-api.js','/profile-modules.js','/attendance.html','/attendance-history.js','/portal-cards.css','/info.html','/info.js','/uniform-notifications.js','/uniform.html','/uniform.css','/uniform-client.js','/uniform-api.js','/uniform-workflow.js','/profile.html','/profile.css','/profile.js','/employee-profile-api.js','/employee-phone.js','/flight-account.js','/dashboard-profile.js','/auth-confirm.css'],(req,res)=>{res.setHeader('Cache-Control','no-store');res.sendFile(path.join(__dirname,'public','public',path.basename(req.path)));});
app.get('/assets/mission-earth.png',(req,res)=>res.sendFile(path.join(__dirname,'public','public','assets','mission-earth.png')));
app.get('/assets/boarding-aurora-c.png',(req,res)=>res.sendFile(path.join(__dirname,'public','public','assets','boarding-aurora-c.png')));
app.get(['/has-form.html','/has-report.css','/has-report-access.js','/attendance-request.html','/request.html','/request.css','/request.js','/pbb.css','/pbb-light.css','/pbb-data.js','/pbb-signals.js','/flights.css','/flight-briefing.js','/flight-session.js','/service-common.js','/admin.html','/employees-client.js'], (req,res)=>{res.setHeader('Cache-Control','no-store');res.sendFile(path.join(__dirname,'public','public',path.basename(req.path)));});

app.get('/attachment-drop.js', (req, res) => {
  res.sendFile(path.join(__dirname, 'public', 'public', 'attachment-drop.js'));
});

app.get(['/scan.html', '/scan'], (req, res) => {
  res.setHeader('Cache-Control', 'no-store');
  res.sendFile(path.join(__dirname, 'public', 'public', 'scan.html'));
});

app.get(['/scan2.html', '/scan2'], (req, res) => {
  res.setHeader('Cache-Control', 'no-store');
  res.sendFile(path.join(__dirname, 'public', 'public', 'scan2.html'));
});

app.get(['/m-board.html', '/m-board'], (req, res) => {
  res.setHeader('Cache-Control', 'no-store');
  res.sendFile(path.join(__dirname, 'public', 'public', 'm-board.html'));
});

app.get(['/scan2.html', '/scan2'], (req, res) => {
  res.sendFile(path.join(__dirname, 'public', 'public', 'scan2.html'));
});

app.get(['/m-board2.html', '/m-board2'], (req, res) => {
  res.sendFile(path.join(__dirname, 'public', 'public', 'm-board2.html'));
});

app.get(['/240.html', '/240'], (req, res) => {
  res.sendFile(path.join(__dirname, 'public', 'public', '240.html'));
});

app.get(['/contact-form.html', '/contact-form'], (req, res) => {
  res.sendFile(path.join(__dirname, 'public', 'public', 'contact-form.html'));
});

const REVIEW_STORE_PATH = path.join(__dirname, 'securityReviews.json');
const WARNING_ACK_STORE_PATH = path.join(__dirname, 'warningAcknowledgements.json');
const NOTES_STORE_PATH = path.join(__dirname, 'notesStore.json');
const REVIEW_RETENTION_MS = 365 * 24 * 60 * 60 * 1000;

function reviewCutoffIso() {
  return new Date(Date.now() - REVIEW_RETENTION_MS).toISOString();
}

function reviewFlightKey(flightNo, flightDate) {
  return `${String(flightNo || '').trim().toUpperCase()}/${String(flightDate || '').trim().toUpperCase()}`;
}

async function readReviewStore() {
  try {
    const raw = await fs.readFile(REVIEW_STORE_PATH, 'utf8');
    const parsed = JSON.parse(raw);
    return parsed && typeof parsed === 'object' ? parsed : { reviews: {} };
  } catch (err) {
    if (err?.code === 'ENOENT') return { reviews: {} };
    throw err;
  }
}

async function writeReviewStore(store) {
  await fs.writeFile(REVIEW_STORE_PATH, `${JSON.stringify(store, null, 2)}\n`);
}

function pruneReviewStore(store) {
  const cutoff = reviewCutoffIso();
  const reviews = store.reviews && typeof store.reviews === 'object' ? store.reviews : {};
  Object.entries(reviews).forEach(([flightKey, rows]) => {
    if (!rows || typeof rows !== 'object') {
      delete reviews[flightKey];
      return;
    }
    Object.entries(rows).forEach(([bn, review]) => {
      if (!review?.updatedAt || review.updatedAt < cutoff) delete rows[bn];
    });
    if (!Object.keys(rows).length) delete reviews[flightKey];
  });
  store.reviews = reviews;
  return store;
}



async function readNotesStore() {
  return readNotesDriveStore();
}

async function writeNotesStore(store) {
  await writeNotesDriveStore(store);
}

function sanitizeNoteText(value, max = 20000) {
  return String(value || '').replace(/[\u0000-\u0008\u000B\u000C\u000E-\u001F\u007F]/g, '').slice(0, max);
}

function sanitizeNote(note) {
  const now = new Date().toISOString();
  const id = sanitizeNoteText(note?.id || `${Date.now()}-${Math.random().toString(36).slice(2)}`, 120) || `${Date.now()}`;
  return {
    id,
    section: sanitizeNoteText(note?.section || 'General', 120).trim() || 'General',
    title: sanitizeNoteText(note?.title || 'Untitled', 200).trim() || 'Untitled',
    content: sanitizeNoteText(note?.content || '', 20000),
    updatedAt: sanitizeNoteText(note?.updatedAt || now, 60) || now
  };
}

function sanitizeNotesList(notes) {
  const seen = new Set();
  return (Array.isArray(notes) ? notes : [])
    .map(sanitizeNote)
    .filter((note) => {
      if (seen.has(note.id)) return false;
      seen.add(note.id);
      return true;
    })
    .slice(0, 1000);
}

function requestEditorEmail(req) {
  return String(req.body?.editorEmail || req.headers['x-editor-email'] || '').trim().toLowerCase();
}

async function readWarningAckStore() {
  try {
    const raw = await fs.readFile(WARNING_ACK_STORE_PATH, 'utf8');
    const parsed = JSON.parse(raw);
    return parsed && typeof parsed === 'object' ? parsed : { acknowledgements: {} };
  } catch (err) {
    if (err?.code === 'ENOENT') return { acknowledgements: {} };
    throw err;
  }
}

async function writeWarningAckStore(store) {
  await fs.writeFile(WARNING_ACK_STORE_PATH, `${JSON.stringify(store, null, 2)}\n`);
}

function pruneWarningAckStore(store) {
  const cutoff = reviewCutoffIso();
  const acknowledgements = store.acknowledgements && typeof store.acknowledgements === 'object' ? store.acknowledgements : {};
  Object.entries(acknowledgements).forEach(([flightKey, rows]) => {
    if (!rows || typeof rows !== 'object') {
      delete acknowledgements[flightKey];
      return;
    }
    Object.entries(rows).forEach(([warningKey, ackList]) => {
      if (!Array.isArray(ackList)) {
        delete rows[warningKey];
        return;
      }
      rows[warningKey] = ackList.filter((ack) => ack?.at && ack.at >= cutoff && ack.by);
      if (!rows[warningKey].length) delete rows[warningKey];
    });
    if (!Object.keys(rows).length) delete acknowledgements[flightKey];
  });
  store.acknowledgements = acknowledgements;
  return store;
}

function sanitizeWarningKey(value) {
  return String(value || '').replace(/[\u0000-\u001F\u007F]/g, ' ').trim().slice(0, 500).toUpperCase();
}

function sanitizeReviewStatus(value) {
  const normalized = String(value || '').trim().toLowerCase();
  return ['pass', 'fail'].includes(normalized) ? normalized : '';
}

function sanitizeReviewComment(value) {
  return String(value || '').replace(/[\u0000-\u001F\u007F]/g, ' ').trim().slice(0, 500);
}

function sanitizeReviewer(value) {
  return String(value || '').replace(/[\u0000-\u001F\u007F]/g, ' ').trim().slice(0, 120);
}


const ALLOWED_ORIGINS = [
  'https://china-eastern.web.app',
  'https://china-eastern.firebaseapp.com',
  'https://mufcapp.net',
  'https://www.mufcapp.net',
  'https://api.mufcapp.net',
  process.env.WEB_ORIGIN
].filter(Boolean);

app.use((req, res, next) => {
  const origin = req.headers.origin;

  if (origin && ALLOWED_ORIGINS.includes(origin)) {
    res.setHeader('Access-Control-Allow-Origin', origin);
    res.setHeader('Vary', 'Origin');
  }

  res.setHeader('Access-Control-Allow-Methods', 'GET,POST,OPTIONS');
  res.setHeader('Access-Control-Allow-Headers', 'Content-Type, Authorization, X-Workspace-Account');

  if (req.method === 'OPTIONS') {
    return res.sendStatus(204);
  }

  next();
});

// ===============================
// Discord Client
// ===============================
const client =
  new Client({

    intents: [

      GatewayIntentBits.Guilds,

      GatewayIntentBits.GuildMessages,

      GatewayIntentBits.MessageContent
    ],

    // Drop cached Discord messages older than 30 minutes every hour so memory stays flat.
    sweepers: { messages: { interval: 3600, lifetime: 1800 } }
  });

// ===============================
// Jet Bridge checklist and restricted employee administration
const pbbService = require('./has/server/pbb').registerPbb(app, { client });
const ldmCpmMail = require('./ldmCpmMail');
const ldmCpmMailService = ldmCpmMail.createService({
  db: pbbService.store.db,
  getClient: require('./googleDrive').getNextDayInfoGmailClient,
  channel: () => client.channels.fetch(ldmCpmMail.CHANNEL_ID)
});
// Bag Room: the daily BCU email of LAXOPS, read into the app's BCU page.
const bcu = require('./bcu');
const bcuStore = bcu.createStore({ db: pbbService.store.db });
const bcuMail = bcu.createMailReader({ store: bcuStore, getClient: require('./googleDrive').getNextDayInfoGmailClient });
bcu.register(app, { store: bcuStore, reader: bcuMail, send: bcu.createSender({ store: bcuStore, channel: () => client.channels.fetch(bcu.CHANNEL_ID) }) });
const briefingAutoArchive = require('./briefingAutoArchive').createAutoArchive({db:pbbService.employees.db,briefing:pbbService.briefing,client,reserveDriveId:require('./googleDrive').reserveBriefingArchiveId,uploadDrive:require('./googleDrive').uploadBriefingArchive});
const cbsAutoReply = require('./cbsAutoReply').createService({ db:pbbService.store.db, getClient:require('./googleDrive').getNextDayInfoGmailClient });
require('./feedback').registerFeedback(app, { client, employees:pbbService.employees, db:pbbService.store.db });
require('./attendanceRequests').registerAttendance(app, { client, employees: pbbService.employees, profiles:pbbService.profiles, db: pbbService.store.db });
const etabAdvisory = require('./etabAdvisory');
const briefingEtabStore = require('./has/server/briefingEtab').createBriefingEtab({db:pbbService.employees.db});
const etabService = etabAdvisory.createAdvisoryService({
  onAdvisorySent: (advisory,metadata) => briefingEtabStore.accept(advisory,metadata),
  getClient: require('./googleDrive').getNextDayInfoGmailClient,
  getArrivalTeam: require('./etabSchedule').createArrivalTeamReader({employees:pbbService.employees}),
  channel: () => client.channels.fetch(process.env.ETAB_DISCORD_CHANNEL_ID || '1252026975720046655'),
  store: etabAdvisory.createStateStore(pbbService.store.db)
});

// FB Lookup
// ===============================
fbLookup(client);
const reconcileWchcAlerts = createWchcNotifier(client, {
  channelIds: (process.env.WCHC_DISCORD_CHANNEL_IDS || '1252031811970666618,1252032370920656907').split(',').map((id) => id.trim()).filter(Boolean),
  roleId: process.env.WCHC_DISCORD_ROLE_ID || '1252026975279906876'
});

async function refreshWchcAlerts() {
  const log = await getLatestFlightLog();
  if (!log) return;
  parseIncrementalLog(log);
  await reconcileWchcAlerts(passengers);
}

// ===============================
// Discord Login
// ===============================
client.login(
  process.env.DISCORD_TOKEN
);

client.once(

  'clientReady',

  () => {

    console.log(
      `Logged in as ${client.user.tag}`
    );
    // Explicit cutover switch prevents duplicate posts while the Apps Script is still active.
    if (process.env.ETAB_ADVISORY_ENABLED === 'true') etabService.start();
    ldmCpmMailService.start();
    bcuMail.start();
    refreshWchcAlerts().catch((err) => console.error('WCHC alert refresh failed:', err));
    setInterval(() => refreshWchcAlerts().catch((err) => console.error('WCHC alert refresh failed:', err)), 60 * 1000);
  }
);



app.get('/notes', async (req, res) => {
  try {
    const store = await readNotesStore();
    return res.json({ notes: sanitizeNotesList(store.notes) });
  } catch (err) {
    return res.status(500).json({ error: err?.message || 'Notes lookup failed' });
  }
});

app.post('/notes', async (req, res) => {
  try {
    if (!require('./has/server/serverOwners').isOwner(requestEditorEmail(req))) {
      return res.status(403).json({ error: 'Only a server owner can edit notes' });
    }
    const notes = sanitizeNotesList(req.body?.notes);
    const store = { notes, updatedAt: new Date().toISOString(), updatedBy: requestEditorEmail(req) };
    await writeNotesStore(store);
    return res.json({ ok: true, notes: store.notes, updatedAt: store.updatedAt });
  } catch (err) {
    return res.status(500).json({ error: err?.message || 'Notes save failed' });
  }
});

app.get('/security-reviews', async (req, res) => {
  try {
    const flightNo = String(req.query.flightNo || '').toUpperCase();
    const flightDate = String(req.query.flightDate || '').toUpperCase();
    if (!flightNo || !flightDate) return res.status(400).json({ error: 'Missing flightNo or flightDate' });
    const store = pruneReviewStore(await readReviewStore());
    await writeReviewStore(store);
    const key = reviewFlightKey(flightNo, flightDate);
    return res.json({ reviews: store.reviews[key] || {} });
  } catch (err) {
    return res.status(500).json({ error: err?.message || 'Security review lookup failed' });
  }
});

app.post('/security-reviews', async (req, res) => {
  try {
    const flightNo = String(req.body?.flightNo || '').toUpperCase();
    const flightDate = String(req.body?.flightDate || '').toUpperCase();
    const bn = String(req.body?.bn || '').replace(/\D/g, '').padStart(3, '0');
    const status = sanitizeReviewStatus(req.body?.status);
    const comment = sanitizeReviewComment(req.body?.comment);
    const reviewer = sanitizeReviewer(req.body?.reviewer);
    if (!flightNo || !flightDate || !/^\d{3}$/.test(bn) || !status) {
      return res.status(400).json({ error: 'Missing flightNo, flightDate, BN, or status' });
    }
    const store = pruneReviewStore(await readReviewStore());
    const key = reviewFlightKey(flightNo, flightDate);
    store.reviews[key] = store.reviews[key] || {};
    store.reviews[key][bn] = { status, comment, reviewer, updatedAt: new Date().toISOString() };
    await writeReviewStore(store);
    return res.json({ ok: true, review: store.reviews[key][bn] });
  } catch (err) {
    return res.status(500).json({ error: err?.message || 'Security review save failed' });
  }
});


app.get('/warning-acknowledgements', async (req, res) => {
  try {
    const flightNo = String(req.query.flightNo || '').toUpperCase();
    const flightDate = String(req.query.flightDate || '').toUpperCase();
    if (!flightNo || !flightDate) return res.status(400).json({ error: 'Missing flightNo or flightDate' });
    const store = pruneWarningAckStore(await readWarningAckStore());
    await writeWarningAckStore(store);
    const key = reviewFlightKey(flightNo, flightDate);
    return res.json({ acknowledgements: store.acknowledgements[key] || {} });
  } catch (err) {
    return res.status(500).json({ error: err?.message || 'Warning acknowledgement lookup failed' });
  }
});

app.post('/warning-acknowledgements', async (req, res) => {
  try {
    const flightNo = String(req.body?.flightNo || '').toUpperCase();
    const flightDate = String(req.body?.flightDate || '').toUpperCase();
    const warningKey = sanitizeWarningKey(req.body?.warningKey);
    const reviewer = sanitizeReviewer(req.body?.reviewer);
    if (!flightNo || !flightDate || !warningKey || !reviewer) {
      return res.status(400).json({ error: 'Missing flightNo, flightDate, warningKey, or reviewer' });
    }
    const store = pruneWarningAckStore(await readWarningAckStore());
    const key = reviewFlightKey(flightNo, flightDate);
    store.acknowledgements[key] = store.acknowledgements[key] || {};
    const existing = Array.isArray(store.acknowledgements[key][warningKey]) ? store.acknowledgements[key][warningKey] : [];
    const now = new Date().toISOString();
    const next = existing.filter((ack) => String(ack?.by || '').toLowerCase() !== reviewer.toLowerCase());
    next.push({ by: reviewer, at: now });
    store.acknowledgements[key][warningKey] = next;
    await writeWarningAckStore(store);
    return res.json({ ok: true, acknowledgements: store.acknowledgements[key][warningKey] });
  } catch (err) {
    return res.status(500).json({ error: err?.message || 'Warning acknowledgement save failed' });
  }
});

// ===============================
// Search API
// ===============================

app.use(['/spml-report','/wch-report','/miss-connection-report','/test-baggage-report'], (req,res)=>res.status(410).json({error:'This report has been removed.'}));
app.get('/stored-report', async (req, res) => {
  try {
    const type = String(req.query.type || '').trim().toLowerCase();
    const isoDate = String(req.query.date || '').trim();
    if (!['vip', 'inad'].includes(type)) return res.status(400).json({ error: 'Invalid report type' });
    if (!/^\d{4}-\d{2}-\d{2}$/.test(isoDate)) return res.status(400).json({ error: 'Missing or invalid date' });
    const result = await loadStoredReportRows(type, isoDate);
    return res.json(result);
  } catch (err) {
    console.error('Stored report error:', err);
    return res.status(500).json({ error: err?.message || 'Stored report lookup failed' });
  }
});

app.get('/spml-report', async (req, res) => {
  try {
    const from = String(req.query.from || '').trim();
    const to = String(req.query.to || from).trim();
    if (!/^\d{4}-\d{2}-\d{2}$/.test(from) || !/^\d{4}-\d{2}-\d{2}$/.test(to)) return res.status(400).json({ error:'Missing or invalid date range' });
    return res.json({ rows:await getSpmlReportRows(from, to), source:'googleSheet' });
  } catch (err) {
    return res.status(500).json({ error:err?.message || 'SPML report lookup failed' });
  }
});

app.get('/bagroom-report', async (req, res) => {
  try {
    const from = String(req.query.from || req.query.date || '').trim();
    const to = String(req.query.to || from).trim();
    const dateRe = /^\d{4}-\d{2}-\d{2}$/;
    if (!dateRe.test(from) || !dateRe.test(to)) return res.status(400).json({ error: 'Missing or invalid date range' });
    const fromDate = new Date(`${from}T00:00:00Z`);
    const toDate = new Date(`${to}T00:00:00Z`);
    if (Number.isNaN(fromDate.getTime()) || Number.isNaN(toDate.getTime()) || fromDate > toDate) {
      return res.status(400).json({ error: 'Invalid date range' });
    }
    const rows = [];
    for (const cursor = new Date(fromDate); cursor <= toDate; cursor.setUTCDate(cursor.getUTCDate() + 1)) {
      if (rows.length > 366) return res.status(400).json({ error: 'Date range is too large' });
      const isoDate = cursor.toISOString().slice(0, 10);
      const sheet = await getSyBagInfoByDate(isoDate);
      rows.push({ date: isoDate, bagSheet: sheet });
    }
    return res.json({ rows });
  } catch (err) {
    console.error('Bagroom report error:', err);
    return res.status(500).json({ error: err?.message || 'Bagroom report lookup failed' });
  }
});

function normalizeTestBagTag(value) {
  return String(value || '').trim().toUpperCase().replace(/\s+/g, '');
}

function isValidTestBagTag(value) {
  return /^[A-Z0-9]{2}\d{6}$/.test(normalizeTestBagTag(value));
}

function cleanBodyText(value, maxLength = 500) {
  return String(value || '').replace(/[\u0000-\u001F\u007F]/g, ' ').trim().slice(0, maxLength);
}


function sanitizeCbsText(value, maxLength = 1000) {
  return String(value || '').replace(/[\u0000-\u001F\u007F]/g, ' ').trim().slice(0, maxLength);
}

function isValidRushBagTag(value) {
  return /^[A-Z0-9]{2}[0-9]{6}$/.test(String(value || '').trim().toUpperCase());
}

function sanitizeCbsRecord(value, maxLength = 5000) {
  return String(value || '').replace(/\r\n?/g, '\n').replace(/[\u0000-\u0008\u000B\u000C\u000E-\u001F\u007F]/g, '').slice(0, maxLength);
}

function isValidEmail(value) {
  return /^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(String(value || '').trim());
}

function normalizeCbsBagTag(value) {
  const normalized = String(value || '').trim().toUpperCase().replace(/\s+/g, '');
  const match = normalized.match(/^([A-Z0-9]{2})(\d{6,})$/);
  if (match) return `${match[1]}${match[2].slice(-6)}`;
  return normalized;
}

function normalizeCbsBagTags(value) {
  const source = Array.isArray(value) ? value : String(value || '').split(/[\n,/]+/);
  return source.map((item) => normalizeCbsBagTag(item)).filter(Boolean).join(' / ');
}

function pdfSafeText(value) {
  return String(value || '')
    .normalize('NFC')
    .replace(/[\u0000-\u001F\u007F]/g, ' ')
    .replace(/\s+/g, ' ')
    .trim();
}

function pdfEscape(value) {
  return pdfSafeText(value).replace(/\\/g, '\\\\').replace(/\(/g, '\\(').replace(/\)/g, '\\)');
}

// Widths from the built-in PDF Helvetica font, expressed in 1/1000 em. Using
// the former average-character estimate placed CJK text on top of wide Latin
// runs (especially uppercase addresses).
const PDF_HELVETICA_WIDTHS = {
  ' ': 278, '!': 278, '"': 355, '#': 556, '$': 556, '%': 889, '&': 667, "'": 191,
  '(': 333, ')': 333, '*': 389, '+': 584, ',': 278, '-': 333, '.': 278, '/': 278,
  '0': 556, '1': 556, '2': 556, '3': 556, '4': 556, '5': 556, '6': 556, '7': 556,
  '8': 556, '9': 556, ':': 278, ';': 278, '<': 584, '=': 584, '>': 584, '?': 556,
  '@': 1015, A: 667, B: 667, C: 722, D: 722, E: 667, F: 611, G: 778, H: 722,
  I: 278, J: 500, K: 667, L: 556, M: 833, N: 722, O: 778, P: 667, Q: 778,
  R: 722, S: 667, T: 611, U: 722, V: 667, W: 944, X: 667, Y: 667, Z: 611,
  '[': 278, '\\': 278, ']': 278, '^': 469, _: 556, '`': 333,
  a: 556, b: 556, c: 500, d: 556, e: 556, f: 278, g: 556, h: 556, i: 222,
  j: 222, k: 500, l: 222, m: 833, n: 556, o: 556, p: 556, q: 556, r: 333,
  s: 500, t: 278, u: 556, v: 500, w: 722, x: 500, y: 500, z: 500,
  '{': 334, '|': 260, '}': 334, '~': 584
};

function pdfHelveticaTextWidth(value, size) {
  return Array.from(value).reduce((width, character) => width + (PDF_HELVETICA_WIDTHS[character] || 556), 0) * size / 1000;
}

function pdfText(content, x, y, size = 9) {
  const safe = pdfSafeText(content);
  if (!/[^\x20-\x7E]/.test(safe)) return `BT /F1 ${size} Tf ${x} ${y} Td (${pdfEscape(safe)}) Tj ET`;

  // Keep Latin text in Helvetica even when the same field contains Chinese.
  // Sending a whole mixed-language line through the CJK font makes its Latin
  // glyphs look wider and visibly different from the rest of the report.
  let cursorX = x;
  return (safe.match(/[\x20-\x7E]+|[^\x20-\x7E]+/g) || []).map((run, index) => {
    // A small explicit gutter makes a script boundary readable even when the
    // submitted value has no space (for example "AVENUE浦东新区").
    if (index) cursorX += size * 0.25;
    if (/^[\x20-\x7E]+$/.test(run)) {
      const command = `BT /F1 ${size} Tf ${cursorX.toFixed(2)} ${y} Td (${pdfEscape(run)}) Tj ET`;
      cursorX += pdfHelveticaTextWidth(run, size);
      return command;
    }
    const utf16Hex = Buffer.from(run, 'utf16le').swap16().toString('hex').toUpperCase();
    const command = `BT /F2 ${size} Tf ${cursorX.toFixed(2)} ${y} Td <${utf16Hex}> Tj ET`;
    cursorX += Array.from(run).length * size;
    return command;
  }).join('\n');
}

function pdfBoxText(content, x, y, w, h, size = 8) {
  return [
    `0 0 0 RG 0.5 w ${x} ${y} ${w} ${h} re S`,
    pdfText(content, x + 4, y + Math.max(5, Math.floor(h / 2) - 3), size)
  ];
}

function jpegFromDataUrl(dataUrl) {
  const match = String(dataUrl || '').match(/^data:image\/jpe?g;base64,([A-Za-z0-9+/=]+)$/i);
  if (!match) return null;
  const buffer = Buffer.from(match[1], 'base64');
  for (let i = 0; i < buffer.length - 9; i += 1) {
    if (buffer[i] === 0xFF && [0xC0, 0xC2].includes(buffer[i + 1])) {
      return { buffer, width: buffer.readUInt16BE(i + 7), height: buffer.readUInt16BE(i + 5) };
    }
  }
  return { buffer, width: 560, height: 180 };
}

function createPirPdf(record) {
  if ([2, 3].includes(record.formVersion)) return CbsReport.createPdf(record, { pdfText, pdfHelveticaTextWidth, jpegFromDataUrl });
  const objects = [];
  const addObject = (content) => {
    objects.push(content);
    return objects.length;
  };
  const damageImage = jpegFromDataUrl(record.damageSketch);
  const signatureImage = jpegFromDataUrl(record.passengerSignatureDataUrl);
  const imageRefs = {};
  if (damageImage) imageRefs.Damage = addObject(`<< /Type /XObject /Subtype /Image /Width ${damageImage.width} /Height ${damageImage.height} /ColorSpace /DeviceRGB /BitsPerComponent 8 /Filter /DCTDecode /Length ${damageImage.buffer.length} >>\nstream\n${damageImage.buffer.toString('binary')}\nendstream`);
  if (signatureImage) imageRefs.Signature = addObject(`<< /Type /XObject /Subtype /Image /Width ${signatureImage.width} /Height ${signatureImage.height} /ColorSpace /DeviceRGB /BitsPerComponent 8 /Filter /DCTDecode /Length ${signatureImage.buffer.length} >>\nstream\n${signatureImage.buffer.toString('binary')}\nendstream`);
  const content = [];
  content.push('0.97 0.98 1 rg 0 0 612 792 re f');
  content.push('0 0 0 RG 0 0 0 rg 1 w 36 36 540 720 re S');
  content.push(pdfText('PROPERTY IRREGULARITY REPORT (PIR)', 54, 724, 15));
  content.push(pdfText(`CASE TYPE: ${record.caseType || ''}`, 410, 710, 10));
  content.push(pdfText('FOR INQUIRIES PLEASE EMAIL:', 390, 696, 9));
  content.push(pdfText('LAXHMMU@GMAIL.COM', 390, 682, 9));
  if (record.worldTracerFileNumber) content.push(pdfText(`WORLDTRACER: ${record.worldTracerFileNumber}`, 390, 664, 10));
  const section = (title, y) => {
    content.push('0.78 0.78 0.78 rg');
    content.push(`44 ${y} 524 18 re f`);
    content.push('0 0 0 rg');
    content.push(pdfText(title, 50, y + 5, 10));
  };
  const box = (x, y, w, h, text, size = 8) => {
    content.push(`0 0 0 RG 0.5 w ${x} ${y} ${w} ${h} re S`);
    if (text) {
      const safe = pdfSafeText(text);
      const maxChars = Math.max(12, Math.floor((w - 10) / (size * 0.52)));
      const words = safe.split(/\s+/);
      const lines = [];
      words.forEach((word) => {
        const current = lines[lines.length - 1] || '';
        if (!current || `${current} ${word}`.length > maxChars) lines.push(word);
        else lines[lines.length - 1] = `${current} ${word}`;
      });
      const maxLines = Math.max(1, Math.floor((h - 8) / (size + 2)));
      lines.slice(0, maxLines).forEach((line, index) => content.push(pdfText(line, x + 5, y + h - 13 - index * (size + 2), size)));
    }
  };
  const coded = (code, label, value, x, y, w, h) => {
    box(x, y, 26, h, code, 8);
    box(x + 26, y, w - 26, h, [label, value || ''].filter(Boolean).join(' '), 7.5);
  };
  section('PASSENGER INFORMATION', 642);
  coded('NM', 'Passenger Name', record.passengerName, 52, 612, 318, 24);
  if (record.deliveryPreference) {
    coded('DL', 'Collection / delivery:', PirDelivery.pick(PirDelivery.methods[record.deliveryPreference], record.language), 52, 574, 318, 38);
    coded('AD', 'See Delivery Information page for address and instructions.', '', 52, 536, 318, 38);
  } else {
    coded('PA', 'Address', record.permanentAddress, 52, 574, 318, 38);
    coded('TA', 'Temporary Address', record.temporaryAddress, 52, 536, 318, 38);
  }
  coded('PN', 'Phone', record.phone, 382, 602, 170, 22);
  coded('TK', 'Ticket', record.ticketNumber, 382, 580, 170, 22);
  coded('CL', '', record.classOfTravel, 382, 558, 84, 22);
  coded('OR', 'Origin', record.departureOrigin, 466, 558, 86, 22);
  coded('EA', 'Email', record.email, 382, 536, 170, 22);
  section('FLIGHT / BAGGAGE INFORMATION', 506);
  coded('BR', 'Baggage Routing', record.flightRoute, 52, 476, 500, 26);
  coded('TN', 'Bag Tag Number', record.bagTag, 52, 450, 500, 26);
  coded('DB', 'Destination on Bags', record.destinationOnBags, 52, 424, 500, 26);
  coded('BD', 'Baggage Details', record.ahlBagDescription || record.dprBagInfo, 52, 350, 500, 74);
  if (String(record.caseType).toUpperCase() === 'DPR') {
    coded('ID', 'Inner Damage', record.dprInnerDamage, 52, 286, 500, 38);
    if (damageImage) {
      box(52, 170, 500, 104, 'Damage Sketch', 8);
      content.push(`q 280 0 0 82 166 180 cm /Damage Do Q`);
    }
  } else {
    coded('BT', 'Bag Type', record.ahlBagType, 52, 324, 500, 26);
    coded('BM', 'Bag Brand / Tag', record.ahlBagBrandTag, 52, 298, 500, 26);
    coded('FT', 'Features', record.ahlFeatures, 52, 260, 500, 38);
    coded('OF', 'Other Visible Features', record.ahlOtherFeatures, 52, 222, 500, 38);
  }
  const items = Array.isArray(record.contentsRows) && record.contentsRows.length
    ? record.contentsRows
    : String(record.contentsDetails || '').split(/\s+\/\s+/).filter(Boolean).map((value) => ({ category: '', description: value }));
  section('SIGNATURE', 122);
  content.push(pdfText(`Date of issue ${record.issueDate || ''}`, 56, 50, 9));
  if (signatureImage) {
    box(390, 42, 160, 28, '', 8);
    content.push(`q 150 0 0 24 395 44 cm /Signature Do Q`);
  } else {
    content.push(pdfText('Passenger Signature __________________________', 330, 50, 9));
  }
  const contentPages = [content];
  if (record.deliveryPreference) {
    // Keep delivery details on their own page so long addresses and the complete
    // bilingual notice cannot be clipped by the original fixed-height boxes.
    const page = ['0.97 0.98 1 rg 0 0 612 792 re f', '0 0 0 RG 0 0 0 rg 1 w 36 36 540 720 re S'];
    const language = record.language === 'zh' ? 'zh' : 'en';
    page.push(pdfText(PirDelivery.pick(['DELIVERY INFORMATION', '配送信息'], language), 54, 724, 15));
    let y = 692;
    const paragraph = (value, size = 10) => {
      // Measure each candidate using the same font runs as pdfText (including
      // CJK gutters), and wrap even addresses with no spaces.
      const width = (text) => (text.match(/[\x20-\x7E]+|[^\x20-\x7E]+/g) || []).reduce((total, run, index) => total + (index ? size * 0.25 : 0) + (/^[\x20-\x7E]+$/.test(run) ? pdfHelveticaTextWidth(run, size) : Array.from(run).length * size), 0);
      let line = '';
      const flush = () => { page.push(pdfText(line, 54, y, size)); y -= size + 5; line = ''; };
      for (const token of pdfSafeText(value).match(/[\x21-\x7E]+|[^\x21-\x7E]/gu) || []) {
        if (line && width(line + token) > 500) flush();
        for (const character of Array.from(token)) {
          if (line && width(line + character) > 500) flush();
          if (line || character !== ' ') line += character;
        }
      }
      if (line) { page.push(pdfText(line, 54, y, size)); y -= size + 5; }
      y -= 12;
    };
    paragraph(`${PirDelivery.pick(['Passenger', '旅客姓名'], language)}: ${record.passengerName || ''}`);
    PirDelivery.fields(record, language).forEach(([key, value]) => paragraph(`${key}: ${value}`));
    if (['permanent', 'temporary'].includes(record.deliveryPreference)) {
      page.push('0.7 0.05 0.04 rg');
      paragraph(PirDelivery.pick(PirDelivery.notice, language));
    }
    contentPages.push(page);
  }
  const chunkSize = 30;
  const contentChunks = items.length ? Array.from({ length: Math.ceil(items.length / chunkSize) }, (_, index) => items.slice(index * chunkSize, (index + 1) * chunkSize)) : [[]];
  contentChunks.forEach((chunk, pageIndex) => {
    const page = [];
    page.push('0.97 0.98 1 rg 0 0 612 792 re f');
    page.push('0 0 0 RG 0 0 0 rg 1 w 36 36 540 720 re S');
    page.push(pdfText('PROPERTY IRREGULARITY REPORT (PIR)', 54, 724, 15));
    page.push(pdfText(pageIndex ? `CONTENTS CONTINUED (${pageIndex + 1})` : 'CONTENTS / PACKED ITEMS', 54, 706, 12));
    page.push(pdfText(`Passenger: ${record.passengerName || ''}`, 54, 686, 10));
    page.push(pdfText(`Bag Tag: ${record.bagTag || ''}`, 54, 672, 10));
    page.push('0.78 0.78 0.78 rg');
    page.push('44 642 524 18 re f');
    page.push('0 0 0 rg');
    page.push(pdfText(pageIndex ? `CONTENTS CONTINUED (${pageIndex + 1})` : 'CONTENTS / PACKED ITEMS', 50, 647, 10));
    page.push('0 0 0 RG 0.5 w 52 614 160 22 re S');
    page.push(pdfText('CATEGORY', 58, 622, 8));
    page.push('0 0 0 RG 0.5 w 212 614 340 22 re S');
    page.push(pdfText('DESCRIPTION', 218, 622, 8));
    let y = 592;
    chunk.forEach((item) => {
      page.push(`0 0 0 RG 0.5 w 52 ${y} 160 18 re S`);
      page.push(pdfText(String(item.category || '').slice(0, 28), 58, y + 6, 7.5));
      page.push(`0 0 0 RG 0.5 w 212 ${y} 340 18 re S`);
      page.push(pdfText(String(item.description || '').slice(0, 80), 218, y + 6, 7.5));
      y -= 18;
    });
    if (!chunk.length) page.push(pdfText('No contents entered.', 58, 610, 9));
    contentPages.push(page);
  });
  const fontId = addObject('<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>');
  // A descendant CID font must be an indirect object. Keeping this dictionary
  // inline happens to work in some desktop readers, but PDFium (used by Chrome
  // and Discord's preview) can ignore it and render UTF-16 bytes as mojibake.
  const unicodeCidFontId = addObject('<< /Type /Font /Subtype /CIDFontType0 /BaseFont /STSong-Light /CIDSystemInfo << /Registry (Adobe) /Ordering (GB1) /Supplement 4 >> /DW 1000 >>');
  const unicodeFontId = addObject(`<< /Type /Font /Subtype /Type0 /BaseFont /STSong-Light /Encoding /UniGB-UCS2-H /DescendantFonts [ ${unicodeCidFontId} 0 R ] >>`);
  const xObjectEntries = [imageRefs.Damage ? `/Damage ${imageRefs.Damage} 0 R` : '', imageRefs.Signature ? `/Signature ${imageRefs.Signature} 0 R` : ''].filter(Boolean).join(' ');
  const resources = `<< /Font << /F1 ${fontId} 0 R /F2 ${unicodeFontId} 0 R >> ${xObjectEntries ? `/XObject << ${xObjectEntries} >>` : ''} >>`;
  const streamIds = contentPages.map((page) => {
    const stream = page.join('\n');
    return addObject(`<< /Length ${Buffer.byteLength(stream, 'binary')} >>\nstream\n${stream}\nendstream`);
  });
  const parentId = objects.length + streamIds.length + 1;
  const pageIds = streamIds.map((streamId) => addObject(`<< /Type /Page /Parent ${parentId} 0 R /MediaBox [0 0 612 792] /Resources ${resources} /Contents ${streamId} 0 R >>`));
  const pagesId = addObject(`<< /Type /Pages /Kids [${pageIds.map((pageId) => `${pageId} 0 R`).join(' ')}] /Count ${pageIds.length} >>`);
  const catalogId = addObject(`<< /Type /Catalog /Pages ${pagesId} 0 R >>`);
  let pdf = '%PDF-1.4\n';
  const offsets = [0];
  objects.forEach((obj, index) => {
    offsets.push(Buffer.byteLength(pdf, 'binary'));
    pdf += `${index + 1} 0 obj\n${obj}\nendobj\n`;
  });
  const xref = Buffer.byteLength(pdf, 'binary');
  pdf += `xref\n0 ${objects.length + 1}\n0000000000 65535 f \n`;
  for (let i = 1; i <= objects.length; i += 1) pdf += `${String(offsets[i]).padStart(10, '0')} 00000 n \n`;
  pdf += `trailer\n<< /Size ${objects.length + 1} /Root ${catalogId} 0 R >>\nstartxref\n${xref}\n%%EOF\n`;
  return Buffer.from(pdf, 'binary');
}

function cbsPassengerMessageHtml(language, caseType = 'AHL') {
  const isDpr = String(caseType || '').toUpperCase() === 'DPR';
  if (language === 'zh' && isDpr) {
    return [
      '<h2>尊敬的旅客：</h2>',
      '<p>对于您的托运行李在运输过程中发生损坏，我们深表歉意，并感谢您的理解与配合。</p>',
      '<p>为了尽快协助您处理此次行李损坏事件，本公司将根据相关规定对行李损坏情况进行调查及评估。请您妥善保留损坏行李、行李牌（Bag Tag）、登机牌及其他相关文件，以便后续核实及处理。</p>',
      '<p>如需进一步检查、维修评估或提交补充资料，我们的工作人员将与您联系并提供协助。您也可随时致电本公司当地办事处查询处理进度，我们的地勤人员将竭诚为您提供所需信息。</p>',
      '<p>若您委托他人代为办理相关手续，请确保受委托人携带您的亲笔授权委托书、行李损坏报告单、您的护照（或护照复印件）以及受委托人本人的有效身份证件。</p>',
      '<p>再次对本次行李损坏给您带来的不便表示诚挚歉意。我们将尽最大努力协助您完成后续处理，并感谢您的理解与支持。</p>',
      '<p>中国东方航空公司</p>'
    ].join('');
  }
  if (isDpr) {
    return [
      '<h2>Dear Passenger,</h2>',
      '<p>We sincerely apologize for the damage to your checked baggage during transportation and appreciate your understanding and cooperation.</p>',
      '<p>To assist you as quickly as possible, we will investigate and assess the damage to your baggage in accordance with applicable regulations and procedures. Please retain the damaged baggage, baggage claim tag (Bag Tag), boarding pass, and any other relevant documents for verification and processing purposes.</p>',
      '<p>Should further inspection, repair assessment, or additional documentation be required, our staff will contact you and provide the necessary assistance. You may also contact our local office at any time to inquire about the status of your claim. Our ground service staff will be pleased to assist you with any information you may need.</p>',
      '<p>If you authorize another person to handle the claim on your behalf, the authorized representative must present your signed authorization letter, the baggage damage report, your passport (or a copy of your passport), and the representative\'s valid identification document.</p>',
      '<p>Once again, we sincerely apologize for the inconvenience caused by the damage to your baggage. We will make every effort to assist you with the resolution of this matter and appreciate your patience and understanding.</p>',
      '<p>China Eastern Airlines - LAX</p>'
    ].join('');
  }
  if (language === 'zh') {
    return [
      '<h2>亲爱的旅客：</h2>',
      '<p>我们对您到达目的地后未能即时领回所交运的行李深表歉意，并谨此保证本公司将竭尽所能找回您的行李。</p>',
      '<p>从您报失开始，我们立即采用已接驳全球各航空公司之电脑行李查询系统展开追查服务，并将于寻获后告知您。我们会尽力向您报告进展情况。</p>',
      '<p>一旦您的行李安然寻回，我们会立即通知您，并在当地政府有关当局许可之情况下尽快安排送回。如果行李由于海关问题或因破损需您来提取时，请带好行李报失单和护照。</p>',
      '<p>如果您委托他人前来领取您的行李，必须让受委托人带上您的亲笔委托书、行李报失单、您的护照、（或影印本）及其本人的身份证。</p>',
      '<p>再次对由于行李意外引致的不便表示歉意。</p>',
      '<p>中国东方航空公司</p>'
    ].join('');
  }
  return [
    '<h2>Dear Passenger,</h2>',
    '<p>We sincerely apologize that your checked baggage was not available for collection upon your arrival at your destination. Please be assured that we will make every effort to locate and return your baggage as soon as possible.</p>',
    '<p>Once your baggage was reported missing, we immediately initiated a tracing process through the worldwide computerized baggage tracing system used by participating airlines. We will notify you as soon as your baggage is located and will do our best to keep you informed of any updates regarding the tracing process.</p>',
    '<p>Once your baggage has been located, we will contact you immediately and, subject to local government and customs regulations, arrange for delivery as soon as possible. If you are required to collect your baggage in person due to customs requirements or because the baggage has been damaged, please bring your Property Irregularity Report (PIR)/baggage claim report and your passport with you.</p>',
    '<p>If you authorize another person to collect the baggage on your behalf, the authorized person must present the following documents: your signed authorization letter, your baggage claim report, your passport or a copy of your passport, and the authorized person’s valid identification.</p>',
    '<p>Once again, we sincerely apologize for the inconvenience caused by this baggage irregularity and appreciate your patience and understanding.</p>',
    '<p>Sincerely,<br>China Eastern Airlines</p>'
  ].join('');
}

function buildCbsEmailHtml(record) {
  return cbsPassengerMessageHtml(record.language, record.caseType);
}

function cbsEmailIsChinese(record = {}) {
  return /^zh(?:-|$)/i.test(String(record.language || '').trim());
}

function cbsPlainTextEmailHtml(text = '') {
  const paragraphs = String(text).split(/\n{2,}/);
  const content = paragraphs.map((paragraph) => {
    const lines = paragraph.replace(/\n/g, '<br>');
    return `<p style="margin:0 0 16px;">${lines}</p>`;
  }).join('');
  return `<div style="font-family:Arial,'Microsoft YaHei',sans-serif;font-size:15px;line-height:1.75;letter-spacing:0.15px;color:#222;">${content}</div>`;
}

function worldTracerUpdateEmail(record, fileNumber) {
  const reference = String(fileNumber || '').replace(/[&<>"']/g, (character) => ({ '&':'&amp;', '<':'&lt;', '>':'&gt;', '"':'&quot;', "'":'&#39;' }[character]));
  const isDpr = String(record?.caseType || '').toUpperCase() === 'DPR';
  if (isDpr && cbsEmailIsChinese(record)) return {
    emailContext:{...record,template:'worldTracerUpdateEmail',worldTracerFileNumber:fileNumber},
    subject: `【请勿回复】行李案件建案确认通知 – WorldTracer 案件编号：${fileNumber}`,
    html: `<p>尊敬的旅客：</p><p>您好！</p><p>您的行李案件已成功建立。</p><p><strong>WorldTracer 案件编号：${reference}</strong></p><p><strong>如果您在建案后 7 天内仍未收到我们的进一步通知，请发送邮件至 <a href="mailto:laxllmu@chinaeastern-usa.com">laxllmu@chinaeastern-usa.com</a> 与我们联系，以便我们进一步跟进您的案件。</strong></p><p><strong>此邮件为系统自动发送，请勿直接回复此邮件。</strong></p><p>感谢您的耐心与理解。</p><p>此致<br><strong>中国东方航空</strong></p>`
  };
  if (isDpr) return {
    emailContext:{...record,template:'worldTracerUpdateEmail',worldTracerFileNumber:fileNumber},
    subject: `[DO NOT REPLY] Baggage Case Confirmation – WorldTracer Reference: ${fileNumber}`,
    html: `<p>Dear Passenger,</p><p>Your baggage case has been successfully created.</p><p><strong>WorldTracer Reference Number: ${reference}</strong></p><p>We will continue to trace and follow up on your case based on the information provided. We will contact you and provide further updates as soon as additional information becomes available.</p><p><strong>If you have not received any further updates from us within 7 days after your case was created, please contact us at <a href="mailto:laxllmu@chinaeastern-usa.com">laxllmu@chinaeastern-usa.com</a> so that we can further follow up on your case.</strong></p><p><strong>This is an automatically generated email. Please do not reply to this message.</strong></p><p>Thank you for your patience and understanding.</p><p>Sincerely,<br><strong>China Eastern Airlines</strong></p>`
  };
  if (cbsEmailIsChinese(record)) return {
    emailContext:{...record,template:'worldTracerUpdateEmail',worldTracerFileNumber:fileNumber},
    subject: `行李案件更新通知 – WorldTracer 案件编号：${fileNumber}`,
    html: `<p>尊敬的旅客：</p><p>您好！</p><p>您的行李案件现已更新至 WorldTracer 全球行李查询系统。</p><p><strong>WorldTracer 案件编号：${reference}</strong></p><p>请妥善保存此案件编号，以便后续查询或跟进行李处理进度时使用。</p><p>我们将继续跟进您的行李案件。如有进一步信息或进展，我们会及时与您联系。</p><p>感谢您的耐心与理解。</p><p>此致<br>中国东方航空</p>`
  };
  return {
    emailContext:{...record,template:'worldTracerUpdateEmail',worldTracerFileNumber:fileNumber},
    subject: `Baggage Case Update – WorldTracer Reference: ${fileNumber}`,
    html: `<p>Dear Passenger,</p><p>We would like to inform you that your baggage case has been updated in the WorldTracer baggage tracing system.</p><p><strong>WorldTracer Reference Number: ${reference}</strong></p><p>Please keep this reference number for your records, as it may be required for future inquiries or updates regarding your baggage case.</p><p>We will continue to follow up on your case and provide further updates when additional information becomes available.</p><p>Thank you for your patience and understanding.</p><p>Sincerely,<br>China Eastern Airlines</p>`
  };
}

function requestedBagsUpdateEmail(record, fileNumber) {
  const reference = String(fileNumber || '').replace(/[&<>"']/g, (character) => ({ '&':'&amp;', '<':'&lt;', '>':'&gt;', '"':'&quot;', "'":'&#39;' }[character]));
  const chinese = cbsEmailIsChinese(record);
  const subject = chinese ? `行李案件更新通知 – WorldTracer 案件编号：${fileNumber}` : `Baggage Case Update – WorldTracer Reference: ${fileNumber}`;
  const text = chinese
    ? `尊敬的旅客：\n\n您好！\n\n我们很高兴地通知您，您的行李已经找到，目前已提交转运申请并正在安排转运。\n\nWorldTracer 案件编号：${fileNumber}\n\n我们将继续跟进行李的转运状态。如有进一步信息，我们会尽快与您联系并提供最新进展。\n\n感谢您的耐心与理解。\n\n此致\n中国东方航空`
    : `Dear Passenger,\n\nWe are pleased to inform you that your baggage has been located, and a transfer request has been arranged.\n\nWorldTracer Reference Number: ${fileNumber}\n\nWe will continue to monitor the transfer status of your baggage. Once further information becomes available, we will contact you as soon as possible with an update.\n\nThank you for your patience and understanding.\n\nSincerely,\nChina Eastern Airlines`;
  const html = cbsPlainTextEmailHtml(text.replace(fileNumber, reference))
    .replace(chinese ? '目前已提交转运申请并正在安排转运' : 'transfer request has been arranged', (phrase) => `<strong>${phrase}</strong>`)
    .replace(chinese ? `WorldTracer 案件编号：${reference}` : `WorldTracer Reference Number: ${reference}`, (phrase) => `<strong>${phrase}</strong>`)
    .replace(chinese ? '中国东方航空' : 'China Eastern Airlines', (phrase) => `<strong>${phrase}</strong>`);
  return { emailContext:{...record,template:'requestedBagsUpdateEmail',worldTracerFileNumber:fileNumber}, subject, text, html };
}

function addressConfirmRequestEmail(record = {}) {
  const fileNumber = sanitizeCbsText(record.worldTracerFileNumber, 120) || '—';
  const chinese = cbsEmailIsChinese(record);
  const subject = chinese ? `行李领取 / 配送地址确认 – WorldTracer ${fileNumber}` : `Baggage Pick-Up / Delivery Address Confirmation – WorldTracer ${fileNumber}`;
  const text = chinese
    ? `尊敬的旅客：\n\n您好！\n\nWorldTracer 案件编号：${fileNumber}\n\n为便于我们后续安排您的行李，请确认您希望采用以下哪种方式：\n\n1. 自行领取 – 您将自行前往机场领取行李。\n2. 配送至报失记录中的地址 – 将行李配送至您在行李报失记录（Report）中提供的地址。\n3. 配送至其他地址 – 如果您希望配送至不同地址，请提供完整的收件地址及联系电话。\n\n如果我们未收到您的回复，我们将默认按照您在行李报失记录（Report）中提供的地址安排配送。\n\n感谢您的配合。\n\n此致\n中国东方航空`
    : `Dear Passenger,\n\nWorldTracer Reference Number: ${fileNumber}\n\nTo help us make the appropriate arrangements for your baggage, please confirm which option you prefer:\n\n1. Self Pick-Up – You will pick up your baggage in person.\n2. Delivery to the Address on File – You would like the baggage delivered to the address provided in your baggage report.\n3. Delivery to a Different Address – You would like the baggage delivered to a different address. If so, please provide the complete delivery address and a contact phone number.\n\nIf we do not receive a response from you, we will proceed with delivery to the address provided in your baggage report.\n\nThank you for your cooperation.\n\nSincerely,\nChina Eastern Airlines`;
  const emphasized = chinese
    ? [`WorldTracer 案件编号：${fileNumber}`, '自行领取', '配送至报失记录中的地址', '配送至其他地址', '如果我们未收到您的回复，我们将默认按照您在行李报失记录（Report）中提供的地址安排配送。', '中国东方航空']
    : [`WorldTracer Reference Number: ${fileNumber}`, 'Self Pick-Up', 'Delivery to the Address on File', 'Delivery to a Different Address', 'If we do not receive a response from you, we will proceed with delivery to the address provided in your baggage report.', 'China Eastern Airlines'];
  const html = emphasized.reduce((body, phrase) => body.replaceAll(phrase, `<strong>${phrase}</strong>`), cbsPlainTextEmailHtml(text));
  return { emailContext:{...record,template:'addressConfirmRequestEmail'}, subject, text, html };
}

function baggagePickupDeliveryMethodConfirmationEmail(record = {}) {
  const fileNumber = sanitizeCbsText(record.worldTracerFileNumber, 120) || '—';
  const chinese = cbsEmailIsChinese(record);
  const subject = chinese ? `行李领取 / 寄送方式确认 – WorldTracer ${fileNumber}` : `Baggage Pick-Up / Delivery Method Confirmation – WorldTracer ${fileNumber}`;
  const text = chinese
    ? `尊敬的旅客：\n\n您好！\n\nWorldTracer 案件编号：${fileNumber}\n\n在您的行李可以领取或配送之前，我们希望提前确认您希望采用哪种方式接收行李，以便我们提前做好相应安排。\n\n请选择以下其中一种方式：\n\n1. 自行领取\n您将自行前往洛杉矶国际机场（LAX）领取行李。\n\n2. 配送\n您希望我们将行李配送至您在行李报失记录（Report）中提供的地址。\n\n请回复此邮件并告知您选择的方式。\n\n如果我们未收到您的回复，我们将默认按照您在行李报失记录（Report）中提供的地址安排配送。\n\n感谢您的配合。\n\n此致\n中国东方航空公司`
    : `Dear Passenger,\n\nWorldTracer Reference Number: ${fileNumber}\n\nBefore your baggage becomes available, we would like to confirm your preferred method of receiving your baggage so that we can make the necessary arrangements in advance.\n\nPlease select one of the following options:\n\n1. Self Pick-Up\nYou will pick up your baggage in person at Los Angeles International Airport (LAX).\n\n2. Delivery\nYou would like us to deliver your baggage to the address provided in your baggage report.\n\nPlease reply to this email and let us know your preferred option.\n\nIf we do not receive a response from you, we will proceed with delivery to the address provided in your baggage report.\n\nThank you for your cooperation.\n\nSincerely,\nChina Eastern Airlines`;
  const emphasized = chinese
    ? [`WorldTracer 案件编号：${fileNumber}`, '自行领取', '2. 配送', '如果我们未收到您的回复，我们将默认按照您在行李报失记录（Report）中提供的地址安排配送。', '中国东方航空公司']
    : [`WorldTracer Reference Number: ${fileNumber}`, 'Self Pick-Up', '2. Delivery', 'If we do not receive a response from you, we will proceed with delivery to the address provided in your baggage report.', 'China Eastern Airlines'];
  const html = emphasized.reduce((body, phrase) => body.replaceAll(phrase, `<strong>${phrase}</strong>`), cbsPlainTextEmailHtml(text));
  return { emailContext:{...record,template:'baggagePickupDeliveryMethodConfirmationEmail'}, subject, text, html };
}

function openBagAuthorizationPvgEmail(record) {
  const chinese = cbsEmailIsChinese(record);
  const fileNumber = sanitizeCbsText(record?.worldTracerFileNumber, 120) || '—';
  const subject = chinese ? `【需要您的授权】行李开箱检查通知 – WorldTracer ${fileNumber}` : `Authorization Required for Baggage Inspection at PVG – WorldTracer ${fileNumber}`;
  const text = chinese
    ? `尊敬的旅客：\n\n您好！\n\nWorldTracer 案件编号：${fileNumber}\n\n您的行李目前暂扣于上海浦东国际机场（PVG），需要进行开箱检查后方可继续安排后续运输。\n\n由于开箱检查需要获得您的本人授权，请您填写并签署附件中的授权表格，并尽快将填写完整的表格发送回给我们。\n\n收到您的授权后，我们会将相关文件转交上海浦东机场工作人员，以便尽快完成行李检查并安排后续运输。\n\n给您带来的不便，我们深表歉意，也感谢您的理解与配合。\n\n此致\n中国东方航空`
    : `Dear Passenger,\n\nWorldTracer Reference Number: ${fileNumber}\n\nYour baggage is currently being held at Shanghai Pudong International Airport (PVG) and requires an open-bag inspection before it can be released for further transportation.\n\nTo proceed with the inspection, your authorization is required.\n\nPlease complete and sign the attached authorization form and return the completed form to us as soon as possible. Once we receive your authorization, we will forward it to the appropriate team at PVG so they can proceed with the baggage inspection.\n\nWe appreciate your prompt cooperation and apologize for any inconvenience this may cause.\n\nSincerely,\nChina Eastern Airlines`;
  return { emailContext:{...record,template:'openBagAuthorizationPvgEmail'}, subject, text, html: cbsPlainTextEmailHtml(text) };
}

function baggagePickupAtLaxEmail(record = {}) {
  const chinese = cbsEmailIsChinese(record);
  const subject = chinese ? '您的行李已可领取' : 'Your Baggage Is Ready for Pick-Up';
  const text = chinese
    ? '尊敬的旅客：\n\n您好！\n\n我们通知您，您此前的延误行李目前已由我们保管，并存放于洛杉矶国际机场（LAX）Tom Bradley International Terminal（TBIT）A68 柜台办公室。\n\n请您在以下工作时间内前来领取：\n\n领取地点：LAX TBIT A68 柜台办公室\n领取时间：上午 7:00 – 下午 2:00\n\n领取行李时，请携带有效的带照片身份证件，以便工作人员核实您的身份。\n\n感谢您的配合。\n\n此致\n中国东方航空公司'
    : 'Dear Passenger,\n\nWe would like to inform you that your delayed baggage is now in our care and is being held at the Counter A68 office in the Tom Bradley International Terminal (TBIT) at Los Angeles International Airport (LAX).\n\nPlease come to collect your baggage during the following office hours:\n\nPick-up Location: LAX TBIT, Counter A68 Office\nPick-up Hours: 7:00 AM – 2:00 PM\n\nPlease bring a valid photo ID for verification when collecting your baggage.\n\nThank you for your cooperation.\n\nSincerely,\nChina Eastern Airlines';
  return { emailContext:{...record,template:'baggagePickupAtLaxEmail'}, subject, text, html: cbsPlainTextEmailHtml(text) };
}

function baggagePickedUpByAnotherPassengerEmail(record = {}) {
  const chinese = cbsEmailIsChinese(record);
  const subject = chinese ? '关于您的行李情况更新' : 'Update Regarding Your Baggage';
  const text = chinese
    ? "尊敬的旅客：\n\n您好！\n\n非常抱歉您在抵达后未能正常领取到您的行李。\n\n经过我们进一步核查，您的行李在行李提取区域被另一位旅客误拿。目前我们已经与相关旅客取得联系，并正在协调对方尽快将您的行李归还。\n\n我们理解此次情况给您带来的不便和担忧，并对此深表歉意。我们会继续跟进行李的处理进展，如有任何最新消息，我们会第一时间与您联系。\n\n感谢您的耐心与理解。\n\n此致\n敬礼\n中国东方航空\n洛杉矶站"
    : "Dear Passenger,\n\nWe sincerely apologize that you were unable to receive your baggage upon arrival.\n\nAfter reviewing the situation, we found that your baggage was mistakenly picked up by another passenger at the baggage claim area.\n\nWe have already contacted the passenger involved and are currently coordinating the return of your baggage as soon as possible.\n\nWe understand the inconvenience and concern this situation may have caused, and we sincerely apologize for the inconvenience. We will continue to follow up and will notify you immediately once we receive any further updates regarding your baggage.\n\nThank you for your patience and understanding.\n\nBest regards,\nChina Eastern Airlines\nLos Angeles Station";
  return { emailContext:{...record,template:'baggagePickedUpByAnotherPassengerEmail'}, subject, text, html:cbsPlainTextEmailHtml(text) };
}

function incorrectBaggagePickupEmail(record = {}) {
  const chinese = cbsEmailIsChinese(record);
  const subject = chinese ? '紧急：误取他人行李通知' : 'Urgent: Incorrect Baggage Pick-Up';
  const text = chinese
    ? `尊敬的旅客：\n您好。\n我们发现您误取了其他旅客的行李。\n请您在看到此邮件后立即与我们取得联系，并尽快将行李送回至：\n洛杉矶国际机场（LAX）\nTom Bradley International Terminal（TBIT）\nA68号柜台\n接收时间：上午7:00至下午2:00\n请您尽快将误取的行李送回。\n感谢您的理解与配合。\n\n此致\n中国东方航空`
    : `Dear Passenger,\n\nWe have identified that you mistakenly picked up another passenger’s baggage.\nPlease contact us immediately upon receiving this email and return the baggage to Los Angeles International Airport (LAX), Tom Bradley International Terminal (TBIT), Counter A68.\nReturn Time: 7:00 AM – 2:00 PM\nWe kindly ask that you return the baggage as soon as possible.\nThank you for your prompt attention and cooperation.\n\nBest regards,\nChina Eastern Airlines`;
  const greeting = chinese ? '尊敬的旅客：<br>您好。' : 'Dear Passenger,';
  const introduction = chinese ? '我们发现您误取了其他旅客的行李。' : 'We have identified that you mistakenly picked up another passenger’s baggage.';
  const request = chinese
    ? '请您在看到此邮件后<strong>立即与我们取得联系</strong>，并尽快将行李送回以下地点：'
    : 'Please <strong>contact us immediately</strong> upon receiving this email and return the baggage to the following location:';
  const html = `<div style="font-family:Arial,'Microsoft YaHei',sans-serif;font-size:15px;line-height:1.75;color:#243247;max-width:600px;margin:0 auto;padding:24px 16px;">
    <div style="border-top:4px solid #c71932;padding-top:20px;">
      <p style="margin:0 0 6px;font-size:12px;letter-spacing:1px;color:#667085;">CHINA EASTERN AIRLINES · LAX</p>
      <h1 style="margin:0 0 24px;font-size:22px;line-height:1.4;color:#172b4d;">${chinese ? '误取行李归还提醒' : 'Baggage Return Required'}</h1>
      <p style="margin:0 0 20px;">${greeting}</p>
      <p style="margin:0 0 16px;">${introduction}</p>
      <p style="margin:0 0 24px;">${request}</p>
      <table role="presentation" cellpadding="0" cellspacing="0" style="width:100%;border:1px solid #dce3ec;border-left:4px solid #c71932;background:#f5f7fa;border-radius:8px;"><tr><td style="padding:20px;">
        <p style="margin:0 0 10px;font-size:12px;font-weight:bold;color:#667085;">${chinese ? '行李归还地点' : 'BAGGAGE RETURN LOCATION'}</p>
        <p style="margin:0;font-weight:bold;">${chinese ? '洛杉矶国际机场（LAX）' : 'Los Angeles International Airport (LAX)'}</p>
        <p style="margin:4px 0;">Tom Bradley International Terminal (TBIT)</p>
        <p style="margin:4px 0 16px;font-weight:bold;">${chinese ? 'A68号柜台' : 'Counter A68'}</p>
        <p style="margin:0;padding-top:14px;border-top:1px solid #dce3ec;"><strong>${chinese ? '接收时间：上午7:00至下午2:00' : 'Return Time: 7:00 AM – 2:00 PM'}</strong></p>
      </td></tr></table>
      <p style="margin:24px 0 16px;">${chinese ? '请您尽快将误取的行李送回。<br>感谢您的理解与配合。' : 'We kindly ask that you return the baggage as soon as possible.<br>Thank you for your prompt attention and cooperation.'}</p>
      <p style="margin:28px 0 0;padding-top:20px;border-top:1px solid #e4e7ec;">${chinese ? '此致<br>中国东方航空' : 'Best regards,<br>China Eastern Airlines'}</p>
    </div>
  </div>`;
  return { emailContext:{...record,template:'incorrectBaggagePickupEmail'}, subject, text, html };
}

function baggageInspectionExplanationEmail(record = {}) {
  const chinese = cbsEmailIsChinese(record);
  const subject = chinese ? '关于行李可能被开箱检查的说明' : 'Explanation Regarding Baggage Inspection';
  const text = chinese
    ? '尊敬的旅客：\n\n您好！\n\n您的行李在运输过程中可能因安全检查需要被相关部门开箱查验。该检查可能由中国机场安检部门进行，也可能由行李抵达美国后由美国海关及边境保护局（U.S. Customs and Border Protection）进行。\n\n如您的行李曾由美国相关部门开箱检查，行李箱内可能会留有检查通知单，建议您查看箱内是否有相关文件。\n\n需要说明的是，航空公司并不参与机场安检或海关的开箱检查，因此我们无法确认您的行李是否曾被开箱查验，也无法确认行李未上锁的情况是否由相关检查所导致。\n\n感谢您的理解。\n\n此致\n中国东方航空'
    : 'Dear Passenger,\n\nYour baggage may have been opened for security inspection during your journey. The inspection may have been conducted by airport security authorities in China or by U.S. Customs and Border Protection upon arrival in the United States.\n\nIf your baggage was inspected by U.S. authorities, an inspection notice may have been placed inside your suitcase. We recommend checking the contents of your baggage for any such notice.\n\nPlease note that the airline is not involved in security or customs inspections. Therefore, we are unable to confirm whether an inspection was conducted or whether it resulted in your baggage being left unlocked.\n\nThank you for your understanding.\n\nSincerely,\nChina Eastern Airlines';
  return { emailContext:{...record,template:'baggageInspectionExplanationEmail'}, subject, text, html:cbsPlainTextEmailHtml(text) };
}

function baggageFuturePickupAtLaxEmail(record = {}, availableDate = '') {
  const chinese = cbsEmailIsChinese(record);
  const fileNumber = sanitizeCbsText(record.worldTracerFileNumber, 120) || '—';
  const available = chinese
    ? String(availableDate).replace(/^\d{4}-(\d{2})-(\d{2})$/, (_, month, day) => `${Number(month)}月${Number(day)}日`)
    : formatRushArrivalTime(availableDate, false);
  const subject = chinese ? `行李领取通知 – WorldTracer ${fileNumber}` : `Baggage Pick-Up Notice – WorldTracer ${fileNumber}`;
  const text = chinese
    ? `尊敬的旅客：\n\n您好！\n\n我们通知您，您的行李预计将于${available}起可以在洛杉矶国际机场（LAX）领取，届时行李将存放于 Tom Bradley International Terminal（TBIT）A68 柜台办公室。\n\n请您在以下工作时间内前来领取：\n\n领取地点：LAX TBIT A68 柜台办公室\n领取时间：上午 8:00 – 下午 2:00\n\n领取行李时，请携带有效的带照片身份证件，以便工作人员核实您的身份。\n\n感谢您的配合。\n\n此致\n中国东方航空公司`
    : `Dear Passenger,\n\nWe would like to inform you that the baggage you previously left behind at Los Angeles International Airport (LAX) is expected to be available for pick-up starting ${available}.\n\nWorldTracer Reference Number: ${fileNumber}\n\nYour baggage will be held at our office located at the Tom Bradley International Terminal (TBIT), Counter A68.\n\nPlease come to collect your baggage during the following hours:\n\nPick-Up Location: LAX TBIT, Counter A68 Office\nPick-Up Hours: 8:00 AM – 2:00 PM\n\nPlease bring a valid photo ID for identity verification when picking up your baggage.\n\nThank you for your cooperation.\n\nSincerely,\nChina Eastern Airlines`;
  return { emailContext:{...record,template:'baggageFuturePickupAtLaxEmail',availableDate}, subject, text, html: cbsPlainTextEmailHtml(text) };
}

function signedOpenBagAuthorizationToPvgEmail(record) {
  const fileNumber = sanitizeCbsText(record?.worldTracerFileNumber, 120) || '—';
  const bagTag = sanitizeCbsText(record?.bagTag, 120) || '—';
  const subject = `行李开箱检查授权文件 – WorldTracer ${fileNumber}`;
  const text = `同事您好，\n\n以下行李目前需要进行开箱检查：\n\nWorldTracer 案件编号：${fileNumber}\n行李牌号码：${bagTag}\n\n附件为旅客已签字的开箱检查授权页，烦请查收并协助后续开箱检查及行李转运安排。\n\n如需补充其他资料，请告知。\n\n谢谢！\n洛杉矶站 - 中国东方航空`;
  return { emailContext:{...record,template:'signedOpenBagAuthorizationToPvgEmail'}, subject, text, html:cbsPlainTextEmailHtml(text) };
}

function formatRushArrivalTime(value, chinese = false) {
  const match = String(value || '').match(/^(\d{4})-(\d{2})-(\d{2})$/);
  if (!match) return String(value || '');
  const month = Number(match[2]);
  const day = Number(match[3]);
  if (chinese) return `${month} 月 ${day} 日`;
  const months = ['January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September', 'October', 'November', 'December'];
  return `${months[month - 1]} ${day}`;
}

function rushToLaxInformationEmail(record, fileNumber, estimatedArrivalTime) {
  const chinese = cbsEmailIsChinese(record);
  const arrival = formatRushArrivalTime(estimatedArrivalTime, chinese);
  const subject = chinese
    ? `请勿回复 – 行李转运状态更新 – WorldTracer 案件编号：${fileNumber}`
    : `DO NOT REPLY – Baggage Transfer Status Update – WorldTracer Case: ${fileNumber}`;
  const text = chinese
    ? `尊敬的旅客：\n\n您好！\n\n这是一封关于您延误行李的系统自动状态更新邮件。\n\nWorldTracer 案件编号：${fileNumber}\n\n目前，您的行李正在安排转运，预计于 ${arrival} 运抵洛杉矶（LAX）。\n\n请注意，预计抵达时间可能根据实际运输情况发生变化。如您的行李状态有进一步更新，我们将及时通知您。\n\n此邮件由系统自动发送，请勿直接回复。\n\n中国东方航空`
    : `Dear Passenger,\n\nThis is an automated update regarding your delayed baggage.\n\nWorldTracer Case Number: ${fileNumber}\n\nYour baggage is currently being arranged for transfer and is expected to arrive in Los Angeles (LAX) on ${arrival}.\n\nPlease note that the estimated arrival date is subject to change depending on actual transportation arrangements. You will receive further updates if there are any changes to your baggage status.\n\nThis is an automatically generated email. Please do not reply to this message.\n\nSincerely,\nChina Eastern Airlines`;
  return { emailContext:{...record,template:'rushToLaxInformationEmail',worldTracerFileNumber:fileNumber,estimatedArrivalTime}, subject, text, html: cbsPlainTextEmailHtml(text) };
}

function adcShippingUpdateEmail(record, fileNumber) {
  const escapeHtml = (value) => String(value || '').replace(/[&<>"']/g, (character) => ({ '&':'&amp;', '<':'&lt;', '>':'&gt;', '"':'&quot;', "'":'&#39;' }[character]));
  const chinese = cbsEmailIsChinese(record);
  const subject = chinese ? `行李配送通知 – WorldTracer 案件编号：${fileNumber}` : `Baggage Delivery Notification – WorldTracer Reference: ${fileNumber}`;
  const text = chinese
    ? `尊敬的旅客：\n\n您好！\n\n现通知您，您的行李已完成相关处理并安排配送，将送至您在行李案件中所提供的地址。\n\n关于配送时间：\n\n行李交付配送后，将由第三方配送服务负责后续运输。受当地配送方式及实际运营情况影响，我们无法提供实时配送进度，也无法查询、确认或预估具体送达时间。实际送达时间可能根据当日配送安排、交通状况及其他实际情况有所调整，敬请耐心等待。\n\n感谢您的耐心、理解与配合。\n\n此致\n中国东方航空`
    : `Dear Passenger,\n\nWe are writing to inform you that your baggage has been processed and dispatched for delivery to the address provided in your baggage report.\n\nRegarding Delivery Time:\n\nOnce the baggage has been handed over for delivery, the delivery will be handled by a third-party delivery service. Due to local delivery procedures and operational conditions, we are unable to provide real-time delivery updates or confirm or estimate a specific delivery time. The actual delivery time may vary depending on the delivery schedule, traffic conditions, and other operational circumstances on the day of delivery.\n\nThank you for your patience, understanding, and cooperation.\n\nSincerely,\nChina Eastern Airlines`;
  let html = cbsPlainTextEmailHtml(escapeHtml(text)).replaceAll('<p>', '<p style="margin:0 0 16px;">');
  const emphasized = chinese
    ? ['关于配送时间：', '中国东方航空']
    : ['Regarding Delivery Time:', 'China Eastern Airlines'];
  for (const phrase of emphasized) {
    const escapedPhrase = escapeHtml(phrase);
    html = html.replace(escapedPhrase, `<strong>${escapedPhrase}</strong>`);
  }
  html = `<div style="font-family:Arial,'Microsoft YaHei',sans-serif;font-size:15px;line-height:1.75;letter-spacing:0.15px;color:#222;">${html}</div>`;
  return { emailContext:{...record,template:'adcShippingUpdateEmail',worldTracerFileNumber:fileNumber}, subject, text, html };
}
function fedexShippingUpdateEmail(record, fileNumber, trackingNumber, shippingAddress = '') {
  const escapeHtml = (value) => String(value || '').replace(/[&<>"']/g, (character) => ({ '&':'&amp;', '<':'&lt;', '>':'&gt;', '"':'&quot;', "'":'&#39;' }[character]));
  const chinese = cbsEmailIsChinese(record);
  const subject = chinese ? `行李配送通知 – WorldTracer 案件编号：${fileNumber}` : `Baggage Delivery Notification – WorldTracer Reference: ${fileNumber}`;
  const tracking = sanitizeCbsText(trackingNumber, 160).toUpperCase();
  const address = sanitizeCbsText(shippingAddress, 300);
  const text = chinese
    ? `尊敬的旅客：\n\n您好！\n\n我们通知您，您的行李已通过 FedEx 安排寄出${address ? '，并将配送至以下地址：' : '。'}\n\nWorldTracer 案件编号：${fileNumber}\nFedEx Tracking Number：${tracking}${address ? `\n配送地址：${address}` : ''}\n\n您可以使用上述 FedEx Tracking Number 查询最新配送进度。\n\n请留意后续配送情况${address ? '，并确保上述地址可以正常接收行李' : ''}。\n\n${address ? '如您发现配送地址有误，或配送过程中有任何问题' : '如配送过程中有任何问题'}，请尽快回复此邮件与我们联系。\n\n感谢您的耐心与配合。\n\n此致\n中国东方航空`
    : `Dear Passenger,\n\nWe would like to inform you that your baggage has been shipped via FedEx${address ? ' and will be delivered to the following address:' : '.'}\n\nWorldTracer Reference Number: ${fileNumber}\nFedEx Tracking Number: ${tracking}${address ? `\nDelivery Address: ${address}` : ''}\n\nYou may use the FedEx tracking number above to check the latest delivery status of your baggage.\n\nPlease monitor the delivery status${address ? ' and ensure that the above address is available to receive your baggage' : ''}.\n\n${address ? 'If you notice any issues with the delivery address or experience any problems with the delivery' : 'If you experience any problems with the delivery'}, please reply to this email as soon as possible.\n\nThank you for your patience and cooperation.\n\nSincerely,\nChina Eastern Airlines`;
  const htmlText = text.replace(fileNumber, escapeHtml(fileNumber)).replace(tracking, escapeHtml(tracking)).replace(address, escapeHtml(address));
  return { emailContext:{...record,template:'fedexShippingUpdateEmail',worldTracerFileNumber:fileNumber}, subject, text, html: cbsPlainTextEmailHtml(htmlText) };
}

function airportPickupClosureEmail(record, fileNumber) {
  const reference = String(fileNumber || '').replace(/[&<>"']/g, (character) => ({ '&':'&amp;', '<':'&lt;', '>':'&gt;', '"':'&quot;', "'":'&#39;' }[character]));
  const chinese = cbsEmailIsChinese(record);
  const subject = chinese ? `行李案件结案通知 – WorldTracer 案件编号：${fileNumber}` : `Baggage Case Closure Notification – WorldTracer Reference: ${fileNumber}`;
  const text = chinese
    ? `尊敬的旅客：\n\n您好！\n\n我们确认您的行李已于机场领取完毕。\n\nWorldTracer 案件编号：${fileNumber}\n\n由于您的行李已成功领取，本次行李案件现已结案（Closed），我们将不再对该案件进行后续追踪。\n\n如您对本次行李案件仍有任何问题，请回复此邮件与我们联系。\n\n感谢您的耐心与配合，也再次对行李问题给您的旅程带来的不便表示歉意。\n\n此致\n中国东方航空`
    : `Dear Passenger,\n\nWe confirm that your baggage has been successfully picked up at the airport.\n\nWorldTracer Reference Number: ${fileNumber}\n\nAs your baggage has been successfully collected, your baggage case is now closed, and no further tracing action is required.\n\nIf you have any remaining questions regarding this baggage case, please reply to this email and contact us.\n\nThank you for your patience and cooperation. We sincerely apologize again for any inconvenience caused by the baggage issue.\n\nSincerely,\nChina Eastern Airlines`;
  return { emailContext:{...record,template:'airportPickupClosureEmail',worldTracerFileNumber:fileNumber}, subject, text, html: cbsPlainTextEmailHtml(text.replace(fileNumber, reference)) };
}

function passengerPaidShippingEmail(record, fileNumber) {
  const reference = String(fileNumber || '').replace(/[&<>"']/g, (character) => ({ '&':'&amp;', '<':'&lt;', '>':'&gt;', '"':'&quot;', "'":'&#39;' }[character]));
  const chinese = cbsEmailIsChinese(record);
  const subject = chinese ? `行李配送通知 – WorldTracer 案件编号：${fileNumber}` : `Baggage Shipping Notification – WorldTracer Reference: ${fileNumber}`;
  const text = chinese
    ? `尊敬的旅客：\n\n您好！\n\n我们通知您，您的行李已按照您所提供的配送方式安排寄出。\n\nWorldTracer 案件编号：${fileNumber}\n\n由于本次配送方式由您提供，请您通过相应的承运商或配送服务查询后续运输及配送进度。\n\n行李交付给您所指定的承运商后，如有运输延误、配送状态或其他与运输相关的问题，请直接与相应承运商联系。\n\n感谢您的耐心与配合。\n\n此致\n中国东方航空`
    : `Dear Passenger,\n\nWe would like to inform you that your baggage has been shipped using the shipping method provided by you.\n\nWorldTracer Reference Number: ${fileNumber}\n\nAs the shipping method was provided by you, please check the shipment and delivery status directly with the applicable carrier or delivery service.\n\nOnce the baggage has been handed over to your designated carrier, please contact the carrier directly regarding any shipping delays, delivery status, or other transportation-related matters.\n\nThank you for your patience and cooperation.\n\nSincerely,\nChina Eastern Airlines`;
  return { emailContext:{...record,template:'passengerPaidShippingEmail',worldTracerFileNumber:fileNumber}, subject, text, html: cbsPlainTextEmailHtml(text.replace(fileNumber, reference)) };
}

// The passenger's final destination is not LAX, so the report is filed with the final carrier.
function finalDestinationReportEmail(record) {
  const chinese = cbsEmailIsChinese(record);
  const subject = chinese ? '关于您的行李事故申报' : 'Regarding Your Baggage Report';
  const text = chinese
    ? `尊敬的旅客：\n\n对于此次行李问题给您带来的不便，我们深表歉意。\n\n经核实，由于您的最终目的地并非洛杉矶国际机场（LAX），请您在抵达最终目的地后，联系当地承运航空公司的行李服务部门，办理正式的行李事故申报手续（File a Baggage Report），以便相关部门进行后续调查及处理。\n\n请您妥善保管行李牌（Bag Tag）、登机牌及其他相关旅行凭证，并在办理申报时提供上述资料。\n\n再次对给您带来的不便表示诚挚的歉意，感谢您的理解与配合。\n\n中国东方航空公司`
    : `Dear Passenger,\n\nWe sincerely apologize for the inconvenience caused by your baggage issue.\n\nAs your final destination is not Los Angeles International Airport (LAX), please contact the baggage service office of your final operating carrier upon arrival at your final destination to file an official baggage report for further investigation and assistance.\n\nPlease retain your baggage tags, boarding passes, and any other relevant travel documents, as they may be required when filing your report.\n\nOnce again, we sincerely apologize for the inconvenience and appreciate your understanding and cooperation.\n\nChina Eastern Airlines`;
  return { emailContext:{...record,template:'finalDestinationReportEmail'}, subject, text, html: cbsPlainTextEmailHtml(text) };
}

function lostBaggageUpdateEmail(record, fileNumber) {
  const reference = String(fileNumber || '').replace(/[&<>"']/g, (character) => ({ '&':'&amp;', '<':'&lt;', '>':'&gt;', '"':'&quot;', "'":'&#39;' }[character]));
  const chinese = cbsEmailIsChinese(record);
  const subject = chinese ? `【请勿回复 】行李遗失案件通知 – WorldTracer 案件编号：${fileNumber}` : `[DO NOT REPLY] Lost Baggage Case Notification – WorldTracer Reference: ${fileNumber}`;
  const text = chinese
    ? `尊敬的旅客：\n\n您好！\n\n我们非常遗憾地通知您，经过持续查询与追踪，目前仍未能找到您的行李。您的行李案件现已由延误行李（Delayed Baggage）转为遗失行李（Lost Baggage）案件。\n\nWorldTracer 案件编号：${fileNumber}\n\n对于行李遗失给您的旅程带来的不便，我们深表歉意。\n\n后续我们将根据遗失行李案件的处理流程继续跟进。如您在案件转为 Lost 后 7 天内仍未收到我们的进一步通知，请发送邮件至 laxllmu@chinaeastern-usa.com 与我们联系，以便我们进一步跟进您的案件。\n\n此邮件为系统自动发送，请勿直接回复此邮件。\n\n感谢您的耐心与理解。\n\n此致\n中国东方航空`
    : `Dear Passenger,\n\nWe regret to inform you that despite our continued tracing efforts, we have not been able to locate your baggage. Your baggage case has now been changed from a Delayed Baggage case to a Lost Baggage case.\n\nWorldTracer Reference Number: ${fileNumber}\n\nWe sincerely apologize for the inconvenience caused by the loss of your baggage.\n\nWe will continue to follow up on your case in accordance with the lost baggage handling process. If you have not received any further updates from us within 7 days after your case was changed to Lost, please contact us at laxllmu@chinaeastern-usa.com so that we can further follow up on your case.\n\nThis is an automatically generated email. Please do not reply to this message.\n\nThank you for your patience and understanding.\n\nSincerely,\nChina Eastern Airlines`;
  return { emailContext:{...record,template:'lostBaggageUpdateEmail',worldTracerFileNumber:fileNumber}, subject, text, html: cbsPlainTextEmailHtml(text.replace(fileNumber, reference)) };
}

function adcShippingUpdateEmail(record, fileNumber) {
  const escapeHtml = (value) => String(value || '').replace(/[&<>"']/g, (character) => ({ '&':'&amp;', '<':'&lt;', '>':'&gt;', '"':'&quot;', "'":'&#39;' }[character]));
  const chinese = cbsEmailIsChinese(record);
  const subject = chinese ? `行李配送通知 – WorldTracer 案件编号：${fileNumber}` : `Baggage Delivery Notification – WorldTracer Reference: ${fileNumber}`;
  const text = chinese
    ? `尊敬的旅客：\n\n您好！\n\n现通知您，您的行李已完成相关处理并安排配送，将送至您在行李案件中所提供的地址。\n\n关于配送时间：\n\n行李交付配送后，将由第三方配送服务负责后续运输。受当地配送方式及实际运营情况影响，我们无法提供实时配送进度，也无法查询、确认或预估具体送达时间。实际送达时间可能根据当日配送安排、交通状况及其他实际情况有所调整，敬请耐心等待。\n\n感谢您的耐心、理解与配合。\n\n此致\n中国东方航空`
    : `Dear Passenger,\n\nWe are writing to inform you that your baggage has been processed and dispatched for delivery to the address provided in your baggage report.\n\nRegarding Delivery Time:\n\nOnce the baggage has been handed over for delivery, the delivery will be handled by a third-party delivery service. Due to local delivery procedures and operational conditions, we are unable to provide real-time delivery updates or confirm or estimate a specific delivery time. The actual delivery time may vary depending on the delivery schedule, traffic conditions, and other operational circumstances on the day of delivery.\n\nThank you for your patience, understanding, and cooperation.\n\nSincerely,\nChina Eastern Airlines`;
  let html = cbsPlainTextEmailHtml(escapeHtml(text)).replaceAll('<p>', '<p style="margin:0 0 16px;">');
  const emphasized = chinese
    ? ['关于配送时间：', '中国东方航空']
    : ['Regarding Delivery Time:', 'China Eastern Airlines'];
  for (const phrase of emphasized) {
    const escapedPhrase = escapeHtml(phrase);
    html = html.replace(escapedPhrase, `<strong>${escapedPhrase}</strong>`);
  }
  html = `<div style="font-family:Arial,'Microsoft YaHei',sans-serif;font-size:15px;line-height:1.75;letter-spacing:0.15px;color:#222;">${html}</div>`;
  return { emailContext:{...record,template:'adcShippingUpdateEmail',worldTracerFileNumber:fileNumber}, subject, text, html };
}
function fedexShippingUpdateEmail(record, fileNumber, trackingNumber, shippingAddress = '') {
  const escapeHtml = (value) => String(value || '').replace(/[&<>"']/g, (character) => ({ '&':'&amp;', '<':'&lt;', '>':'&gt;', '"':'&quot;', "'":'&#39;' }[character]));
  const chinese = cbsEmailIsChinese(record);
  const subject = chinese ? `行李配送通知 – WorldTracer 案件编号：${fileNumber}` : `Baggage Delivery Notification – WorldTracer Reference: ${fileNumber}`;
  const tracking = sanitizeCbsText(trackingNumber, 160).toUpperCase();
  const address = sanitizeCbsText(shippingAddress, 300);
  const text = chinese
    ? `尊敬的旅客：\n\n您好！\n\n我们通知您，您的行李已通过 FedEx 安排寄出${address ? '，并将配送至以下地址：' : '。'}\n\nWorldTracer 案件编号：${fileNumber}\nFedEx Tracking Number：${tracking}${address ? `\n配送地址：${address}` : ''}\n\n您可以使用上述 FedEx Tracking Number 查询最新配送进度。\n\n请留意后续配送情况${address ? '，并确保上述地址可以正常接收行李' : ''}。\n\n${address ? '如您发现配送地址有误，或配送过程中有任何问题' : '如配送过程中有任何问题'}，请尽快回复此邮件与我们联系。\n\n感谢您的耐心与配合。\n\n此致\n中国东方航空`
    : `Dear Passenger,\n\nWe would like to inform you that your baggage has been shipped via FedEx${address ? ' and will be delivered to the following address:' : '.'}\n\nWorldTracer Reference Number: ${fileNumber}\nFedEx Tracking Number: ${tracking}${address ? `\nDelivery Address: ${address}` : ''}\n\nYou may use the FedEx tracking number above to check the latest delivery status of your baggage.\n\nPlease monitor the delivery status${address ? ' and ensure that the above address is available to receive your baggage' : ''}.\n\n${address ? 'If you notice any issues with the delivery address or experience any problems with the delivery' : 'If you experience any problems with the delivery'}, please reply to this email as soon as possible.\n\nThank you for your patience and cooperation.\n\nSincerely,\nChina Eastern Airlines`;
  const htmlText = text.replace(fileNumber, escapeHtml(fileNumber)).replace(tracking, escapeHtml(tracking)).replace(address, escapeHtml(address));
  return { emailContext:{...record,template:'fedexShippingUpdateEmail',worldTracerFileNumber:fileNumber}, subject, text, html: cbsPlainTextEmailHtml(htmlText) };
}

function buildCbsFlightRoute(body) {
  const rows = Array.isArray(body.flightRows) ? body.flightRows : [];
  const normalizedRows = rows.map((row) => ({
    flightNo: sanitizeCbsText(row?.flightNo, 20).toUpperCase(),
    flightDate: sanitizeCbsText(row?.flightDate, 20).toUpperCase(),
    origin: sanitizeCbsText(row?.origin, 20).toUpperCase(),
    destination: sanitizeCbsText(row?.destination, 20).toUpperCase()
  })).filter((row) => row.flightNo || row.flightDate || row.origin || row.destination);
  if (normalizedRows.length) {
    return normalizedRows.map((row) => [row.flightNo, row.flightDate, row.origin, row.destination].filter(Boolean).join(' ')).join(' / ');
  }
  return sanitizeCbsText(body.flightRoute, 240).toUpperCase();
}

function buildCbsContentsRows(body) {
  const rows = Array.isArray(body.contentsRows) ? body.contentsRows : [];
  return rows.map((row) => ({
    category: sanitizeCbsText(row?.category, 80),
    description: sanitizeCbsText(row?.description, 300)
  })).filter((row) => row.category || row.description);
}

function cbsContentsText(rows) {
  return rows.map((row) => [row.category, row.description].filter(Boolean).join(': ')).join(' / ');
}


function cbsEmailErrorMessage(err) {
  const message = err?.message || 'Email send failed';
  if (/insufficient permission|insufficient authentication scopes|forbidden|permission/i.test(message)) {
    return 'Gmail insufficient permission. Please regenerate GOOGLE_REFRESH_TOKEN/GMAIL_REFRESH_TOKEN using get-token.js with gmail.send scope, then redeploy/restart.';
  }
  return message;
}

function cbsPdfLines(record) {
  return [
    ['Case Type', record.caseType],
    ['Status', record.status],
    ['Passenger name', record.passengerName],
    ['Email', record.email],
    ['Phone', record.phone],
    ['Origin', record.departureOrigin],
    ['Flight routing', record.flightRoute],
    ['Baggage tag number', record.bagTag],
    ['Destination on Bags', record.destinationOnBags],
    ...PirDelivery.fields(record, record.language),
    ['Bag description', record.ahlBagDescription || record.dprBagInfo],
    ['Bag type', record.ahlBagType || record.dprBagType],
    ['Contents / inner damage', record.ahlContents || record.dprInnerDamage]
  ];
}



function sanitizeCbsAttachments(value) {
  const list = Array.isArray(value) ? value : [];
  const maxAttachments = 65;
  const maxTotalBytes = 22 * 1024 * 1024;
  let totalBytes = 0;
  return list.slice(0, maxAttachments).map((item, index) => {
    const filename = sanitizeCbsText(item?.filename, 120) || `attachment-${index + 1}`;
    const mimeType = sanitizeCbsText(item?.mimeType, 120) || 'application/octet-stream';
    const contentBase64 = String(item?.contentBase64 || '').replace(/\s/g, '');
    if (!/^[A-Za-z0-9+/]*={0,2}$/.test(contentBase64)) return null;
    const bytes = Math.floor((contentBase64.length * 3) / 4);
    totalBytes += bytes;
    if (totalBytes > maxTotalBytes) return null;
    const attachmentType = sanitizeCbsText(item?.attachmentType, 40);
    return { filename, mimeType, contentBase64, attachmentType, ...(Number.isInteger(item?.bagNumber) ? {bagNumber:item.bagNumber} : {}) };
  }).filter(Boolean);
}


function missingRequiredCbsAttachmentTypes(attachments = [], caseType = 'AHL', evidenceVersion = 0) {
  const uploadedTypes = new Set(attachments.map((item) => String(item.attachmentType || '').trim().toLowerCase()));
  return (evidenceVersion === 1 ? (caseType === 'DPR' ? ['boardingpass', 'bagtag', 'damagephoto', 'tagonbag'] : ['boardingpass', 'bagtag']) : ['boardingpass','bagtag']).filter((type) => !uploadedTypes.has(type));
}



function sanitizeCbsDiscordAttachmentName(attachment = {}, index = 0) {
  const rawType = sanitizeCbsText(attachment.attachmentType, 40).toLowerCase() || 'document';
  const safeType = rawType.replace(/[^a-z0-9_-]/gi, '_') || 'document';
  const fallback = `cbs-${safeType}-${index + 1}`;
  const original = sanitizeCbsText(attachment.filename, 120) || fallback;
  return String(original).replace(/[^a-z0-9_.-]/gi, '_').slice(0, 80) || fallback;
}

// Discord takes at most 10 files and (on this server's boost level) about 10 MB per message,
// so attachments go out in several messages when needed.
const DISCORD_UPLOAD_BYTES = Number(process.env.DISCORD_UPLOAD_BYTES || 9.5 * 1024 * 1024);
function discordFileBatches(files = []) {
  const batches = [];
  let current = [], size = 0;
  for (const file of files) {
    const bytes = file?.attachment?.length || 0;
    if (bytes > DISCORD_UPLOAD_BYTES) throw new Error(`Attachment ${file.name || ''} is larger than Discord allows (about ${Math.round(DISCORD_UPLOAD_BYTES / 1048576)} MB). Please use a smaller file.`);
    if (current.length && (current.length >= 10 || size + bytes > DISCORD_UPLOAD_BYTES)) { batches.push(current); current = []; size = 0; }
    current.push(file);
    size += bytes;
  }
  if (current.length) batches.push(current);
  return batches;
}

function buildCbsDiscordAttachmentFiles(attachments = []) {
  if (!Array.isArray(attachments)) return [];
  return attachments
    .map((attachment, index) => {
      const contentBase64 = String(attachment?.contentBase64 || '').replace(/\s/g, '');
      if (!contentBase64) return null;
      return {
        attachment: Buffer.from(contentBase64, 'base64'),
        name: sanitizeCbsDiscordAttachmentName(attachment, index)
      };
    })
    .filter(Boolean);
}

async function sendCbsAttachmentsToDiscord(record, attachments = [], pdfBuffer = null) {
  const files = buildCbsDiscordAttachmentFiles(attachments);
  if (pdfBuffer?.length) {
    files.unshift({ attachment: pdfBuffer, name: 'baggage-report.pdf' });
  }
  if (!files.length) return { sent: false, reason: 'No CBS attachments to post.' };
  const channelId = String(record?.caseType || '').toUpperCase() === 'DPR'
    ? CBS_DAMAGED_DISCORD_CHANNEL_ID
    : CBS_DELAYED_LOST_DISCORD_CHANNEL_ID;
  const channel = await client.channels.fetch(channelId);
  if (!channel) throw new Error('Discord channel not found. Please retry.');
  const attachmentCounts = attachments.reduce((counts, attachment) => {
    const type = sanitizeCbsText(attachment?.attachmentType, 40) || 'document';
    counts[type] = (counts[type] || 0) + 1;
    return counts;
  }, {});
  const summary = Object.entries(attachmentCounts).map(([type, count]) => `${type}: ${count}`).join(' / ') || '—';
  const content = [
      'CBS baggage case attachments',
      `Passenger: ${record.passengerName || '—'}`,
      `Bag tag: ${record.bagTag || '—'}`,
      `Type: ${record.caseType || '—'}`,
      `Files: PDF report + ${summary}`
    ].join('\n');
  const batches = discordFileBatches(files);
  for (let index = 0; index < batches.length; index += 1) {
    await channel.send({
      content: index === 0 ? content : `CBS baggage case attachments (continued ${index + 1}/${batches.length})`,
      files: batches[index]
    });
  }
  return { sent: true, channelId, fileCount: files.length };
}

async function sendDprWorldTracerUpdateToDiscord(record, fileNumber) {
  if (String(record?.caseType || '').trim().toUpperCase() !== 'DPR') {
    return { sent: false, reason: 'Discord WorldTracer updates are only sent for DPR cases.' };
  }
  const channel = await client.channels.fetch(CBS_DAMAGED_DISCORD_CHANNEL_ID);
  if (!channel?.isTextBased()) {
    return { sent: false, reason: 'DPR Discord channel was not found or is not text based.' };
  }
  await channel.send({
    content: [
      `<@&${CBS_DPR_WORLDTRACER_DISCORD_ROLE_ID}>`,
      'DPR WorldTracer update',
      `Passenger Name: ${sanitizeCbsText(record.passengerName, 160) || '—'}`,
      `Bag Tag: ${sanitizeCbsText(record.bagTag, 160) || '—'}`,
      `Email: ${sanitizeCbsText(record.email, 160) || '—'}`,
      `Phone: ${sanitizeCbsText(record.phone, 80) || '—'}`,
      `WorldTracer File #: ${sanitizeCbsText(fileNumber, 120) || '—'}`
    ].join('\n'),
    allowedMentions: { parse: [], roles: [CBS_DPR_WORLDTRACER_DISCORD_ROLE_ID] }
  });
  return { sent: true, channelId: CBS_DAMAGED_DISCORD_CHANNEL_ID };
}

async function sendUpcomingRushToDiscord(record, updateEvent) {
  const fields = new Map(updateEvent?.fields || []);
  const channel = await client.channels.fetch(CBS_UPCOMING_RUSH_DISCORD_CHANNEL_ID);
  if (!channel?.isTextBased()) {
    throw new Error('Upcoming Rush Discord channel was not found or is not text based.');
  }
  await channel.send({
    content: [
      '**Upcoming Rush**',
      `Passenger: ${sanitizeCbsText(record?.passengerName, 160) || '—'}`,
      `WorldTracer: ${sanitizeCbsText(record?.worldTracerFileNumber, 120).toUpperCase() || '—'}`,
      `Original bag tag: ${sanitizeCbsText(record?.bagTag, 160).toUpperCase() || '—'}`,
      `Rush flight: ${fields.get('Rush Flight') || '—'}`,
      `Rush date: ${fields.get('Rush Date') || '—'}`,
      `Rush tag: ${fields.get('Rush Tag') || '—'}`
    ].join('\n')
  });
  return { sent: true, channelId: CBS_UPCOMING_RUSH_DISCORD_CHANNEL_ID };
}

async function sendRushBagToDiscord(record = {}) {
  const worldTracerFileNumber = sanitizeCbsText(record.worldTracerFileNumber, 120).toUpperCase();
  const flightRows = Array.isArray(record.flightRows) ? record.flightRows : [];
  if (!flightRows.some((flight) => sanitizeCbsText(flight?.flightNumber, 40).toUpperCase().replace(/\s+/g, '') === 'MU586')) {
    return { sent: false, reason: 'RUSH itinerary does not include MU586.' };
  }
  const channel = await client.channels.fetch(CBS_RUSH_BAG_DISCORD_CHANNEL_ID);
  if (!channel?.isTextBased()) throw new Error('Rush Bag Discord channel was not found or is not text based.');
  const itinerary = flightRows.map((flight) => [
    sanitizeCbsText(flight?.flightDate, 40) || '—',
    sanitizeCbsText(flight?.flightNumber, 40).toUpperCase() || '—',
    `${sanitizeCbsText(flight?.from, 40).toUpperCase() || '—'} → ${sanitizeCbsText(flight?.to, 40).toUpperCase() || '—'}`
  ].join(' | '));
  await channel.send({
    content: [
      '**RUSH BAG**',
      ...(worldTracerFileNumber ? [`WorldTracer File Number: ${worldTracerFileNumber}`] : []),
      `Original Tag Number: ${sanitizeCbsText(record.originalTagNumber, 120).toUpperCase() || '—'}`,
      `RUSH Tag Number: ${sanitizeCbsText(record.rushTagNumber, 120).toUpperCase() || '—'}`,
      'RUSH Itinerary:',
      ...itinerary.map((segment) => `• ${segment}`)
    ].join('\n')
  });
  return { sent: true, channelId: CBS_RUSH_BAG_DISCORD_CHANNEL_ID };
}

async function addRushBagDiscordResult(result, record) {
  try {
    result.discord = await sendRushBagToDiscord(record);
  } catch (err) {
    result.discordError = err?.message || 'Rush Bag Discord notification failed.';
    console.error('CBS Rush Bag Discord notification error:', err);
  }
  return result;
}

function addDuplicateRushBagDiscordResult(result) {
  result.discord = { sent:false, reason:'This linked RUSH already exists and was previously notified.' };
  return result;
}

let rushBagWriteQueue = Promise.resolve();

function withRushBagWriteLock(operation) {
  const pending = rushBagWriteQueue.then(operation, operation);
  rushBagWriteQueue = pending.catch(() => {});
  return pending;
}

async function saveLinkedRushBag(record, { keepExisting = false } = {}) {
  return withRushBagWriteLock(async () => {
    const existing = await getCbsWorldTracerCases();
    const linked = findLinkedRushBagRecords(existing, record);
    if (!linked.length) {
      const saved = await appendCbsWorldTracerCase(record);
      return addRushBagDiscordResult({ created:true, record:saved }, saved);
    }

    // A bag form knows less than the case, so it leaves a case that is already there as it is.
    if (keepExisting) return addDuplicateRushBagDiscordResult({ created:false, updated:false, record:linked[0] });

    // Original and RUSH tags identify one logical RUSH across every workflow.
    // Update every historically linked sheet record instead of appending another
    // case, and never emit a second Discord notification for that logical RUSH.
    let saved = record;
    for (const current of linked) {
      const result = await updateCbsWorldTracerCase(current.rowNumbers, {
        ...record,
        createdAt:current.createdAt || record.createdAt
      });
      if (result.record) saved = result.record;
    }
    return addDuplicateRushBagDiscordResult({
      created:false,
      updated:true,
      linkedRecordsUpdated:linked.length,
      record:saved
    });
  });
}

async function matchBagRoomUnloadCasesForRush(rushBag = {}) {
  const originalTag = normalizedCbsLinkTag(rushBag.originalTagNumber);
  if (!originalTag) return [];
  const rows = await getCbsUnresolvedBaggageCases({ includeResolved: true });
  const matches = rows.filter((row) => !row.resolvedAt
    && [row.status, row.bagType].some((value) => String(value || '').trim().toLowerCase() === 'not load bags')
    && normalizedCbsLinkTag(row.bagTag) === originalTag);
  const matched = [];
  for (const row of matches) {
    if (rushBag.worldTracerFileNumber) {
      await updateCbsUnresolvedBaggageWorldTracer(row.rowNumber, rushBag.worldTracerFileNumber, 'Rush Bag automation');
    }
    const linked = await updateCbsUnresolvedBaggageRush(row.rowNumber, {
      originalTagNumber:rushBag.originalTagNumber,
      rushTagNumber:rushBag.rushTagNumber
    }, 'Rush Bag automation', row);
    cbsUnresolvedRushTagCache.set(String(row.rowNumber), rushBag.rushTagNumber);
    const closed = await closeBagRoomUnloadRushCase(linked.record || row, rushBag.rushTagNumber, 'Rush Bag automation');
    matched.push({ ...(closed?.record || linked.record || row), worldTracerFileNumber:rushBag.worldTracerFileNumber || row.worldTracerFileNumber });
  }
  return matched;
}

// Outbound rush bags saved in Baggage or LBS Add Baggage also get their Rush Bag case and
// Discord notice. The bag itself is already saved, so a failure here is only reported.
async function linkOutboundRushBag(result, bag) {
  const record = outboundRushBagRecord(bag);
  if (!record) return result;
  try {
    result.rushBag = await saveLinkedRushBag(record, { keepExisting:true });
    await matchBagRoomUnloadCasesForRush(result.rushBag.record);
  } catch (err) {
    result.rushBagError = err?.message || 'Rush Bag case save failed.';
    console.error('Outbound rush Rush Bag case error:', err);
  }
  return result;
}

function isBagRoomUnloadRow(row = {}) {
  return [row.status, row.bagType].some((value) => String(value || '').trim().toLowerCase() === 'not load bags');
}

// A Bag Room Unload bag whose status became Rush has left the bag room, so its
// case closes automatically instead of staying in Open Case with a "Rush" status.
async function closeBagRoomUnloadRushCase(row, rushTagNumber, updatedBy = '') {
  if (!row || row.resolvedAt || !isBagRoomUnloadRow(row)) return null;
  const tag = sanitizeCbsText(rushTagNumber || row.rushTagNumber, 120).toUpperCase();
  if (!tag) return null;
  const by = sanitizeCbsText(updatedBy, 160) || 'System';
  return resolveCbsUnresolvedBaggageCase(row.rowNumber, 'on-hand-rush', `AUTO CLOSE | Status changed to Rush | Rush Tag: ${tag} | Updated by: ${by}`, by);
}

async function closeRushedBagRoomUnloadCases(rows = []) {
  let closed = 0;
  for (const row of rows) {
    const rushTagNumber = row.rushTagNumber || cbsUnresolvedRushTagCache.get(String(row.rowNumber));
    if (!row.resolvedAt && isBagRoomUnloadRow(row) && String(rushTagNumber || '').trim()) {
      await closeBagRoomUnloadRushCase(row, rushTagNumber, 'System');
      closed++;
    }
  }
  return closed;
}

async function closeExpiredBagRoomUnloadCases(rows = [], today = todayIsoUtc()) {
  const todayTime = Date.parse(`${today}T00:00:00Z`);
  const expired = rows.filter((row) => {
    if (row.resolvedAt || !/^\d{4}-\d{2}-\d{2}$/.test(String(row.flightDate || ''))) return false;
    const bagRoom = [row.status, row.bagType].some((value) => String(value || '').trim().toLowerCase() === 'not load bags');
    const timeLimitReleased = Boolean(String(row.worldTracerFileNumber || '').trim()
      || String(row.rushTagNumber || '').trim()
      || String(row.resolution || '').trim().toLowerCase() === 'on-hand-rush'
      || (row.updateEvents || []).some((event) => ['worldtracer', 'pvg', 'on-hand-rush'].includes(String(event?.key || '').trim().toLowerCase())));
    const ageDays = Math.floor((todayTime - Date.parse(`${row.flightDate}T00:00:00Z`)) / 86400000);
    return bagRoom && !timeLimitReleased && ageDays >= 4;
  });
  for (const row of expired) {
    await resolveCbsUnresolvedBaggageCase(row.rowNumber, 'expired', 'AUTO CLOSE | 4-day Bag Room limit reached', 'System');
  }
  return expired.length;
}

async function runBagRoomUnloadExpiration() {
  const rows = await getCbsUnresolvedBaggageCases({ includeResolved:true });
  const rushed = await closeRushedBagRoomUnloadCases(rows);
  return (await closeExpiredBagRoomUnloadCases(rushed ? await getCbsUnresolvedBaggageCases({ includeResolved:true }) : rows)) + rushed;
}

const bagRoomUnloadAlertInFlight = new Map();
const bagRoomUnloadAlertCompleted = new Set();
const bagRoomUnloadAlertStatusChecked = new Set();
let bagRoomUnloadAlertStateLoaded = false;
const BAG_ROOM_UNLOAD_ALERT_ENABLED = String(process.env.BAG_ROOM_UNLOAD_ALERT_ENABLED || '').toLowerCase() === 'true';

async function persistBagRoomUnloadAlertState() {
  try {
    await writeBagRoomUnloadAlertState({ sentDates:[...bagRoomUnloadAlertCompleted] });
    return true;
  } catch (err) {
    // Persistence is only an optimization. Gmail sent history is checked on a
    // cold start, so a Drive state failure must not fail an already sent email.
    console.error('Bag Room Unload sent-state save error:', err);
    return false;
  }
}

async function loadBagRoomUnloadAlertStateOnce() {
  if (bagRoomUnloadAlertStateLoaded) return;
  const state = await readBagRoomUnloadAlertState();
  (state.sentDates || []).forEach((date) => bagRoomUnloadAlertCompleted.add(date));
  bagRoomUnloadAlertStateLoaded = true;
}

async function bagRoomUnloadNoticeWasSent(isoDate = todayIsoUtc()) {
  await loadBagRoomUnloadAlertStateOnce();
  if (bagRoomUnloadAlertCompleted.has(isoDate)) return true;
  if (bagRoomUnloadAlertStatusChecked.has(isoDate)) return false;
  bagRoomUnloadAlertStatusChecked.add(isoDate);
  const subject = bagRoomUnloadNotice(isoDate, []).subject;
  let sent;
  try { sent = await hasSentBagRoomUnloadAlertEmail(subject); }
  // Gmail did not answer: the next read asks again instead of showing the button all day.
  catch (err) { bagRoomUnloadAlertStatusChecked.delete(isoDate); throw err; }
  if (!sent) return false;
  bagRoomUnloadAlertCompleted.add(isoDate);
  await persistBagRoomUnloadAlertState();
  return true;
}

async function notifyBagRoomUnloadAfterCc(syInfo, isoDate) {
  if (!BAG_ROOM_UNLOAD_ALERT_ENABLED) return { sent:false, disabled:true, reason:'Bag Room Unload email alerts are temporarily disabled.' };
  const ccComplete = syInfo?.crewApis?.steps?.some((step) => step.key === 'cc' && step.complete);
  if (!ccComplete || String(syInfo?.flightNo || '').toUpperCase() !== 'MU586' || isoDate !== todayIsoUtc()) {
    return { sent:false, reason:'Flight is not today’s MU586 in CC status.' };
  }
  await loadBagRoomUnloadAlertStateOnce();
  if (bagRoomUnloadAlertCompleted.has(isoDate)) return { sent:false, duplicate:true };
  if (bagRoomUnloadAlertInFlight.has(isoDate)) return bagRoomUnloadAlertInFlight.get(isoDate);
  const pending = (async () => {
    const rows = await getCbsUnresolvedBaggageCases({ includeResolved:true });
    const tags = [...new Set(rows.filter((row) => {
      const visible = !row.resolvedAt || ['other', 'email'].includes(String(row.resolution || '').toLowerCase());
      const bagRoom = [row.status, row.bagType].some((value) => String(value || '').trim().toLowerCase() === 'not load bags');
      return visible && bagRoom && row.flightDate === isoDate;
    }).map((row) => sanitizeCbsText(row.bagTag, 80).toUpperCase()).filter(Boolean))];
    if (tags.length < 5) return { sent:false, reason:'Fewer than five Bag Room Unload bags today.', count:tags.length };
    const flightDate = isoDateToLogDateParts(isoDate)?.date || String(syInfo.flightDate || '').slice(0, 5).toUpperCase();
    const subject = `东航洛杉矶MU586/${flightDate}不正常行李运输信息`;
    const text = [
      '各位同事：', '您好！',
      `关于东航洛杉矶 MU586/${flightDate} 航班不正常行李情况，由于洛杉矶机场行李分拣系统处理滞后，部分托运行李未能及时完成分拣及装机，未能随原航班正常运输。`,
      '', '具体涉及的行李牌号码请参见如下：', '', ...tags, '',
      '烦请相关部门协助关注并做好后续行李运输及交接工作。', '感谢配合！', '中国东方航空', '洛杉矶站'
    ].join('\n');
    return sendBagRoomUnloadAlertEmail({ subject, text });
  })();
  bagRoomUnloadAlertInFlight.set(isoDate, pending);
  try {
    const result = await pending;
    if (result.sent) {
      bagRoomUnloadAlertCompleted.add(isoDate);
      if (!await persistBagRoomUnloadAlertState()) result.statePersistence = 'gmail-history';
    }
    return result;
  } finally { bagRoomUnloadAlertInFlight.delete(isoDate); }
}

function todaysBagRoomUnloadTags(rows, isoDate = todayIsoUtc()) {
  return [...new Set(rows.filter((row) => {
    const visible = !row.resolvedAt || ['other', 'email'].includes(String(row.resolution || '').toLowerCase());
    const bagRoom = [row.status, row.bagType].some((value) => String(value || '').trim().toLowerCase() === 'not load bags');
    return visible && bagRoom && row.flightDate === isoDate;
  }).map((row) => sanitizeCbsText(row.bagTag, 80).toUpperCase()).filter(Boolean))];
}

function bagRoomUnloadNotice(isoDate, tags) {
  const flightDate = isoDateToLogDateParts(isoDate)?.date || '';
  return {
    subject:`MU586/${flightDate}行李未装运通知`,
    text:[
      '各位好：', '',
      `请注意，以下行李可能因以下原因未能随今日 MU586 航班一同装运：`, '',
      '- 机场行李分拣延误；',
      '- 达美航空（Delta）Check-in/Carry-on 行李未能及时完成分拣；',
      '- 联程转运行李未能及时交运；',
      '- 达美航空 Check-in/Carry-on 行李已由旅客提取。', '',
      ...tags, '',
      '请相关人员留意，并及时关注后续行李状态及更新信息。', '',
      '如有进一步消息，我们将及时通知。', '',
      '谢谢。'
    ].join('\n')
  };
}

async function sendLostBaggageUpdateToDiscord(fileNumber) {
  const channel = await client.channels.fetch(CBS_DELAYED_LOST_DISCORD_CHANNEL_ID);
  if (!channel?.isTextBased()) return { sent: false, reason: 'Delayed/lost baggage Discord channel was not found or is not text based.' };
  await channel.send({
    content: [`<@&${CBS_LOST_DISCORD_ROLE_ID}>`, '⚠️ BAGGAGE CASE – LOST', '', `WorldTracer Ref: ${sanitizeCbsText(fileNumber, 120) || '—'}`, '', 'Baggage has not been located and the case has been updated from DELAYED → LOST.', '', 'Passenger has been notified by email'].join('\n'),
    allowedMentions: { parse: [], roles: [CBS_LOST_DISCORD_ROLE_ID] }
  });
  return { sent: true, channelId: CBS_DELAYED_LOST_DISCORD_CHANNEL_ID };
}

function sanitizeContactAttachments(value, maxFileMb = 8, maxTotalMb = 22) {
  const input = Array.isArray(value) ? value : [];
  const maxFileBytes = maxFileMb * 1024 * 1024;
  let totalBytes = 0;
  return input.slice(0, 10).map((item, index) => {
    const contentBase64 = String(item?.contentBase64 || '').replace(/\s/g, '');
    if (!contentBase64 || !/^[A-Za-z0-9+/]*={0,2}$/.test(contentBase64)) return null;
    const bytes = Buffer.byteLength(contentBase64, 'base64');
    totalBytes += bytes;
    if (bytes > maxFileBytes || totalBytes > maxTotalMb * 1024 * 1024) return null;
    return {
      filename: sanitizeCbsText(item?.filename, 120) || `attachment-${index + 1}`,
      mimeType: sanitizeCbsText(item?.mimeType, 120) || 'application/octet-stream',
      contentBase64
    };
  }).filter(Boolean);
}

async function sendContactFormToDiscord(record, attachments) {
  const channel = await client.channels.fetch(CONTACT_FORM_DISCORD_CHANNEL_ID);
  if (!channel?.isTextBased()) throw new Error('Contact form Discord channel was not found or is not text based.');
  const large = largeAttachments.split(buildCbsDiscordAttachmentFiles(attachments), DISCORD_UPLOAD_BYTES);
  const batches = discordFileBatches(large.files);
  const content = record.language === 'en'
    ? [`<@&${CONTACT_FORM_DISCORD_ROLE_ID}>`, '**Misconnection Passenger Assistance Request**', `Date: ${record.date}`, `Name: ${record.name}`, `Seat number: ${record.seatNumber}`, `Passport number: ${record.ticketNumber}`, `Email: ${record.email}`, `Mobile Number: ${record.phone}`, `Attachments: ${record.attachmentNames || 'None'}`]
    : [`<@&${CONTACT_FORM_DISCORD_ROLE_ID}>`, '**未能衔接后续航班旅客协助请求**', `日期：${record.date}`, `姓名：${record.name}`, `座位号：${record.seatNumber}`, `护照号：${record.ticketNumber}`, `电子邮箱：${record.email}`, `手机号码：${record.phone}`, `附件：${record.attachmentNames || '无'}`];
  await channel.send({
    content: content.join('\n'),
    files: batches[0] || [],
    allowedMentions: { parse: [], roles: [CONTACT_FORM_DISCORD_ROLE_ID] }
  });
  for (let index = 1; index < batches.length; index += 1) {
    await channel.send({ content: `Attachments (continued ${index + 1}/${batches.length})`, files: batches[index], allowedMentions: { parse: [] } });
  }
  for (const text of largeAttachments.messages(large.links)) await channel.send({ content: text, allowedMentions: { parse: [] } });
  return { sent: true, channelId: CONTACT_FORM_DISCORD_CHANNEL_ID, fileCount: batches.flat().length + large.links.length };
}

async function sendWrongBaggageFormToDiscord(record, attachments) {
  const channel = await client.channels.fetch(WRONG_BAGGAGE_DISCORD_CHANNEL_ID);
  if (!channel?.isTextBased()) throw new Error('CBS attachments Discord channel was not found or is not text based.');
  await channel.send({
    content: [
      '**Wrong Baggage Pick-up Report / 误取行李申报**',
      `Name / 姓名: ${record.name}`,
      `Seat number / 座位号: ${record.seatNumber}`,
      `Baggage tag / 行李牌号码: ${record.bagTagNumber}`,
      `Email / 电子邮箱: ${record.email}`,
      `Mobile number / 手机号码: ${record.phone}`,
      `Additional information / 其他信息: ${record.additionalInformation || '—'}`,
      `Language / 语言: ${record.language}`
    ].join('\n'),
    files: buildCbsDiscordAttachmentFiles(attachments),
    allowedMentions: { parse: [] }
  });
  return { sent: true, channelId: WRONG_BAGGAGE_DISCORD_CHANNEL_ID, fileCount: attachments.length };
}

app.post('/wrong-baggage-submissions', async (req, res) => {
  try {
    const body = req.body || {};
    const record = {
      submittedAt: new Date().toISOString(),
      name: sanitizeCbsText(body.name, 160),
      seatNumber: sanitizeCbsText(body.seatNumber, 20).toUpperCase(),
      bagTagNumber: sanitizeCbsText(body.bagTagNumber, 40).toUpperCase(),
      email: sanitizeCbsText(body.email, 160).toLowerCase(),
      phone: sanitizeCbsText(body.phone, 80),
      additionalInformation: sanitizeCbsText(body.additionalInformation, 1000),
      language: sanitizeCbsText(body.language, 5) === 'en' ? 'en' : 'zh'
    };
    if (!record.name || !record.seatNumber || !record.bagTagNumber || !record.phone || !isValidEmail(record.email)) {
      return res.status(400).json({ error: 'Name, seat number, baggage tag number, valid email, and mobile number are required.' });
    }
    const attachments = sanitizeContactAttachments(body.attachments);
    if (!attachments.length) return res.status(400).json({ error: 'At least one baggage photo is required.' });
    if ((Array.isArray(body.attachments) ? body.attachments.length : 0) !== attachments.length || attachments.some((item) => !String(item.mimeType).startsWith('image/'))) {
      return res.status(400).json({ error: 'Upload up to 10 images, no more than 8 MB each and 22 MB total.' });
    }
    await appendWrongBaggageSubmission(record);
    let email = null;
    let emailError = '';
    try {
      email = await sendWrongBaggageCaseEmail({ passengerEmail: record.email, language: record.language });
    } catch (mailErr) {
      emailError = cbsEmailErrorMessage(mailErr);
      console.error('Wrong baggage passenger email error:', mailErr);
    }
    let discord = null;
    let discordError = '';
    try {
      discord = await sendWrongBaggageFormToDiscord(record, attachments);
    } catch (discordErr) {
      discordError = discordErr?.message || 'Discord notification failed.';
      console.error('Wrong baggage Discord notification error:', discordErr);
    }
    return res.status(201).json({ created: true, record, email, emailError, discord, discordError });
  } catch (err) {
    console.error('Wrong baggage form submission error:', err);
    return res.status(500).json({ error: 'The form could not be submitted. Please try again or contact a staff member.' });
  }
});

app.post('/contact-form-submissions', async (req, res) => {
  try {
    const body = req.body || {};
    const date = sanitizeCbsText(body.date, 10);
    const name = sanitizeCbsText(body.name, 160);
    const seatNumber = sanitizeCbsText(body.seatNumber, 20).toUpperCase();
    const flightNo = sanitizeCbsText(body.flightNo, 20).toUpperCase();
    if (flightNo && !/^MU\d{3,4}$/.test(flightNo)) return res.status(400).json({ error: 'Invalid flight number.' });
    const ticketNumber = sanitizeCbsText(body.ticketNumber, 40);
    const email = sanitizeCbsText(body.email, 160).toLowerCase();
    const phone = sanitizeCbsText(body.phone, 80);
    const language = sanitizeCbsText(body.language, 5) === 'en' ? 'en' : 'zh';
    if (!/^\d{4}-\d{2}-\d{2}$/.test(date)) return res.status(400).json({ error: 'A valid date is required.' });
    if (!name || !seatNumber || !ticketNumber || !phone || !isValidEmail(email)) return res.status(400).json({ error: 'Name, seat number, passport number, valid email, and mobile number are required.' });
    const attachments = sanitizeContactAttachments(body.attachments, 30, 90);
    if ((Array.isArray(body.attachments) ? body.attachments.length : 0) !== attachments.length) {
      return res.status(400).json({ error: 'Use no more than 10 attachments, no more than 90 MB total, and no file larger than 30 MB.' });
    }
    const record = {
      submittedAt: new Date().toISOString(), date, name, flightNo, seatNumber, ticketNumber, email, phone, language,
      attachmentNames: attachments.map((attachment) => attachment.filename).join(', ')
    };
    const discord = await sendContactFormToDiscord(record, attachments);
    return res.status(201).json({created:true, discord});
  } catch (err) {
    console.error('Contact form submission error:', err);
    return res.status(500).json({ error: 'The form could not be submitted. Please try again or contact a staff member.' });
  }
});

app.get('/miss-connection-report', async (req, res) => {
  try {
    const rows = await getContactFormSubmissions();
    return res.json({ rows, source: 'sheet' });
  } catch (err) {
    console.error('Miss connection report error:', err);
    return res.status(500).json({ error: err?.message || 'Miss connection report lookup failed.' });
  }
});

function buildCbsUpdateFields(update = {}) {
  const type = sanitizeCbsText(update.type, 40).toLowerCase();
  if(type==='passenger'){
    let passengerPatch;try{passengerPatch=CbsReport.normalizePassenger(update);}catch{return null;}
    return {passengerPatch,updateEvent:{key:'passenger',title:'Passenger information updated',fields:[['Passenger Name',passengerPatch.passengerName],['Email',passengerPatch.email],['Phone',passengerPatch.phone],['Ticket Number',passengerPatch.ticketNumber]]}};
  }
  if(type==='delivery'){
    // updateCbsCase refuses a DPR case: the stored case decides that, not the request.
    let deliveryPatch;try{if(!update.deliveryPreference)throw new Error('Select a collection / delivery method');deliveryPatch=PirDelivery.normalize({...update,caseType:''});}catch(error){return {error:error.message};}
    const fields=PirDelivery.fields(deliveryPatch).filter(([key])=>key!=='Instructions');
    return {deliveryPatch,updateEvent:{key:'delivery',title:'Delivery information updated',fields}};
  }
  if(type==='baggage'){
    let bags;try{bags=CbsReport.normalizeBags(update.bagIdentifications);}catch{return null;}
    return {baggagePatch:{bagIdentifications:bags,bagTag:normalizeCbsBagTags(bags.map(b=>b.tag))},updateEvent:{key:'baggage',title:'Baggage information updated',fields:[['Bags',String(bags.length)]]}};
  }
  if (!['upcoming_rush', 'upcoming_rush_delete', 'record-pnr', 'record-tkt', 'worldtracer', 'worldtracer_internal', 'requested_bags', 'email', 'comment', 'rush', 'location', 'shipping', 'lost', 'final_destination', 'closed', 'reopen'].includes(type)) return null;
  const comment = sanitizeCbsText(update.comment, 500);
  if (type === 'record-pnr' || type === 'record-tkt') {
    const recordType = type.slice(-3).toUpperCase();
    const record = sanitizeCbsRecord(update.record, 5000);
    if (!record.trim()) return null;
    return { status:'', replaceEventKey:type, updateNote:`RECORD ${recordType}`, updateEvent:{ key:type, title:`Record - ${recordType}`, fields:[[ `Record - ${recordType}`, record ]] } };
  }
  if (type === 'upcoming_rush_delete') return { deleteEventKey:'upcoming_rush' };
  if (type === 'upcoming_rush') {
    const rushFlight = sanitizeCbsText(update.rushFlight, 40).toUpperCase();
    const rushDate = sanitizeCbsText(update.rushDate, 40);
    const rushTagNumber = sanitizeCbsText(update.rushTagNumber, 80).toUpperCase();
    if (!rushFlight || !/^\d{4}-\d{2}-\d{2}$/.test(rushDate) || !isValidRushBagTag(rushTagNumber)) return null;
    return { status:'Upcoming Rush', replaceEventKey:'upcoming_rush', updateNote:`UPCOMING RUSH | Rush Flight: ${rushFlight} | Rush Date: ${rushDate} | Rush Tag: ${rushTagNumber}`, updateEvent:{ key:'upcoming_rush', title:'Upcoming Rush', fields:[['Rush Flight', rushFlight], ['Rush Date', rushDate], ['Rush Tag', rushTagNumber]] } };
  }
  if (type === 'comment') {
    if (!comment) return null;
    return { status:'', updateNote:`COMMENT | Comment: ${comment}`, updateEvent:{ key:'comment', title:'Comment', fields:[['Comment', comment]] } };
  }
  if (type === 'worldtracer' || type === 'worldtracer_internal') {
    const fileNumber = sanitizeCbsText(update.fileNumber || update.worldTracerFileNumber, 120).toUpperCase();
    if (!fileNumber) return null;
    if (type === 'worldtracer_internal') return { status: 'WorldTracer', skipPassengerEmail: true, updateNote: `WORLDTRACER - INTERNAL | File number: ${fileNumber}`, updateEvent: { key: 'worldtracer', title: 'WorldTracer - Internal', fields: [['File Number', fileNumber], ['Passenger Email', 'Not sent (internal update)']] } };
    return { status: 'WorldTracer', updateNote: `WORLDTRACER | File number: ${fileNumber}`, updateEvent: { key: 'worldtracer', title: 'Update WorldTracer', fields: [['File Number', fileNumber]] } };
  }
  if (type === 'requested_bags') {
    const fromStation = sanitizeCbsText(update.fromStation, 120).toUpperCase();
    if (!fromStation) return null;
    return { status: 'Requested Bags', updateNote: `REQUESTED BAGS | From station: ${fromStation}`, updateEvent: { key: 'requested_bags', title: 'Requested Bags', fields: [['From Station', fromStation]] } };
  }
  if (type === 'email') {
    const emailAction = sanitizeCbsText(update.emailAction, 80);
    if (emailAction === 'pickup_wrong_bags') return { status:'Email - Pick up Wrong bags', updateNote:'EMAIL | Pick up Wrong bags', updateEvent:{ key:'email', title:'Pick up Wrong bags', fields:[['Email To', 'Passenger email on file']] } };
    if (emailAction === 'baggage_picked_up_by_another_passenger') return { status:'Email - Reason: Baggage Picked Up by Another Passenger', updateNote:'EMAIL | Reason: Baggage Picked Up by Another Passenger', updateEvent:{ key:'email', title:'Reason: Baggage Picked Up by Another Passenger', fields:[['Email To', 'Passenger email on file']] } };
    if (emailAction === 'baggage_open_by_customs') return { status:'Email - Explanation - Baggage Open by Custom', updateNote:'EMAIL | Explanation - Baggage Open by Custom', updateEvent:{ key:'email', title:'Explanation - Baggage Open by Custom', fields:[['Email To', 'Passenger email on file']] } };
    if (emailAction === 'require_open_bag_authorization_pvg') return { status:'Email - Sent authorization form to passenger', updateNote:'EMAIL | Sent authorization form to passenger', updateEvent:{ key:'email', title:'Sent authorization form to passenger', fields:[['Email To', 'Passenger email on file'], ['Attachment', 'Letter of Authorization.pdf']] } };
    if (emailAction === 'address_confirm_request') return { status:'Email - Address Confirm Request', updateNote:'EMAIL | Address Confirm Request Email', updateEvent:{ key:'email', title:'Address Confirm Request Email', fields:[['Email To', 'Passenger email on file']] } };
    if (emailAction === 'baggage_pickup_delivery_method_confirmation') return { status:'Email - Baggage Pick-Up / Delivery Method Confirmation', updateNote:'EMAIL | Baggage Pick-Up / Delivery Method Confirmation', updateEvent:{ key:'email', title:'Baggage Pick-Up / Delivery Method Confirmation', fields:[['Email To', 'Passenger email on file']] } };
    if (emailAction === 'baggage_transfer_status_eta') {
      const estimatedArrivalTime = sanitizeCbsText(update.estimatedArrivalTime, 40);
      if (!/^\d{4}-\d{2}-\d{2}$/.test(estimatedArrivalTime)) return null;
      return { status:'Email - Baggage Transfer Status Update - ETA', updateNote:`EMAIL | Baggage transfer status update - ETA | Estimated arrival date: ${estimatedArrivalTime}`, updateEvent:{ key:'email', title:'Baggage transfer status update - ETA', fields:[['Estimated Arrival Time', estimatedArrivalTime]] } };
    }
    if (emailAction === 'contact_pax_pickup_bags') return { status: 'Email - Pick-up Bags - available', updateNote: 'EMAIL | Pick-up Bags - available', updateEvent: { key:'email', title:'Pick-up Bags - available', fields:[['Email To', 'Passenger email on file']] } };
    if (emailAction === 'pickup_bags_future_available') {
      const availableDate = sanitizeCbsText(update.availableDate, 40);
      if (!/^\d{4}-\d{2}-\d{2}$/.test(availableDate)) return null;
      return { status:'Email - Pick-up Bags - future available', updateNote:`EMAIL | Pick-up Bags - future available | Available date: ${availableDate}`, updateEvent:{ key:'email', title:'Pick-up Bags - future available', fields:[['Available Date', availableDate]] } };
    }
    if (emailAction !== 'sent_open_bag_authorization_to_pvg') return null;
    const emailTo = sanitizeCbsText(update.emailTo, 160).toLowerCase();
    if (!['pd-bag-intl@ceair.com', 'pd-bag-dom@ceair.com'].includes(emailTo)) return null;
    return { status: 'Email - Sent Open Bag Authorization to PVG', updateNote: `EMAIL | Sent Open Bag Authorization to PVG | Email To: ${emailTo}`, updateEvent: { key:'email', title:'Sent Open Bag Authorization to PVG', fields:[['Email To', emailTo], ['Attachment', 'Letter of Authorization']] } };
  }
  if (type === 'rush') {
    const rushTagNumber = sanitizeCbsText(update.rushTagNumber, 80).toUpperCase();
    const rushToWhere = sanitizeCbsText(update.rushToWhere, 120).toUpperCase();
    const worldTracerFileNumber = sanitizeCbsText(update.worldTracerFileNumber, 120).toUpperCase();
    if (!isValidRushBagTag(rushTagNumber) || !rushToWhere) return null;
    return { status: 'Rush', updateNote: `RUSH | Rush tag: ${rushTagNumber} | Rush to: ${rushToWhere}${worldTracerFileNumber ? ` | WorldTracer: ${worldTracerFileNumber}` : ''}${comment ? ` | Comment: ${comment}` : ''}`, updateEvent: { key: 'rush', title: 'Update Rush', fields: [['Rush Tag Number', rushTagNumber], ['Rush To Where', rushToWhere], ...(worldTracerFileNumber ? [['WorldTracer', worldTracerFileNumber]] : []), ...(comment ? [['Comment', comment]] : [])] } };
  }
  if (type === 'location') {
    const location = sanitizeCbsText(update.location, 160).toUpperCase();
    if (!location) return null;
    return { status: 'Bag Location Update', updateNote: `BAG LOCATION UPDATE | Location: ${location}${comment ? ` | Comment: ${comment}` : ''}`, updateEvent: { key: 'location', title: 'Update Bag Location', fields: [['Location', location], ...(comment ? [['Comment', comment]] : [])] } };
  }
  if (type === 'closed') {
    return { status: 'Closed', updateNote: `CASE CLOSE${comment ? ` | Comment: ${comment}` : ''}`, updateEvent: { key: 'closed', title: 'Case Close', fields: comment ? [['Comment', comment]] : [] } };
  }
  if (type === 'lost') {
    return { status: 'Closed - Lost', updateNote: 'LOST BAGGAGE | Case changed from Delayed to Lost and closed', updateEvent: { key: 'lost', title: 'Lost Baggage - Case Closed', fields: [['Status Change', 'DELAYED → LOST'], ['Case Status', 'CLOSED']] } };
  }
  if (type === 'final_destination') {
    return { status: 'Closed - Final Destination make Report', updateNote: 'FINAL DESTINATION MAKE REPORT | Passenger to file the report at the final destination', updateEvent: { key: 'final_destination', title: 'Final Destination make Report', fields: [['Comment', 'Passenger to file the report at the final destination']] }, followUpEvent: { key: 'closed', title: 'Case Closed', fields: [['Comment', 'Final Destination make Report']] } };
  }
  if (type === 'reopen') {
    return { status: 'Open', updateNote: `CASE REOPEN${comment ? ` | Comment: ${comment}` : ''}`, updateEvent: { key: 'reopen', title: 'Case Reopened', fields: comment ? [['Comment', comment]] : [] } };
  }
  const trackingNumber = sanitizeCbsText(update.trackingNumber, 160).toUpperCase();
  const shippingTo = sanitizeCbsText(update.shippingTo, 300);
  const shippingMethods = ['ADC - All Day Courier', 'MBI DELIVERY', 'FedEx Delivery', 'Pick Up at Airport', 'Passenger Pay for Shipping'];
  const shippingMethod = shippingMethods.find((method) => method === sanitizeCbsText(update.shippingMethod, 80));
  // FedEx has no BDO; pages that have not updated yet may still send one.
  const bdo = shippingMethod === 'FedEx Delivery' ? '' : sanitizeCbsText(update.bdo, 160).toUpperCase();
  const needsBdo = ['ADC - All Day Courier', 'MBI DELIVERY'].includes(shippingMethod);
  if (!shippingMethod || (shippingMethod === 'FedEx Delivery' && !trackingNumber) || (needsBdo && !bdo)) return null;
  const airportPickup = shippingMethod === 'Pick Up at Airport';
  return { status: airportPickup ? 'Closed - Pick Up at Airport' : 'Closed - Shipping', updateNote: `SHIPPING | Method: ${shippingMethod}${trackingNumber ? ` | Tracking: ${trackingNumber}` : ''} | Ship to: ${shippingTo}${bdo ? ` | BDO: ${bdo}` : ''}${comment ? ` | Comment: ${comment}` : ''}`, replaceEventKey:'shipping', updateEvent: { key: 'shipping', title: airportPickup ? 'Airport Pick Up' : 'Shipping', status:'Shipping', fields: [['Shipping Method', shippingMethod], ...(trackingNumber ? [['Tracking Number', trackingNumber]] : []), ['Ship To', shippingTo], ...(bdo ? [['BDO', bdo]] : []), ...(comment ? [['Comment', comment]] : [])] }, followUpEvent: { key:'closed', title:'Case Closed', fields:[['Comment', 'shipped']] } };
}

function normalizedCbsLinkTag(value) {
  return sanitizeCbsText(value, 120).toUpperCase().replace(/[\s-]+/g, '');
}

async function syncUpcomingRushOnHand(record, updateEvent, updatedBy = '') {
  const rushTag = new Map(updateEvent?.fields || []).get('Rush Tag');
  const normalizedTag = normalizedCbsLinkTag(rushTag);
  const worldTracerFileNumber = sanitizeCbsText(record?.worldTracerFileNumber, 120).toUpperCase();
  if (!normalizedTag || !worldTracerFileNumber) return [];
  const rows = await getCbsUnresolvedBaggageCases();
  const matches = rows.filter((row) => !row.resolvedAt && normalizedCbsLinkTag(row.bagTag) === normalizedTag);
  return Promise.all(matches.map((row) => updateCbsUnresolvedBaggageWorldTracer(row.rowNumber, worldTracerFileNumber, updatedBy)));
}

async function finishUpcomingRushUpdate(record, updateEvent, updatedBy) {
  // The case is already saved. Independent downstream services must not hold
  // its acknowledgement open or turn a successful save into a failed update.
  const tasks = [
    Promise.resolve().then(() => syncUpcomingRushOnHand(record, updateEvent, updatedBy))
      .then((onHandMatches) => ({ onHandMatches }))
      .catch((error) => {
        console.error('CBS Upcoming Rush On-hand match error:', error);
        return { onHandMatchError:error?.message || 'On-hand matching failed.' };
      }),
    Promise.resolve().then(() => sendUpcomingRushToDiscord(record, updateEvent))
      .then((discord) => ({ discord }))
      .catch((error) => {
        console.error('CBS Upcoming Rush Discord notification error:', error);
        return { discordError:error?.message || 'Upcoming Rush Discord notification failed.' };
      })
  ];
  const completion = Promise.all(tasks).then((results) => {
    broadcastCbsRefresh('/cbs-upcoming-rush');
    return Object.assign({ followUpPending:false }, ...results);
  });
  let timeout;
  try {
    return await Promise.race([
      completion,
      new Promise((resolve) => { timeout = setTimeout(() => resolve({ followUpPending:true }), 2000); })
    ]);
  } finally {
    clearTimeout(timeout);
  }
}

async function syncOnHandWorldTracerToRushBag(record, updatedBy = '') {
  const originalTag = normalizedCbsLinkTag(record?.bagTag);
  const worldTracerFileNumber = sanitizeCbsText(record?.worldTracerFileNumber, 120).toUpperCase();
  if (!originalTag || !worldTracerFileNumber) return [];
  const rushBags = await getCbsWorldTracerCases();
  const matches = rushBags.filter((rushBag) => normalizedCbsLinkTag(rushBag.originalTagNumber) === originalTag
    && sanitizeCbsText(rushBag.worldTracerFileNumber, 120).toUpperCase() !== worldTracerFileNumber);
  return Promise.all(matches.map((rushBag) => updateCbsWorldTracerCase(rushBag.rowNumbers, {
    ...rushBag,
    worldTracerFileNumber,
    updatedBy
  })));
}



app.get('/cbs-missing-bags', async (req, res) => {
  try {
    const result = await getCbsMissingBagReports({ sync:false, forceRefresh:req.query.refresh === '1' });
    return res.json(result);
  } catch (err) {
    console.error('CBS missing bag report error:', err);
    return res.status(500).json({ error: err?.message || 'CBS missing bag report failed' });
  }
});

// Keep report actions on the collection URL. Some production proxies only
// forward the configured /cbs-missing-bags path and return an HTML 404 for
// action suffixes such as /:rowNumber/acknowledge.
app.post('/cbs-missing-bags', async (req, res) => {
  try {
    const action = sanitizeCbsText(req.body?.action, 40).toLowerCase();
    const identifier = sanitizeCbsText(req.body?.identifier || req.body?.rowNumber, 120);
    if (!identifier) return res.status(400).json({ error: 'Missing bag identifier is required' });
    if (action === 'link-rush') {
      const worldTracerFileNumber = sanitizeCbsText(req.body?.worldTracerFileNumber, 120).toUpperCase();
      await markCbsMissingBagCase(identifier, worldTracerFileNumber ? `RUSH ${worldTracerFileNumber}` : 'RUSH');
      return res.json({ linked:true, worldTracerFileNumber });
    }
    if (action !== 'acknowledge') return res.status(400).json({ error: 'A valid missing bag action is required' });
    const result = await acknowledgeCbsMissingBag(identifier);
    if (result.notFound) return res.status(404).json({ error: 'Missing bag row not found' });
    return res.json(result);
  } catch (err) {
    console.error('CBS missing bag action error:', err);
    return res.status(500).json({ error: err?.message || 'CBS missing bag action failed' });
  }
});

app.post('/cbs-email', async (req, res) => {
  try {
    const emailAction = sanitizeCbsText(req.body?.emailAction, 80);
    if (emailAction === 'sent_open_bag_authorization_to_pvg') {
      const emailTo = sanitizeCbsText(req.body?.emailTo, 160).toLowerCase();
      if (!['pd-bag-intl@ceair.com', 'pd-bag-dom@ceair.com'].includes(emailTo)) return res.status(400).json({ error:'A valid PVG email address is required' });
      const attachments = sanitizeCbsAttachments(req.body?.attachments);
      if (attachments.length !== 1) return res.status(400).json({ error:'A signed Letter of Authorization attachment is required' });
      const message = signedOpenBagAuthorizationToPvgEmail({});
      const email = await sendCbsCaseEmail({ passengerEmail:emailTo, subject:message.subject, html:message.html, emailContext:message.emailContext, text:message.text, attachments, ccOperations:false });
      return res.json({ sent:true, email });
    }
    if (emailAction === 'contact_pax_pickup_bags') {
      const passengerEmail = sanitizeCbsText(req.body?.passengerEmail, 160).toLowerCase();
      if (!isValidEmail(passengerEmail)) return res.status(400).json({ error:'A valid passenger email is required' });
      const record = { language:sanitizeCbsText(req.body?.language, 5) === 'zh' ? 'zh' : 'en' };
      const message = baggagePickupAtLaxEmail(record);
      const email = await sendCbsCaseEmail({ passengerEmail, subject:message.subject, html:message.html, emailContext:message.emailContext, text:message.text, ccOperations:false });
      return res.json({ sent:true, email });
    }
    if (emailAction === 'pickup_wrong_bags') {
      const passengerEmail = sanitizeCbsText(req.body?.passengerEmail, 160).toLowerCase();
      if (!isValidEmail(passengerEmail)) return res.status(400).json({ error:'A valid passenger email is required' });
      const record = { language:sanitizeCbsText(req.body?.language, 5) === 'zh' ? 'zh' : 'en' };
      const message = incorrectBaggagePickupEmail(record);
      const email = await sendCbsCaseEmail({ passengerEmail, subject:message.subject, html:message.html, emailContext:message.emailContext, text:message.text, ccOperations:false });
      return res.json({ sent:true, email });
    }
    if (emailAction === 'baggage_picked_up_by_another_passenger') {
      const passengerEmail = sanitizeCbsText(req.body?.passengerEmail, 160).toLowerCase();
      if (!isValidEmail(passengerEmail)) return res.status(400).json({ error:'A valid passenger email is required' });
      const record = { language:sanitizeCbsText(req.body?.language, 5) === 'zh' ? 'zh' : 'en' };
      const message = baggagePickedUpByAnotherPassengerEmail(record);
      const email = await sendCbsCaseEmail({ passengerEmail, subject:message.subject, html:message.html, emailContext:message.emailContext, text:message.text, ccOperations:false });
      return res.json({ sent:true, email });
    }
    if (emailAction === 'baggage_open_by_customs') {
      const passengerEmail = sanitizeCbsText(req.body?.passengerEmail, 160).toLowerCase();
      if (!isValidEmail(passengerEmail)) return res.status(400).json({ error:'A valid passenger email is required' });
      const record = { language:sanitizeCbsText(req.body?.language, 5) === 'zh' ? 'zh' : 'en' };
      const message = baggageInspectionExplanationEmail(record);
      const email = await sendCbsCaseEmail({ passengerEmail, subject:message.subject, html:message.html, emailContext:message.emailContext, text:message.text, ccOperations:false });
      return res.json({ sent:true, email });
    }
    if (['pickup_bags_future_available', 'baggage_transfer_status_eta', 'address_confirm_request', 'baggage_pickup_delivery_method_confirmation', 'require_open_bag_authorization_pvg'].includes(emailAction)) {
      const passengerEmail = sanitizeCbsText(req.body?.passengerEmail, 160).toLowerCase();
      const worldTracerFileNumber = sanitizeCbsText(req.body?.worldTracerFileNumber, 120).toUpperCase();
      const language = sanitizeCbsText(req.body?.language, 5) === 'zh' ? 'zh' : 'en';
      if (!isValidEmail(passengerEmail) || !worldTracerFileNumber) return res.status(400).json({ error:'A valid passenger email and WorldTracer file number are required' });
      const record = { worldTracerFileNumber, language };
      let message;
      if (emailAction === 'pickup_bags_future_available') {
        const availableDate = sanitizeCbsText(req.body?.availableDate, 40);
        if (!/^\d{4}-\d{2}-\d{2}$/.test(availableDate)) return res.status(400).json({ error:'A valid available date is required' });
        message = baggageFuturePickupAtLaxEmail(record, availableDate);
      } else if (emailAction === 'baggage_transfer_status_eta') {
        const estimatedArrivalTime = sanitizeCbsText(req.body?.estimatedArrivalTime, 40);
        if (!/^\d{4}-\d{2}-\d{2}$/.test(estimatedArrivalTime)) return res.status(400).json({ error:'A valid estimated arrival date is required' });
        message = rushToLaxInformationEmail(record, worldTracerFileNumber, estimatedArrivalTime);
      } else if (emailAction === 'address_confirm_request') {
        message = addressConfirmRequestEmail(record);
      } else if (emailAction === 'baggage_pickup_delivery_method_confirmation') {
        message = baggagePickupDeliveryMethodConfirmationEmail(record);
      } else {
        message = openBagAuthorizationPvgEmail(record);
      }
      const authorizationForm = emailAction === 'require_open_bag_authorization_pvg' ? await getCbsOpenBagAuthorizationPdf() : null;
      const email = await sendCbsCaseEmail({ passengerEmail, subject:message.subject, html:message.html, emailContext:message.emailContext, text:message.text, ...(authorizationForm ? { pdfBuffer:authorizationForm.buffer, filename:authorizationForm.name } : {}), ccOperations:false });
      return res.json({ sent:true, email });
    }
    return res.status(400).json({ error:'A valid email subject is required' });
  } catch (err) {
    console.error('CBS standalone email error:', err);
    return res.status(500).json({ error:cbsEmailErrorMessage(err) });
  }
});

app.post('/cbs-missing-bags/sync', async (req, res) => {
  try {
    return res.json(await getCbsMissingBagReports({ sync: true }));
  } catch (err) {
    console.error('CBS missing bag sync error:', err);
    return res.status(500).json({ error: err?.message || 'CBS missing bag sync failed' });
  }
});

app.post('/cbs-missing-bags/:rowNumber/create-case', async (req, res) => {
  try {
    const rowNumber = Number(req.params.rowNumber);
    const report = await getCbsMissingBagReports({ sync:false, forceRefresh:req.query.refresh === '1' });
    const missing = (report.rows || []).find((row) => Number(row.rowNumber) === rowNumber);
    if (!missing) return res.status(404).json({ error: 'Missing bag row not found' });
    if (missing.caseCreatedAt) return res.json({ created: false, record: missing });
    if (!normalizeCbsBagTags(missing.bagTag || req.body?.bagTag)) return res.status(400).json({ error: 'Bag tag is required to create a case' });
    const now = new Date().toISOString();
    const bagTag = normalizeCbsBagTags(missing.bagTag || req.body?.bagTag);
    const record = {
      caseType: 'AHL',
      status: 'Open',
      passengerName: sanitizeCbsText(missing.passengerName, 160) || 'UNKNOWN',
      email: '',
      phone: '',
      ticketNumber: '',
      classOfTravel: '',
      departureOrigin: '',
      language: 'en',
      flightRoute: '',
      bagTag,
      destinationOnBags: sanitizeCbsText(missing.destination, 80).toUpperCase(),
      permanentAddress: '',
      temporaryAddress: '',
      temporaryAddressValidUntil: '',
      addressAvailable: '',
      ahlBagDescription: 'Created from Missing Bag Report',
      ahlBagBrandTag: '',
      ahlBagType: '',
      ahlFeatures: '',
      ahlOtherFeatures: '',
      ahlContents: '',
      dprDamageLevel: '',
      dprBagInfo: '',
      dprBagType: '',
      dprInnerDamage: '',
      contentsRows: [],
      contentsDetails: '',
      issueDate: todayIsoUtc(),
      passengerSignature: '',
      passengerSignatureDataUrl: '',
      damageSketch: '',
      submittedAt: now,
      updatedAt: now,
      updateNote: `Created from Missing Bag Report row ${rowNumber} | Bag tag: ${bagTag}`
    };
    await appendCbsCase(record);
    await markCbsMissingBagCase(rowNumber);
    return res.status(201).json({ created: true, record });
  } catch (err) {
    console.error('CBS missing bag create case error:', err);
    return res.status(500).json({ error: err?.message || 'CBS missing bag case creation failed' });
  }
});


app.post('/cbs-missing-bags/:rowNumber/acknowledge', async (req, res) => {
  try {
    const result = await acknowledgeCbsMissingBag(req.params.rowNumber);
    if (result.notFound) return res.status(404).json({ error: 'Missing bag row not found' });
    return res.json(result);
  } catch (err) {
    console.error('CBS missing bag acknowledge error:', err);
    return res.status(500).json({ error: err?.message || 'CBS missing bag acknowledge failed' });
  }
});

app.post('/cbs-missing-bags/:rowNumber/link-on-hand-rush', async (req, res) => {
  try {
    const worldTracerFileNumber = sanitizeCbsText(req.body?.worldTracerFileNumber, 120).toUpperCase();
    await markCbsMissingBagCase(req.params.rowNumber, worldTracerFileNumber ? `RUSH ${worldTracerFileNumber}` : 'RUSH');
    return res.json({ linked:true, worldTracerFileNumber });
  } catch (err) {
    console.error('CBS missing bag On-hard link error:', err);
    return res.status(500).json({ error:err?.message || 'Missing bag On-hard link failed' });
  }
});


function parseCbsPdf417(rawValue = '') {
  const rawScan = String(rawValue || '').trim();
  const flightMatch = matchMuFlight(rawScan);
  if (!flightMatch) throw Object.assign(new Error('Flight not found.'), { code:'SCAN_FORMAT' });
  if (!flightMatch.supported) {
    const err = new Error('wrong flight');
    err.code = 'WRONG_FLIGHT';
    err.flight = flightMatch.number;
    throw err;
  }

  const detailMatch = rawScan.match(/(?:^|\D)(0*INF|0*\d{1,3}[A-Z])(\d{3,4})\b/i);
  if (!detailMatch) throw Object.assign(new Error('Seat/BN segment not found.'), { code:'SCAN_FORMAT' });
  const seatToken = detailMatch[1].toUpperCase();
  const normalizedSeatToken = seatToken.replace(/^0+/, '');
  const isInfant = normalizedSeatToken === 'INF';
  const seat = isInfant ? 'INF' : seatToken.replace(/^0+(?=\d)/, '');
  return {
    flight: flightMatch.number,
    seat,
    bn: detailMatch[2],
    rawScan,
    isInfant
  };
}

function parseRecordPdf417(rawValue = '') {
  const rawScan = String(rawValue || '').trim();
  const flightMatch = matchMuFlight(rawScan);
  if (!flightMatch?.supported) {
    const err = new Error('wrong flight');
    err.code = 'WRONG_FLIGHT';
    throw err;
  }
  const detailMatch = rawScan.match(/(?:^|\D)(0*INF|0*\d{1,3}[A-Z])(\d{3,4})\b/i);
  if (!detailMatch) throw new Error('Seat/BN segment not found.');
  const seatToken = detailMatch[1].toUpperCase();
  return {
    flight: `MU${flightMatch.number.replace(/^0+/, '')}`,
    seat: seatToken.replace(/^0+(?=\d)/, ''),
    bn: detailMatch[2],
    rawScan
  };
}

function sanitizeTransit240AttachmentName(name, index) {
  const fallback = `transit-240-${index + 1}.jpg`;
  return String(name || fallback).replace(/[^a-z0-9_.-]/gi, '_').slice(0, 80) || fallback;
}

function buildTransit240DiscordFiles(attachments = []) {
  if (!Array.isArray(attachments)) return [];
  return attachments
    .map((file, index) => {
      const data = String(file?.data || '').trim();
      if (!data) return null;
      return {
        attachment: Buffer.from(data, 'base64'),
        name: sanitizeTransit240AttachmentName(file?.name, index)
      };
    })
    .filter(Boolean);
}

function formatTransit240Date(value) {
  const match = String(value || '').match(/^(\d{4})-(\d{2})-(\d{2})$/);
  if (!match) return String(value || '').trim() || '—';
  return `${Number(match[2])}/${Number(match[3])}/${match[1]}`;
}

async function sendTransit240ToDiscord(record) {
  const channel = await client.channels.fetch(TRANSIT_240_DISCORD_CHANNEL_ID);
  if (!channel) return { sent: false, reason: 'Discord channel not found.' };
  const itinerary = Array.isArray(record.itinerary) ? record.itinerary : [];
  const itineraryDates = Array.isArray(record.itineraryDates) ? record.itineraryDates : [];
  const embed = {
    color: 0x2ecc71,
    title: '240 Record',
    fields: [
      { name: 'Flight', value: record.flightNo || '—', inline: true },
      { name: 'BN', value: record.bnNumber || '—', inline: true },
      { name: 'Seat', value: record.seatNumber || '—', inline: true },
      { name: 'Passenger', value: record.passengerName || '—', inline: true },
      { name: 'Passport No.', value: record.passportNumber || '—', inline: true },
      { name: 'Nationality', value: record.nationalityCode || '—', inline: true },
      { name: 'Date of Birth', value: formatTransit240Date(record.birthDate), inline: true },
      { name: 'Passport Exp', value: formatTransit240Date(record.passportExpiry), inline: true },
      { name: 'Leave Date', value: formatTransit240Date(itineraryDates.at(-1)), inline: true },
      { name: 'Itinerary', value: itinerary.length ? itinerary.join(' → ') : '—', inline: false }
    ],
    footer: { text: 'MUFC' }
  };
  const large = largeAttachments.split(buildTransit240DiscordFiles(record.attachments), DISCORD_UPLOAD_BYTES);
  const batches = discordFileBatches(large.files);
  await channel.send({ embeds: [embed], files: batches[0] || [] });
  for (let index = 1; index < batches.length; index += 1) {
    await channel.send({ content: `240 Record attachments (continued ${index + 1}/${batches.length})`, files: batches[index] });
  }
  for (const text of largeAttachments.messages(large.links)) await channel.send({ content: text, allowedMentions: { parse: [] } });
  return { sent: true, channelId: TRANSIT_240_DISCORD_CHANNEL_ID };
}

app.post('/transit-240', async (req, res) => {
  try {
    const flightNo = String(req.body?.flightNo || 'MU586').trim().toUpperCase();
    if (!['MU586', 'MU578'].includes(flightNo)) return res.status(400).json({ error: 'Choose MU586 or MU578.' });
    const record = {
      flightNo,
      passengerName: String(req.body?.passengerName || '').trim(),
      seatNumber: String(req.body?.seatNumber || '').trim().toUpperCase(),
      bnNumber: String(req.body?.bnNumber || '').trim(),
      // The app sends these two; the web page and older app versions do not.
      passportNumber: String(req.body?.passportNumber || '').trim().toUpperCase().slice(0, 20),
      birthDate: String(req.body?.birthDate || '').trim().slice(0, 10),
      nationalityCode: String(req.body?.nationalityCode || '').trim().toUpperCase(),
      passportExpiry: String(req.body?.passportExpiry || '').trim(),
      itinerary: Array.isArray(req.body?.itinerary) ? req.body.itinerary.map((value) => String(value || '').trim().toUpperCase()).filter(Boolean) : [],
      itineraryDates: Array.isArray(req.body?.itineraryDates) ? req.body.itineraryDates.map((value) => String(value || '').trim()).filter(Boolean) : [],
      agent: String(req.body?.agent || '').trim(),
      attachments: Array.isArray(req.body?.attachments) ? req.body.attachments.map((file) => ({
        name: String(file?.name || '').trim(),
        type: String(file?.type || '').trim(),
        data: String(file?.data || '').trim()
      })).filter((file) => file.data) : []
    };
    if (!record.passengerName || !record.seatNumber || !record.bnNumber || !record.nationalityCode || !record.passportExpiry || record.itinerary.length < 3) {
      return res.status(400).json({ error: 'Missing required 240 transit fields.' });
    }
    const sizes = record.attachments.map((file) => Buffer.byteLength(file.data, 'base64'));
    if (sizes.some((size) => size > 30 * 1024 * 1024) || sizes.reduce((sum, size) => sum + size, 0) > 90 * 1024 * 1024) {
      return res.status(400).json({ error: 'Attachments can be up to 30 MB each and 90 MB in total.' });
    }
    record.submittedAt = new Date().toISOString();
    const discord = await sendTransit240ToDiscord(record);
    return res.json({ ok:true, submittedAt:record.submittedAt, discord });
  } catch (err) {
    console.error('240 Transit submit failed:', err);
    return res.status(500).json({ error: err?.message || '240 transit submit failed.' });
  }
});

app.use(['/cbs-scan', '/cbs-scan2'], (req, res, next) => {
  const flight = normalizeBoardingFlight(req.query.flightNo || req.body?.flightNo || 'MU586');
  if (!flight) return res.status(400).json({ error: 'Choose MU586, MU9586, MU578 or MU9578.', code: 'WRONG_FLIGHT' });
  return runWithBoardingFlight(flight, next);
});

require('./flightListCache').register(app,flightListCache);
require('./latestSy').register(app,{store:flightDayStore,touch:wait=>etermLog.touch(wait)});
require('./flightDayStore').register(app,{store:flightDayStore,
  syncReports: require('./desktopReportSync').createSync(appendStoredReportRows),
  onUpdate:operationalLogUpdated});

app.get('/boarding-box', async (req, res) => {
  res.setHeader('Cache-Control', 'no-store');
  const flightNo = normalizeSupportedFlight(req.query.flightNo);
  const flightDate = String(req.query.flightDate || '').toUpperCase();
  if (!flightNo || flightDate !== operationalDate()) return res.status(400).json({ error: 'Please select today’s flight.' });
  try {
    if (req.query.refresh === '1') await boardingBoxCache.refresh();
    const box = await boardingBoxCache.read(flightNo, flightDate);
    if (!box) return res.status(404).json({ error: 'No SY and BND found for the selected flight.' });
    return res.json(box);
  } catch (error) {
    console.error('Boarding BOX failed:', error);
    return res.status(503).json({ error: 'Unable to load BOX. Please refresh.' });
  }
});

require('./boardingBoxStream').registerBoardingBoxStream(app, {cache:boardingBoxCache});

app.get('/cbs-scan/live-state', async (req, res) => {
  res.setHeader('Cache-Control', 'no-store');
  try { return res.json(await boardingLive.records(require('./boardingContext').boardingFlight(), boardingDate(req))); }
  catch (error) { return res.status(503).json({ live: true, error: error.message || 'Live boarding unavailable.' }); }
});

app.get('/cbs-scan/live-stream', async (req, res) => {
  const flight = require('./boardingContext').boardingFlight();
  let unsubscribe;
  let heartbeat;
  let closed = false;
  const close = () => { closed = true; unsubscribe?.(); clearInterval(heartbeat); };
  res.on('close', close);
  try {
    boardingLive.ensure(flight, boardingDate(req));
    if (closed) return;
    res.setHeader('Content-Type', 'text/event-stream');
    res.setHeader('Cache-Control', 'no-cache, no-transform');
    res.setHeader('Connection', 'keep-alive');
    res.setHeader('X-Accel-Buffering', 'no');
    res.flushHeaders?.();
    res.write('retry: 3000\n\n');
    const send = snapshot => {
      // A slow client must reconnect for a full snapshot rather than accumulate
      // an unbounded backlog of passenger data in server memory.
      if (res.writableLength > 1024 * 1024) { close(); res.end(); return; }
      res.write(`id: ${snapshot.revision}\nevent: board\ndata: ${JSON.stringify(snapshot)}\n\n`);
    };
    unsubscribe = boardingLive.subscribe(flight, send, boardingDate(req));
    send(boardingLive.snapshot(flight, boardingDate(req)));
    if (closed) return;
    heartbeat = setInterval(() => {
      if (res.writableLength > 1024 * 1024) { close(); res.end(); }
      else res.write(': keep-alive\n\n');
    }, 15000);
    heartbeat.unref?.();
  } catch (error) {
    close();
    if (!res.headersSent) res.status(503).json({ error: error.message || 'Live boarding unavailable.' });
    else res.end();
  }
});

app.post('/cbs-scan', async (req, res) => {
  const rawScan = req.body?.rawScan || req.body?.raw || req.body?.text || '';
  const selectedFlight = normalizeBoardingFlight(req.query.flightNo || req.body?.flightNo || 'MU586');
  const key = nbrdConfirmations.key(selectedFlight, boardingDate(req), rawScan);
  try {
    const parsed = parseCbsPdf417(req.body?.rawScan || req.body?.raw || req.body?.text || '');
    parsed.nbrdConfirmed = nbrdConfirmations.canBoard(req.body?.confirmationToken, key);
    parsed.nbrdConfirmationDetail = nbrdConfirmations.detail(req.body?.confirmationToken, key);
    parsed.deviceId = req.body?.deviceId;
    parsed.requestId = req.body?.requestId;
    const saved = boardingLive.scan(selectedFlight, parsed, boardingDate(req));
    nbrdConfirmations.consume(req.body?.confirmationToken);
    return res.json({ ok: true, ...saved });
  } catch (err) {
    const status = err?.code === 'DUPLICATE_BN' || err?.code === 'NBRD_MESSAGE' ? 409 : (err?.code === 'WRONG_FLIGHT' ? 400 : (['SHEETS_QUOTA', 'NBRD_UNAVAILABLE'].includes(err?.code) ? 503 : (['SCAN_FORMAT', 'SCAN_ERROR'].includes(err?.code) ? 422 : 500)));
    const confirmation = err?.code === 'NBRD_MESSAGE' ? nbrdConfirmations.warning(key, req.body?.reviewToken, err.detail) : {};
    return res.status(status).json({ ...confirmation, error: err?.message || 'CBS scan save failed', code: err?.code || 'SCAN_ERROR', flight: err?.flight || '', bn: err?.bn || '', detail: err?.detail || '' });
  }
});

app.get('/cbs-scan/nbrd-bns', async (req, res) => {
  try { return res.json({ok:true, rows:boardingLive.nbrdRecords(require('./boardingContext').boardingFlight(), boardingDate(req))}); }
  catch (err) { return res.status(503).json({error:err?.message || 'Unable to load NBRD.'}); }
});

app.post('/cbs-scan/nbrd-bns/resolve', async (req, res) => {
  if (req.body?.resolved !== undefined && typeof req.body.resolved !== 'boolean') return res.status(400).json({error:'Resolved must be true or false.'});
  try { return res.json({ok:true, ...boardingLive.resolve(require('./boardingContext').boardingFlight(), req.body?.bn, req.body?.resolved !== false, boardingDate(req))}); }
  catch (err) { return res.status(err?.code === 'NBRD_NOT_FOUND' ? 404 : 422).json({error:err?.message || 'Unable to resolve NBRD.', code:err?.code}); }
});

app.post('/cbs-scan2', async (req, res) => {
  try {
    const parsed = parseEmergencyBoardScan(req.body?.rawScan || req.body?.raw || req.body?.text || '');
    const saved = boardingLive.scan(require('./boardingContext').boardingFlight(), parsed, boardingDate(req));
    return res.json({ ok: true, ...saved });
  } catch (err) {
    const status = err?.code === 'DUPLICATE_BN' || err?.code === 'NBRD_MESSAGE' ? 409 : (err?.code === 'WRONG_FLIGHT' || err?.code === 'SCAN_FORMAT' ? 400 : (err?.code === 'SHEETS_QUOTA' ? 503 : 422));
    return res.status(status).json({ error: err?.message || 'Emergency scan save failed', code: err?.code || 'SCAN_ERROR', flight: err?.flight || '', bn: err?.bn || '', detail: err?.detail || '' });
  }
});

app.post('/record-scan', async (req, res) => {
  try {
    boardingLive.cleanupIfDue();
    const parsed = parseRecordPdf417(req.body?.rawScan || req.body?.raw || req.body?.text || '');
    const saved = await appendRecordScanRecord(parsed);
    return res.json({ ok: true, ...saved });
  } catch (err) {
    const status = err?.code === 'DUPLICATE_BN' ? 409 : (err?.code === 'WRONG_FLIGHT' ? 400 : (err?.code === 'SHEETS_QUOTA' ? 503 : 422));
    return res.status(status).json({ error: err?.message || 'Record scan save failed', code: err?.code || 'SCAN_ERROR' });
  }
});

const boardingNbrdSnapshots = new Map();
let boardingNbrdSequence = 0;
function boardingNbrdSnapshotVersion(flight, date, log) {
  const key = flight + '|' + date;
  const signature = require('node:crypto').createHash('sha256').update(log).digest('hex');
  if (boardingNbrdSnapshots.get(key)?.signature !== signature) boardingNbrdSnapshots.set(key, { signature, version:Date.now()*1000+(boardingNbrdSequence++ % 1000) });
  return boardingNbrdSnapshots.get(key).version;
}

app.get('/cbs-scan2/records', async (req, res) => {
  try { return res.json({ ok: true, rows: boardingLive.records(require('./boardingContext').boardingFlight(), boardingDate(req)).rows }); }
  catch (err) { return res.status(422).json({ error: err?.message || 'Emergency board records load failed', code: err?.code || 'EMERGENCY_BOARD_RECORDS_ERROR' }); }
});

app.post('/cbs-scan2/records/entered', async (req, res) => {
  try { return res.json({ ok: true, ...boardingLive.entered(require('./boardingContext').boardingFlight(), req.body?.rowNumbers || [], req.body?.entered === true, boardingDate(req)) }); }
  catch (err) { return res.status(422).json({ error: err?.message || 'Emergency board rows update failed', code: err?.code || 'EMERGENCY_BOARD_ROWS_UPDATE_ERROR' }); }
});

app.post('/cbs-scan2/nbrd-bns', async (req, res) => {
  try {
    const entries = Array.isArray(req.body?.entries) ? req.body.entries : (Array.isArray(req.body?.bns) ? req.body.bns : [req.body?.bn].filter(Boolean));
    return res.json({ ok: true, ...boardingLive.saveNbrd(require('./boardingContext').boardingFlight(), entries, { replace: req.body?.replace === true }, boardingDate(req)) });
  } catch (err) { return res.status(422).json({ error: err?.message || 'Emergency NBRD save failed', code: err?.code || 'NBRD_SAVE_ERROR' }); }
});

async function handleEmergencyBoardNbrdDelete(req, res) {
  try { return res.json({ ok: true, ...boardingLive.removeNbrd(require('./boardingContext').boardingFlight(), req.params.rowNumber, req.body?.bn || req.query?.bn || '', boardingDate(req)) }); }
  catch (err) { return res.status(err?.code === 'NBRD_NOT_FOUND' || err?.code === 'NBRD_MISMATCH' ? 404 : 422).json({ error: err?.message || 'Emergency NBRD delete failed', code: err?.code || 'NBRD_DELETE_ERROR' }); }
}
app.post('/cbs-scan2/nbrd-bns/:rowNumber/delete', handleEmergencyBoardNbrdDelete);
app.delete('/cbs-scan2/nbrd-bns/:rowNumber', handleEmergencyBoardNbrdDelete);

app.get('/cbs-scan/records', async (req, res) => {
  try {
    return res.json(await boardingLive.records(require('./boardingContext').boardingFlight(), boardingDate(req)));
  } catch (err) {
    return res.status(422).json({ error: err?.message || 'CBS scan records load failed', code: err?.code || 'CBS_SCAN_RECORDS_ERROR' });
  }
});

app.post('/cbs-scan/clear', (req, res) => {
  if (req.body?.confirm !== true) return res.status(400).json({ error: 'Confirm clearing the selected flight first.' });
  try {
    const result = boardingLive.resetFlight(require('./boardingContext').boardingFlight(), boardingDate(req));
    return res.json({ ok: true, ...result });
  } catch (err) { return res.status(500).json({ error: err?.message || 'Unable to clear boarding data.' }); }
});



app.post('/cbs-scan/records/entered', async (req, res) => {
  try {
    const result = await boardingLive.entered(require('./boardingContext').boardingFlight(), req.body?.rowNumbers || [], req.body?.entered === true, boardingDate(req));
    return res.json({ ok: true, ...result });
  } catch (err) {
    return res.status(422).json({ error: err?.message || 'CBS scan rows update failed', code: err?.code || 'CBS_SCAN_ROWS_UPDATE_ERROR' });
  }
});

app.post('/cbs-scan/records/:rowNumber/entered', async (req, res) => {
  try {
    const result = await boardingLive.entered(require('./boardingContext').boardingFlight(), [req.params.rowNumber], req.body?.entered === true, boardingDate(req));
    return res.json({ ok: true, ...result });
  } catch (err) {
    return res.status(422).json({ error: err?.message || 'CBS scan row update failed', code: err?.code || 'CBS_SCAN_ROW_UPDATE_ERROR' });
  }
});

app.post('/cbs-scan/nbrd-bns', async (req, res) => {
  try {
    const entries = Array.isArray(req.body?.entries) ? req.body.entries : (Array.isArray(req.body?.bns) ? req.body.bns : [req.body?.bn].filter(Boolean));
    const result = boardingLive.saveNbrd(require('./boardingContext').boardingFlight(), entries, { replace: req.body?.replace === true, version: req.body?.version }, boardingDate(req));
    return res.json({ ok: true, ...result });
  } catch (err) {
    return res.status(422).json({ error: err?.message || 'NBRD BN save failed', code: err?.code || 'NBRD_SAVE_ERROR' });
  }
});

async function handleCbsScanNbrdDelete(req, res) {
  try {
    const result = boardingLive.removeNbrd(require('./boardingContext').boardingFlight(), req.params.rowNumber, req.body?.bn || req.query?.bn || '', boardingDate(req));
    return res.json({ ok: true, ...result });
  } catch (err) {
    const status = err?.code === 'NBRD_NOT_FOUND' || err?.code === 'NBRD_MISMATCH' ? 404 : 422;
    return res.status(status).json({ error: err?.message || 'NBRD BN delete failed', code: err?.code || 'NBRD_DELETE_ERROR' });
  }
}

app.post('/cbs-scan/nbrd-bns/:rowNumber/delete', handleCbsScanNbrdDelete);
app.delete('/cbs-scan/nbrd-bns/:rowNumber', handleCbsScanNbrdDelete);

app.get('/cbs-damage-images/:ref', async (req, res) => {
  try {
    const image = await getCbsDamageImage(req.params.ref);
    if (!image) return res.status(404).json({error:'Marked image not found'});
    res.set('Cache-Control','private, max-age=86400');
    return res.type('image/jpeg').send(image);
  } catch (error) {
    console.error('CBS damage image read failed:', error);
    return res.status(503).json({error:'Marked image temporarily unavailable'});
  }
});

require('./cbsCasePhotos').register(app);
require('./cbsBagTagEdit').register(app,require('./googleDrive').correctCbsBagTag);
require('./cbsFlightEdit').register(app,require('./googleDrive').correctCbsFlight);

app.get('/cbs-cases', async (req, res) => {
  try {
    const options = { forceRefresh:req.query.refresh === '1' };
    const [pirRows, wrongBaggageRows] = await Promise.all([getCbsCases(options), getWrongBaggageSubmissions(options)]);
    const rows=[...attachCbsEmailLog(pirRows),...wrongBaggageRows],modules=require('./cbsModules');const result=modules.select(rows,req.query);if(req.query.view)Object.assign(result,modules.matchMaps(rows,await getCbsUnresolvedBaggageCases({includeResolved:true})));return res.json(result);
  } catch (err) {
    console.error('CBS case list error:', err);
    return res.status(err.status||500).json({ error: err?.message || 'CBS case lookup failed' });
  }
});

// IATA accounting codes: digits 2-4 of a bag tag. The app has the same list (BagTagLabel, NativeLabelScan.swift).
const CBS_BAG_TAG_AIRLINES = Object.freeze({
  '001':'AA', '006':'DL', '014':'AC', '016':'UA', '018':'HO', '027':'AS', '036':'Y4', '045':'LA', '047':'TP', '053':'EI',
  '055':'AZ', '057':'AF', '065':'SV', '071':'ET', '074':'KL', '075':'IB', '077':'MS', '079':'PR', '080':'LO', '081':'QF',
  '082':'SN', '086':'NZ', '098':'AI', '105':'AY', '108':'FI', '114':'LY', '117':'SK', '125':'BA', '131':'JL', '134':'AV',
  '139':'AM', '147':'AT', '157':'QR', '160':'CX', '173':'HA', '176':'EK', '177':'MX', '180':'KE', '189':'JX', '202':'TA',
  '205':'NH', '217':'TG', '220':'LH', '230':'CM', '232':'MH', '235':'TK', '244':'TN', '257':'OS', '260':'FJ', '268':'G4',
  '279':'B6', '297':'CI', '324':'SC', '328':'DY', '333':'VB', '337':'SY', '350':'YP', '378':'KX', '422':'F9', '451':'PD',
  '479':'ZH', '487':'NK', '504':'9X', '522':'LF', '526':'WN', '544':'LP', '607':'EY', '618':'SQ', '695':'BR',
  '722':'TW', '724':'LX', '731':'MF', '738':'VN', '774':'FM', '781':'MU', '784':'CZ', '795':'VA', '838':'WS', '851':'HX',
  '876':'3U', '880':'HU', '881':'DE', '932':'VS', '957':'JJ', '988':'OZ', '999':'CA'
});

function normalizeRecordCheckBagTag(value) {
  const compact = String(value || '').trim().toUpperCase().replace(/[\s-]+/g, '');
  if (/^[A-Z0-9]{2}\d{6}$/.test(compact)) return { display:compact, serial:compact.slice(-6) };
  const digits = compact.replace(/\D/g, '');
  if (digits.length === 10) return { display:`${CBS_BAG_TAG_AIRLINES[digits.slice(1, 4)] || digits.slice(1, 4)}${digits.slice(-6)}`, serial:digits.slice(-6) };
  if (digits.length === 6) return { display:digits, serial:digits };
  return null;
}

function cbsRecordLookupDate(row = {}) {
  let original = {};
  try { original = JSON.parse(row.originalFormData || '{}'); } catch {}
  const reference = [row.issueDate, row.submittedAt, row.submitDate, row.createdAt].find((value) => /^\d{4}-\d{2}-\d{2}/.test(String(value || '')));
  const referenceDate = reference ? String(reference).slice(0, 10) : '';
  const storedFlights = row.flightRows || original.flightRows;
  const flights = Array.isArray(storedFlights) ? storedFlights : [];
  const routeDates = String(row.flightRoute || original.flightRoute || '').match(/\b\d{2}[A-Z]{3}(?:\d{2})?\b/gi) || [];
  const flightDates = [row.flightDate, ...flights.slice().reverse().map((flight) => flight.flightDate), ...routeDates.reverse(), row.flightDate1, original.flightDate1];
  for (const value of [...flightDates, referenceDate]) {
    const text = String(value || '').trim().toUpperCase();
    const direct = text.match(/^(\d{4}-\d{2}-\d{2})/);
    if (direct) return direct[1];
    const short = text.match(/^(\d{2})([A-Z]{3})(\d{2})?$/);
    const month = monthNameToNumber(short?.[2]);
    if (!short || !month || (!short[3] && !referenceDate)) continue;
    const year = short[3] ? 2000 + Number(short[3]) : Number(referenceDate.slice(0, 4));
    // Form dates omit the year; anchor it to the report, including New Year arrivals.
    const years = short[3] ? [year] : [year - 1, year, year + 1];
    const dates = years.map((candidate) => `${candidate}-${month}-${short[1]}`).filter((date) => {
      const parsed = new Date(`${date}T00:00:00Z`);
      return Number.isFinite(parsed.getTime()) && parsed.toISOString().slice(0, 10) === date;
    });
    dates.sort((a, b) => Math.abs(Date.parse(a) - Date.parse(referenceDate)) - Math.abs(Date.parse(b) - Date.parse(referenceDate)));
    if (dates.length) return dates[0];
  }
  return '';
}

function cbsArrivalRecordScope(row = {}) {
  let original = {};
  try { original = JSON.parse(row.originalFormData || '{}'); } catch {}
  const allowed = ['MU583', 'MU577'];
  const flights = Array.isArray(row.flightRows) ? row.flightRows : (Array.isArray(original.flightRows) ? original.flightRows : []);
  const segments = [
    { flightNo:row.flightNumber || row.flightNo, flightDate:row.flightDate },
    ...flights,
    ...[1, 2, 3].map((index) => ({ flightNo:row[`flightNo${index}`] || original[`flightNo${index}`], flightDate:row[`flightDate${index}`] || original[`flightDate${index}`] })),
    ...[...String(row.flightRoute || original.flightRoute || '').matchAll(/\b(MU\d+)\s+(\d{4}-\d{2}-\d{2}|\d{2}[A-Z]{3}(?:\d{2})?)\b/gi)].map((match) => ({ flightNo:match[1], flightDate:match[2] }))
  ];
  const arrival = segments.find((flight) => allowed.includes(String(flight.flightNo || flight.flightNumber || '').replace(/\s/g, '').toUpperCase()));
  const date = arrival ? cbsRecordLookupDate({ ...row, flightDate:arrival.flightDate }) : cbsRecordLookupDate(row);
  return { date, flightNumbers:arrival ? [String(arrival.flightNo || arrival.flightNumber).replace(/\s/g, '').toUpperCase()] : allowed };
}

function casePnrRecord(row = {}) {
  const event = (row.updateEvents || []).filter((item) => item.key === 'record-pnr' || item.key === 'record').at(-1);
  return new Map(event?.fields || []).get('Record - PNR') || new Map(event?.fields || []).get('Record') || '';
}

function caseNeedsPnrSync(row = {}) {
  const record = casePnrRecord(row);
  return !record || record.includes('===== RECORD =====') || /^\s*>\s*(?:ETKD|PD\*?|PU1|SY)\b/im.test(record);
}

function caseNeedsArrivalPnrSync(row = {}) {
  if (caseNeedsPnrSync(row)) return true;
  const record = casePnrRecord(row);
  // Replace an automatically imported record from another flight/date, but
  // retain manually entered text that has no PR flight header.
  if (!/(?:^|\n)\s*>?\s*PR:/i.test(record)) return false;
  const { date, flightNumbers } = cbsArrivalRecordScope(row);
  return !pnrRecordMatchesFlight(record, flightNumbers, date);
}

function bestCbsPnrRecord(records = []) {
  return [...records].filter((item) => String(item?.content || '').trim()).sort((a, b) => {
    const complete = (item) => /\n\s*(?:I\/|O\/|ACC\b|GOV\b|MOD\b)/im.test(item.content) ? 1 : 0;
    const hasTicket = (item) => String(item?.ticketContent || '').trim() ? 1 : 0;
    return complete(b) - complete(a)
      || hasTicket(b) - hasTicket(a)
      || String(b.content).split('\n').filter((line) => line.trim()).length - String(a.content).split('\n').filter((line) => line.trim()).length
      || String(b.content).length - String(a.content).length
      || (Date.parse(b.modifiedTime) || 0) - (Date.parse(a.modifiedTime) || 0);
  })[0] || null;
}

let cbsPnrSyncPending = null;
let cbsPnrSyncRecent = { at:0, result:null };
async function syncMissingCbsPnrRecords(passengerCases = [], unresolvedCases = [], updatedBy = 'System') {
  const candidates = [
    ...passengerCases.filter(caseNeedsArrivalPnrSync).map((row) => ({ source:'passenger', row })),
    ...unresolvedCases.filter((row) => {
      const isBagRoom = [row.status, row.bagType].some((value) => String(value || '').trim().toLowerCase() === 'not load bags');
      return isBagRoom ? !row.resolvedAt && caseNeedsPnrSync(row) : caseNeedsArrivalPnrSync(row);
    }).map((row) => ({ source:'unresolved', row }))
  ];
  const lookupCache = new Map();
  const updates = [];
  const errors = [];
  for (const candidate of candidates) {
    const bagTags = String(candidate.row.bagTag || '').match(/\b\d{10}\b|\b[A-Z][A-Z0-9]\d{6}\b|\b\d{6}\b/gi) || [];
    const tags = bagTags.map(normalizeRecordCheckBagTag).filter(Boolean);
    const isBagRoom = candidate.source === 'unresolved' && [candidate.row.status, candidate.row.bagType].some((value) => String(value || '').trim().toLowerCase() === 'not load bags');
    const { date, flightNumbers } = isBagRoom ? { date:cbsRecordLookupDate(candidate.row), flightNumbers:[] } : cbsArrivalRecordScope(candidate.row);
    if (!tags.length || !date) continue;
    try {
      const records = [];
      for (const tag of tags) {
        const cacheKey = `${date}:${tag.serial}:${flightNumbers.join(',')}`;
        if (!lookupCache.has(cacheKey)) lookupCache.set(cacheKey, findCbsPnrRecordsByBagTag(tag.serial, date, flightNumbers));
        const lookup = await lookupCache.get(cacheKey);
        records.push(...lookup.records);
      }
      const selectedRecord = bestCbsPnrRecord(records);
      const record = String(selectedRecord?.content || '').slice(0, 5000);
      const ticketRecord = String(selectedRecord?.ticketContent || '').slice(0, 5000);
      // Do not cache a miss: record files may be uploaded after the case first
      // loads, and Refresh must be able to discover them immediately.
      if (!record) continue;
      const result = candidate.source === 'unresolved'
        ? await updateCbsUnresolvedBaggageDetails(candidate.row.rowNumber, { record, recordType:'pnr', updatedBy })
        : await updateCbsCase(candidate.row.rowNumber, { status:candidate.row.status, replaceEventKey:'record-pnr', updateEvent:{ key:'record-pnr', title:'Update Record - PNR', fields:[['Record - PNR', record]], by:updatedBy } });
      if (ticketRecord) {
        if (candidate.source === 'unresolved') await updateCbsUnresolvedBaggageDetails(candidate.row.rowNumber, { record:ticketRecord, recordType:'tkt', updatedBy });
        else await updateCbsCase(candidate.row.rowNumber, { status:candidate.row.status, replaceEventKey:'record-tkt', updateEvent:{ key:'record-tkt', title:'Update Record - TKT', fields:[['Record - TKT', ticketRecord]], by:updatedBy } });
      }
      if (!result.notFound) updates.push({ source:candidate.source, rowNumber:candidate.row.rowNumber, bagTag:candidate.row.bagTag });
    } catch (err) {
      errors.push({ source:candidate.source, rowNumber:candidate.row.rowNumber, bagTag:candidate.row.bagTag, error:err?.message || 'Record lookup failed' });
      console.error(`CBS automatic PNR sync skipped ${candidate.source} row ${candidate.row.rowNumber}:`, err);
    }
  }
  return { checked:candidates.length, updated:updates.length, updates, errors };
}

function startCbsPnrRecordSync(passengerCases, unresolvedCases, updatedBy = 'System') {
  if (cbsPnrSyncPending) return cbsPnrSyncPending;
  cbsPnrSyncPending = syncMissingCbsPnrRecords(passengerCases, unresolvedCases, updatedBy)
    .catch((err) => {
      console.error('CBS background PNR sync error:', err);
      return { checked:0, updated:0, updates:[], errors:[{ error:err?.message || 'Background PNR sync failed' }] };
    })
    .finally(() => { cbsPnrSyncPending = null; });
  return cbsPnrSyncPending;
}

app.post('/cbs-record-sync', async (req, res) => {
  try {
    const updatedBy = sanitizeCbsText(req.body?.updatedBy, 160) || 'System';
    if (!req.body?.forceRefresh && cbsPnrSyncRecent.result && Date.now() - cbsPnrSyncRecent.at < 5 * 60 * 1000) {
      return res.json({ ...cbsPnrSyncRecent.result, skipped:true, reason:'recently synced' });
    }
    const options = { forceRefresh:Boolean(req.body?.forceRefresh) };
    const [passengerCases, unresolvedCases] = await Promise.all([getCbsCases(options), getCbsUnresolvedBaggageCases(options)]);
    const result = await startCbsPnrRecordSync(passengerCases, unresolvedCases, updatedBy);
    // A missing archive record may arrive after this scan. Only throttle a
    // completed sync; misses and failed writes must remain eligible for retry.
    cbsPnrSyncRecent = result.checked === result.updated && !result.errors.length
      ? { at:Date.now(), result }
      : { at:0, result:null };
    return res.json(result);
  } catch (err) {
    console.error('CBS automatic record sync error:', err);
    return res.status(500).json({ error:err?.message || 'Automatic record sync failed' });
  }
});

app.post('/wrong-baggage-submissions/:rowNumber/update', async (req, res) => {
  try {
    const type = sanitizeCbsText(req.body?.type, 20).toLowerCase();
    const comment = sanitizeCbsText(req.body?.comment, 1000);
    if (!['update', 'closed', 'reopen'].includes(type) || (type === 'update' && !comment)) {
      return res.status(400).json({ error: 'Enter an update comment or close the case.' });
    }
    const record = await updateWrongBaggageSubmission(req.params.rowNumber, { type, comment });
    return res.json({ updated: true, record });
  } catch (err) {
    console.error('Wrong baggage update error:', err);
    return res.status(500).json({ error: err?.message || 'Wrong baggage update failed' });
  }
});

app.post('/cbs-worldtracer-cases', async (req, res) => {
  try {
    const body = req.body || {};
    const record = {
      worldTracerFileNumber: sanitizeCbsText(body.worldTracerFileNumber, 120).toUpperCase(),
      originalTagNumber: sanitizeCbsText(body.originalTagNumber || body.bagTagNumber, 120).toUpperCase(),
      rushTagNumber: sanitizeCbsText(body.rushTagNumber, 120).toUpperCase(),
      flightRows: (Array.isArray(body.flightRows) ? body.flightRows : []).slice(0, 20).map((flight) => ({
        flightDate: sanitizeCbsText(flight?.flightDate, 40),
        flightNumber: sanitizeCbsText(flight?.flightNumber, 40).toUpperCase(),
        from: sanitizeCbsText(flight?.from, 40).toUpperCase(),
        to: sanitizeCbsText(flight?.to, 40).toUpperCase()
      })),
      createdAt: new Date().toISOString()
    };
    const invalidFlight = !record.flightRows.length || record.flightRows.some((flight) => Object.values(flight).some((value) => !value));
    if (!isValidRushBagTag(record.originalTagNumber) || !isValidRushBagTag(record.rushTagNumber) || invalidFlight) {
      return res.status(400).json({ error: 'Original and RUSH tags must use an airline code followed by 6 digits (for example DL123456, B6123456, or 3U515289), and complete flight segments are required' });
    }
    const result = await saveLinkedRushBag(record);
    result.matchedBagRoomUnloadCases = await matchBagRoomUnloadCasesForRush(result.record);
    return res.status(result.created ? 201 : 200).json(result);
  } catch (err) {
    console.error('CBS WorldTracer case create error:', err);
    return res.status(500).json({ error: err?.message || 'WorldTracer case save failed' });
  }
});

app.get('/cbs-worldtracer-cases', async (req, res) => {
  try {
    return res.json({ rows: await getCbsWorldTracerCases({ forceRefresh:req.query.refresh === '1' }) });
  } catch (err) {
    console.error('CBS WorldTracer case list error:', err);
    return res.status(500).json({ error: err?.message || 'WorldTracer case lookup failed' });
  }
});

app.post('/cbs-worldtracer-cases/update', async (req, res) => {
  try {
    const body = req.body || {};
    const record = {
      worldTracerFileNumber: sanitizeCbsText(body.worldTracerFileNumber, 120).toUpperCase(), originalTagNumber: sanitizeCbsText(body.originalTagNumber, 120).toUpperCase(), rushTagNumber: sanitizeCbsText(body.rushTagNumber, 120).toUpperCase(), createdAt:sanitizeCbsText(body.createdAt, 40),
      flightRows:(Array.isArray(body.flightRows) ? body.flightRows : []).slice(0, 20).map((flight) => ({ flightDate:sanitizeCbsText(flight?.flightDate, 40), flightNumber:sanitizeCbsText(flight?.flightNumber, 40).toUpperCase(), from:sanitizeCbsText(flight?.from, 40).toUpperCase(), to:sanitizeCbsText(flight?.to, 40).toUpperCase() }))
    };
    if (!isValidRushBagTag(record.originalTagNumber) || !isValidRushBagTag(record.rushTagNumber) || !record.flightRows.length || record.flightRows.some((flight) => Object.values(flight).some((value) => !value))) return res.status(400).json({ error:'Original and RUSH tags must use an airline code followed by 6 digits (for example DL123456, B6123456, or 3U515289), and complete flight segments are required' });
    const requestedRows = new Set((Array.isArray(body.rowNumbers) ? body.rowNumbers : []).map(Number));
    const allRushBags = await getCbsWorldTracerCases();
    const previousRecord = allRushBags.find((item) =>
      (item.rowNumbers || []).some((rowNumber) => requestedRows.has(Number(rowNumber))));
    if (!previousRecord) return res.status(404).json({ error:'On-hard case not found' });
    const linked = findLinkedRushBagRecords(allRushBags, previousRecord);
    let result;
    for (const current of linked) {
      result = await updateCbsWorldTracerCase(current.rowNumbers, { ...record, createdAt:current.createdAt || record.createdAt });
    }
    // An Original Tag can be added or corrected while editing a RUSH record.
    // Keep matching Not Load cases open while associating their Rush tag.
    result.matchedBagRoomUnloadCases = await matchBagRoomUnloadCasesForRush(result.record);
    result.linkedRecordsUpdated = linked.length;
    return res.json(addDuplicateRushBagDiscordResult(result));
  } catch (err) {
    console.error('CBS On-hard update error:', err);
    return res.status(500).json({ error:err?.message || 'On-hard update failed' });
  }
});

const cbsUnresolvedRushTagCache = new Map();
let cbsUnresolvedMaintenancePending = null;

async function runCbsUnresolvedBackgroundMaintenance(rows = []) {
  const rushedCount = await closeRushedBagRoomUnloadCases(rows);
  const expiredCount = await closeExpiredBagRoomUnloadCases(rows) + rushedCount;
  if (expiredCount) rows = await getCbsUnresolvedBaggageCases({ includeResolved:true });
  const [rushBags, cases] = await Promise.all([getCbsWorldTracerCases(), getCbsCases()]);
  for (const row of rows.filter((item) => !item.resolvedAt)) {
    const matchedCase = cases.find((record) => {
      const event = (record.updateEvents || []).filter((item) => item.key === 'upcoming_rush').at(-1);
      return normalizedCbsLinkTag(new Map(event?.fields || []).get('Rush Tag')) === normalizedCbsLinkTag(row.bagTag);
    });
    const fileNumber = sanitizeCbsText(matchedCase?.worldTracerFileNumber, 120).toUpperCase();
    if (fileNumber && fileNumber !== sanitizeCbsText(row.worldTracerFileNumber, 120).toUpperCase()) {
      await updateCbsUnresolvedBaggageWorldTracer(row.rowNumber, fileNumber, 'Upcoming Rush match');
    }
    const rushBag = rushBags.filter((item) => normalizedCbsLinkTag(item.originalTagNumber) === normalizedCbsLinkTag(row.bagTag)).at(-1);
    if (rushBag?.rushTagNumber) {
      cbsUnresolvedRushTagCache.set(String(row.rowNumber), rushBag.rushTagNumber);
      if (normalizedCbsLinkTag(row.rushTagNumber) !== normalizedCbsLinkTag(rushBag.rushTagNumber)) {
        await updateCbsUnresolvedBaggageRush(row.rowNumber, {
          originalTagNumber:rushBag.originalTagNumber,
          rushTagNumber:rushBag.rushTagNumber
        }, 'Rush Bag reconciliation', row);
      }
      await closeBagRoomUnloadRushCase(row, rushBag.rushTagNumber, 'Rush Bag reconciliation');
    }
  }
  await startCbsPnrRecordSync(cases, rows, 'System');
}

function startCbsUnresolvedBackgroundMaintenance(rows) {
  if (cbsUnresolvedMaintenancePending) return;
  cbsUnresolvedMaintenancePending = runCbsUnresolvedBackgroundMaintenance(rows)
    .catch((err) => console.error('CBS On-hand background maintenance error:', err))
    .finally(() => { cbsUnresolvedMaintenancePending = null; });
}

require('./cbsAvatars').registerCbsAvatars(app, { employees: pbbService.employees });
app.get('/cbs-unresolved-baggage', async (req, res) => {
  try {
    res.setHeader('Cache-Control', 'no-store');
    const rows = (await getCbsUnresolvedBaggageCases({ includeResolved:true, forceRefresh:req.query.refresh === '1' })).map((row) => {
      const rushTagNumber = cbsUnresolvedRushTagCache.get(String(row.rowNumber));
      return rushTagNumber ? { ...row, rushTagNumber } : row;
    });
    // Only the sheet read is part of this request. Expiry checks, cross-sheet
    // linking, and Drive PNR scans run after the response so cases render fast.
    let bagRoomUnloadNoticeSent = false;
    try { bagRoomUnloadNoticeSent = await bagRoomUnloadNoticeWasSent(); }
    catch (err) { console.error('Bag Room Unload notice status error:', err); }
    const modules=require('./cbsModules'),result=modules.select(rows,req.query,'onhand');if(req.query.view)Object.assign(result,modules.matchMaps(await getCbsCases(),rows));res.json({...result,bagRoomUnloadNoticeSent});
    setImmediate(() => { startCbsUnresolvedBackgroundMaintenance(rows); });
    return;
  } catch (err) {
    console.error('CBS On-hand baggage list error:', err);
    return res.status(err.status||500).json({ error: err?.message || 'On-hand baggage lookup failed' });
  }
});

app.post('/cbs-bag-room-unload-notice', async (req, res) => {
  try {
    const isoDate = todayIsoUtc();
    if (await bagRoomUnloadNoticeWasSent(isoDate)) return res.json({ sent:false, duplicate:true });
    const rows = await getCbsUnresolvedBaggageCases({ includeResolved:true });
    const tags = todaysBagRoomUnloadTags(rows, isoDate);
    if (tags.length <= 5) return res.status(400).json({ error:'More than five Bag Room Unload bags are required today.', count:tags.length });
    const message = bagRoomUnloadNotice(isoDate, tags);
    const email = await sendBagRoomUnloadAlertEmail(message);
    bagRoomUnloadAlertCompleted.add(isoDate);
    const stateSaved = await persistBagRoomUnloadAlertState();
    return res.json({ sent:true, count:tags.length, tags, email, stateSaved });
  } catch (err) {
    console.error('Bag Room Unload notice email error:', err);
    return res.status(500).json({ error:cbsEmailErrorMessage(err) });
  }
});

async function syncOnHandStatusToBaggage(record, action, body = {}) {
  if (!record?.bagTag) return;
  const latestExchange = action === 'exchange' ? record.exchangeHistory?.at(-1) : null;
  const statuses = {
    worldtracer: 'WorldTracer Updated',
    'passenger-name': 'Passenger Name Updated',
    comment: 'Comment',
    reopen: 'Reopened',
    email: body.emailAction === 'baggage_picked_up_by_another_passenger' ? 'Reason: Baggage Picked Up by Another Passenger' : body.emailAction === 'pickup_wrong_bags' ? 'Pick up Wrong bags' : 'Pick-up Bags - available',
    'on-hand-rush': 'Create Rush',
    'passenger-collected': 'Passenger Collected / Case Closed',
    'case-close': 'Case Closed',
    'close-for-shipping': 'Closed for Shipping',
    shipped: 'Shipped',
    other: 'Other',
    exchange: 'Exchange'
  };
  try {
    await updateTestBaggageRecord(latestExchange?.oldTag || record.bagTag, {
      type: 'cbs',
      eventType: action,
      newBagTag: latestExchange?.newTag || '',
      status: statuses[action] || action,
      updatedBy: sanitizeCbsText(body.updatedBy, 160),
      worldTracerFileNumber: sanitizeCbsText(body.worldTracerFileNumber, 120).toUpperCase(),
      trackingNumber: sanitizeCbsText(body.trackingNumber, 160).toUpperCase(),
      comment: sanitizeCbsText(body.note || body.comment, 500)
    });
  } catch (err) {
    console.warn('CBS On-hand baggage status sync skipped:', err?.message || err);
  }
}

app.post('/cbs-unresolved-baggage/:rowNumber/update', async (req, res) => {
  try {
    const action = sanitizeCbsText(req.body?.action, 40).toLowerCase();
    if (!['worldtracer', 'pvg', 'record-pnr', 'record-tkt', 'comment', 'change-type', 'reopen', 'email', 'exchange', 'on-hand-rush', 'passenger-collected', 'case-close', 'shipped', 'other', 'close-for-shipping'].includes(action)) return res.status(400).json({ error: 'A valid resolution is required' });
    const note = sanitizeCbsText(req.body?.note, 500);
    if (action === 'email') {
      const emailAction = sanitizeCbsText(req.body?.emailAction, 80);
      const validEmailActions = ['baggage_picked_up_by_another_passenger', 'pickup_wrong_bags', 'sent_open_bag_authorization_to_pvg', 'contact_pax_pickup_bags', 'pickup_bags_future_available', 'baggage_transfer_status_eta', 'address_confirm_request', 'baggage_pickup_delivery_method_confirmation', 'require_open_bag_authorization_pvg', 'baggage_open_by_customs'];
      if (!validEmailActions.includes(emailAction)) return res.status(400).json({ error: 'A valid email action is required' });
      const emailTo = sanitizeCbsText(req.body?.emailTo, 160).toLowerCase();
      if (!isValidEmail(emailTo)) return res.status(400).json({ error: 'A valid passenger email is required' });
      const rows = await getCbsUnresolvedBaggageCases({ includeResolved: true });
      const record = rows.find((row) => String(row.rowNumber) === String(req.params.rowNumber));
      if (!record) return res.status(404).json({ error: 'On-hand case not found' });
      const worldTracerFileNumber = sanitizeCbsText(req.body?.worldTracerFileNumber || record.worldTracerFileNumber, 120).toUpperCase();
      const needsWorldTracer = !['sent_open_bag_authorization_to_pvg', 'contact_pax_pickup_bags', 'baggage_open_by_customs', 'pickup_wrong_bags', 'baggage_picked_up_by_another_passenger'].includes(emailAction);
      if (needsWorldTracer && !worldTracerFileNumber) return res.status(400).json({ error:'A WorldTracer file number is required' });
      const emailRecord = { ...record, worldTracerFileNumber, language:sanitizeCbsText(req.body?.language, 5) === 'zh' ? 'zh' : 'en' };
      let message;
      let attachments = [];
      let authorizationForm = null;
      if (emailAction === 'sent_open_bag_authorization_to_pvg') {
        attachments = sanitizeCbsAttachments(req.body?.attachments);
        if (attachments.length !== 1) return res.status(400).json({ error:'A signed Letter of Authorization attachment is required' });
        message = signedOpenBagAuthorizationToPvgEmail(emailRecord);
      } else if (emailAction === 'pickup_bags_future_available') {
        const availableDate = sanitizeCbsText(req.body?.availableDate, 40);
        if (!/^\d{4}-\d{2}-\d{2}$/.test(availableDate)) return res.status(400).json({ error:'A valid available date is required' });
        message = baggageFuturePickupAtLaxEmail(emailRecord, availableDate);
      } else if (emailAction === 'baggage_transfer_status_eta') {
        const eta = sanitizeCbsText(req.body?.estimatedArrivalTime, 40);
        if (!/^\d{4}-\d{2}-\d{2}$/.test(eta)) return res.status(400).json({ error:'A valid estimated arrival date is required' });
        message = rushToLaxInformationEmail(emailRecord, worldTracerFileNumber, eta);
      } else if (emailAction === 'address_confirm_request') message = addressConfirmRequestEmail(emailRecord);
      else if (emailAction === 'baggage_pickup_delivery_method_confirmation') message = baggagePickupDeliveryMethodConfirmationEmail(emailRecord);
      else if (emailAction === 'require_open_bag_authorization_pvg') { message = openBagAuthorizationPvgEmail(emailRecord); authorizationForm = await getCbsOpenBagAuthorizationPdf(); }
      else if (emailAction === 'baggage_open_by_customs') message = baggageInspectionExplanationEmail(emailRecord);
      else if (emailAction === 'baggage_picked_up_by_another_passenger') message = baggagePickedUpByAnotherPassengerEmail(emailRecord);
      else if (emailAction === 'pickup_wrong_bags') message = incorrectBaggagePickupEmail(emailRecord);
      else message = baggagePickupAtLaxEmail(emailRecord);
      const email = await sendCbsCaseEmail({ passengerEmail:emailTo, subject:message.subject, html:message.html, emailContext:message.emailContext, text:message.text, attachments, ...(authorizationForm ? { pdfBuffer:authorizationForm.buffer, filename:authorizationForm.name } : {}), ccOperations:false });
      const updatedBy = sanitizeCbsText(req.body?.updatedBy, 160);
      const resolutionTitle = ({ baggage_picked_up_by_another_passenger:'Reason: Baggage Picked Up by Another Passenger', pickup_wrong_bags:'Pick up Wrong bags', sent_open_bag_authorization_to_pvg:'Sent Open Bag Authorization to PVG', contact_pax_pickup_bags:'Pick-up Bags - available', pickup_bags_future_available:'Pick-up Bags - future available', baggage_transfer_status_eta:'Baggage transfer status update - ETA', address_confirm_request:'Address Confirm Request Email', baggage_pickup_delivery_method_confirmation:'Baggage Pick-Up / Delivery Method Confirmation', require_open_bag_authorization_pvg:'Sent authorization form to passenger', baggage_open_by_customs:'Explanation - Baggage Open by Custom' })[emailAction];
      const resolutionNote = `${resolutionTitle} | Email To: ${emailTo}${updatedBy ? ` | Updated by: ${updatedBy}` : ''}`;
      const result = await resolveCbsUnresolvedBaggageCase(req.params.rowNumber, action, resolutionNote, updatedBy);
      await syncOnHandStatusToBaggage(result.record, action, req.body);
      return res.json({ ...result, email });
    }
    if (action === 'reopen') {
      const result = await reopenCbsUnresolvedBaggageCase(req.params.rowNumber);
      if (result.notFound) return res.status(404).json({ error: 'On-hand case not found' });
      await syncOnHandStatusToBaggage(result.record, action, req.body);
      return res.json(result);
    }
    if (action === 'worldtracer') {
      const worldTracerFileNumber = sanitizeCbsText(req.body?.worldTracerFileNumber, 120).toUpperCase();
      if (!worldTracerFileNumber) return res.status(400).json({ error: 'WorldTracer file number is required' });
      const updatedBy = sanitizeCbsText(req.body?.updatedBy, 160);
      const result = await updateCbsUnresolvedBaggageWorldTracer(req.params.rowNumber, worldTracerFileNumber, updatedBy);
      if (result.notFound) return res.status(404).json({ error: 'Unresolved baggage case not found' });
      result.syncedRushBagCases = await syncOnHandWorldTracerToRushBag(result.record, updatedBy);
      await syncOnHandStatusToBaggage(result.record, action, req.body);
      return res.json(result);
    }
    if (action === 'pvg' || action === 'record-pnr' || action === 'record-tkt' || action === 'comment') {
      const pvg = sanitizeCbsText(req.body?.pvg, 500);
      const record = sanitizeCbsRecord(req.body?.record, 5000);
      const comment = sanitizeCbsText(req.body?.comment, 500);
      if (action === 'pvg' && !pvg) return res.status(400).json({ error:'PVG Filed is required' });
      if ((action === 'record-pnr' || action === 'record-tkt') && !record.trim()) return res.status(400).json({ error:'Record information is required' });
      if (action === 'comment' && !comment) return res.status(400).json({ error:'A comment is required' });
      const result = await updateCbsUnresolvedBaggageDetails(req.params.rowNumber, { pvg, record, recordType:action.slice(-3), comment, updatedBy:req.body?.updatedBy });
      if (result.notFound) return res.status(404).json({ error:'On-hand case not found' });
      await syncOnHandStatusToBaggage(result.record, action, req.body);
      return res.json(result);
    }
    if (action === 'close-for-shipping') {
      const rows = await getCbsUnresolvedBaggageCases({ includeResolved:true });
      const current = rows.find((row) => String(row.rowNumber) === String(req.params.rowNumber));
      if (!current) return res.status(404).json({ error:'On-hand case not found' });
      if (current.resolvedAt && !['other', 'email'].includes(String(current.resolution || '').toLowerCase())) return res.status(409).json({ error:'This On-hand case is already closed' });
      const updatedBy = sanitizeCbsText(req.body?.updatedBy, 160);
      const comment = sanitizeCbsText(req.body?.comment, 500);
      const previousWorldTracer = sanitizeCbsText(current.worldTracerFileNumber, 120).toUpperCase();
      const bagTag = sanitizeCbsText(current.bagTag, 80).toUpperCase();
      const now = new Date().toISOString();
      const flightRoute = [current.flightNumber, current.flightDate].map((value) => sanitizeCbsText(value, 40)).filter(Boolean).join(' ');
      // The On-hand WorldTracer file (OHD) is not carried over: the AHL case starts
      // without a WorldTracer # so staff must create a new WorldTracer file for it.
      const ahl = {
        caseType:'AHL', status:'Open', passengerName:sanitizeCbsText(current.passengerName, 160) || 'UNKNOWN',
        email:'', phone:'', ticketNumber:'', classOfTravel:'', departureOrigin:'', language:'en', flightRoute, bagTag,
        destinationOnBags:'', permanentAddress:'', temporaryAddress:'', temporaryAddressValidUntil:'', addressAvailable:'',
        ahlBagDescription:'Created from On-hand Close for Shipping', ahlBagBrandTag:'', ahlBagType:sanitizeCbsText(current.bagType, 160),
        ahlFeatures:'', ahlOtherFeatures:'', ahlContents:'', dprDamageLevel:'', dprBagInfo:'', dprBagType:'', dprInnerDamage:'',
        contentsRows:[], contentsDetails:'', issueDate:todayIsoUtc(), passengerSignature:'', passengerSignatureDataUrl:'', damageSketch:'',
        worldTracerFileNumber:'', submittedAt:now, updatedAt:now,
        updateNote:`Created from On-hand Close for Shipping | Bag tag: ${bagTag} | Flight: ${flightRoute || '-'} | Previous WorldTracer: ${previousWorldTracer || '-'} | New WorldTracer file required${comment ? ` | Comment: ${comment}` : ''}${updatedBy ? ` | Updated by: ${updatedBy}` : ''}`
      };
      await appendCbsCase(ahl);
      const result = await resolveCbsUnresolvedBaggageCase(req.params.rowNumber, 'close-for-shipping', `CLOSE FOR SHIPPING | Moved to AHL | WorldTracer cleared: ${previousWorldTracer || '-'}${comment ? ` | Comment: ${comment}` : ''}${updatedBy ? ` | Updated by: ${updatedBy}` : ''}`, updatedBy);
      await syncOnHandStatusToBaggage(result.record, action, req.body);
      return res.json({ ...result, linkedAhl:true, ahl });
    }
    if (action === 'change-type') {
      const bagType = sanitizeCbsText(req.body?.bagType, 80);
      const rows = await getCbsUnresolvedBaggageCases({ includeResolved:true });
      const current = rows.find((row) => String(row.rowNumber) === String(req.params.rowNumber));
      if (!current) return res.status(404).json({ error:'Bag Room case not found' });
      const isBagRoomCase = [current.status, current.bagType].some((value) => String(value || '').trim().toLowerCase() === 'not load bags');
      if (!isBagRoomCase) return res.status(400).json({ error:'Change Type is only available for Bag Room Unload Bag cases' });
      const updatedBy = sanitizeCbsText(req.body?.updatedBy, 160);
      const result = await resolveCbsUnresolvedBaggageCase(req.params.rowNumber, 'change-type', `TYPE CHANGED | Type: ${bagType}`, updatedBy);
      const changed = await changeCbsUnresolvedBaggageType(req.params.rowNumber, bagType, updatedBy);
      result.record = { ...result.record, bagType:changed.record.bagType, status:changed.record.status };
      return res.json(result);
    }
    if (action === 'exchange') {
      const newTagNumber = sanitizeCbsText(req.body?.newTagNumber, 120).toUpperCase().replace(/\s+/g, '');
      const updatedBy = sanitizeCbsText(req.body?.updatedBy, 160);
      const result = await exchangeCbsUnresolvedBaggageTag(req.params.rowNumber, newTagNumber, updatedBy);
      if (result.notFound) return res.status(404).json({ error:'On-hand case not found' });
      await syncOnHandStatusToBaggage(result.record, action, { ...req.body, note:`${result.record.exchangeHistory.at(-1).oldTag} -> ${newTagNumber}` });
      return res.json(result);
    }
    if (action === 'on-hand-rush') {
      const flightRows = (Array.isArray(req.body?.flightRows) ? req.body.flightRows : []).slice(0, 20).map((flight) => ({
        flightDate: sanitizeCbsText(flight?.flightDate, 40), flightNumber: sanitizeCbsText(flight?.flightNumber, 40).toUpperCase(),
        from: sanitizeCbsText(flight?.from, 40).toUpperCase(), to: sanitizeCbsText(flight?.to, 40).toUpperCase()
      }));
      const worldTracerFileNumber = sanitizeCbsText(req.body?.worldTracerFileNumber, 120).toUpperCase();
      const originalTagNumber = sanitizeCbsText(req.body?.originalTagNumber || req.body?.bagTagNumber, 120).toUpperCase();
      const rushTagNumber = sanitizeCbsText(req.body?.rushTagNumber, 120).toUpperCase();
      if (!isValidRushBagTag(originalTagNumber) || !isValidRushBagTag(rushTagNumber) || !flightRows.length || flightRows.some((flight) => Object.values(flight).some((value) => !value))) return res.status(400).json({ error: 'Original and RUSH tags must use an airline code followed by 6 digits (for example DL123456, B6123456, or 3U515289), and complete flight segments are required' });
      await saveLinkedRushBag({ worldTracerFileNumber, originalTagNumber, rushTagNumber, flightRows, createdAt: new Date().toISOString() });
      const updatedBy = sanitizeCbsText(req.body?.updatedBy, 160);
      if (worldTracerFileNumber) await updateCbsUnresolvedBaggageWorldTracer(req.params.rowNumber, worldTracerFileNumber, updatedBy);
      const result = await updateCbsUnresolvedBaggageRush(req.params.rowNumber, { originalTagNumber, rushTagNumber }, updatedBy);
      if (result.notFound) return res.status(404).json({ error: 'Unresolved baggage case not found' });
      const closed = await closeBagRoomUnloadRushCase(result.record, rushTagNumber, updatedBy);
      if (closed?.record) Object.assign(result, { record:closed.record, closed:true });
      await syncOnHandStatusToBaggage(result.record, action, req.body);
      return res.json(result);
    }
    const updatedBy = sanitizeCbsText(req.body?.updatedBy, 160);
    let resolutionNote = action === 'passenger-collected' ? 'Passenger Collected / Case Closed' : note;
    if (action === 'shipped') {
      const shippingMethods = ['ADC - All Day Courier', 'MBI DELIVERY', 'BDO', 'FedEx Delivery', 'Pick Up at Airport', 'Passenger Pay for Shipping'];
      const shippingMethod = shippingMethods.find((method) => method === sanitizeCbsText(req.body?.shippingMethod, 80));
      const trackingNumber = sanitizeCbsText(req.body?.trackingNumber, 160);
      const shippingTo = sanitizeCbsText(req.body?.shippingTo, 500);
      const bdo = sanitizeCbsText(req.body?.bdo, 160).toUpperCase();
      const comment = sanitizeCbsText(req.body?.comment, 500);
      if (!shippingMethod) return res.status(400).json({ error: 'A valid delivery method is required' });
      if (shippingMethod === 'FedEx Delivery' && !trackingNumber) return res.status(400).json({ error: 'A tracking number is required for FedEx Delivery' });
      if (['ADC - All Day Courier', 'MBI DELIVERY'].includes(shippingMethod) && !bdo) return res.status(400).json({ error: 'BDO is required for courier delivery' });
      const details = [`Method: ${shippingMethod}`];
      if (trackingNumber) details.push(`Tracking: ${trackingNumber}`);
      if (shippingTo) details.push(`Ship to: ${shippingTo}`);
      if (bdo) details.push(`BDO: ${bdo}`);
      if (comment) details.push(`Comment: ${comment}`);
      resolutionNote = details.join(' | ');
    }
    if (action !== 'on-hand-rush' && !resolutionNote) return res.status(400).json({ error: 'A resolution note is required' });
    if (updatedBy) resolutionNote = `${resolutionNote} | Updated by: ${updatedBy}`;
    const result = await resolveCbsUnresolvedBaggageCase(req.params.rowNumber, action, resolutionNote, updatedBy);
    if (result.notFound) return res.status(404).json({ error: 'Unresolved baggage case not found' });
    await syncOnHandStatusToBaggage(result.record, action, req.body);
    return res.json(result);
  } catch (err) {
    console.error('CBS unresolved baggage update error:', err);
    return res.status(500).json({ error: err?.message || 'Unresolved baggage update failed' });
  }
});


app.post('/cbs-cases/from-baggage/:bagTag', async (req, res) => {
  try {
    const bagTag = normalizeTestBagTag(req.params.bagTag || req.body?.bagTag);
    if (!isValidTestBagTag(bagTag)) return res.status(400).json({ error: 'Bag tag must match MU123456, B6123456, or 3U515289 format' });
    const baggage = await findTestBaggageByTag(bagTag);
    if (!baggage) return res.status(404).json({ error: 'Baggage record not found' });
    const existingCase = (await getCbsCases()).find((row) => String(row.bagTag || '').split(/\s*\/\s*/).some((tag) => normalizeCbsBagTag(tag) === bagTag));
    if (existingCase) return res.json({ created: false, record: existingCase });
    const now = new Date().toISOString();
    const flightRoute = [baggage.flight, baggage.date].map((value) => sanitizeCbsText(value, 40)).filter(Boolean).join(' ');
    const record = {
      caseType: 'AHL',
      status: 'Open',
      passengerName: 'UNKNOWN',
      email: '',
      phone: '',
      ticketNumber: '',
      classOfTravel: '',
      departureOrigin: '',
      language: 'en',
      flightRoute,
      bagTag,
      destinationOnBags: '',
      permanentAddress: '',
      temporaryAddress: '',
      temporaryAddressValidUntil: '',
      addressAvailable: '',
      ahlBagDescription: 'Created from Baggage search',
      ahlBagBrandTag: '',
      ahlBagType: sanitizeCbsText(baggage.bagType, 160),
      ahlFeatures: '',
      ahlOtherFeatures: '',
      ahlContents: '',
      dprDamageLevel: '',
      dprBagInfo: '',
      dprBagType: '',
      dprInnerDamage: '',
      contentsRows: [],
      contentsDetails: '',
      issueDate: todayIsoUtc(),
      passengerSignature: '',
      passengerSignatureDataUrl: '',
      damageSketch: '',
      submittedAt: now,
      updatedAt: now,
      updateNote: `Created from Baggage search | Bag tag: ${bagTag} | Status: ${sanitizeCbsText(baggage.currentStatus || baggage.status, 120)} | Flight: ${flightRoute}`
    };
    await appendCbsCase(record);
    return res.status(201).json({ created: true, record });
  } catch (err) {
    console.error('CBS baggage create case error:', err);
    return res.status(500).json({ error: err?.message || 'CBS baggage case creation failed' });
  }
});

app.post('/cbs-cases', async (req, res) => {
  try {
    const body = req.body || {};
    const email = sanitizeCbsText(body.email, 160).toLowerCase();
    if (!isValidEmail(email)) return res.status(400).json({ error: 'Valid passenger email is required' });
    const passengerName = sanitizeCbsText(body.passengerName, 160);
    if (!passengerName) return res.status(400).json({ error: 'Passenger name is required' });
    const caseType = sanitizeCbsText(body.caseType, 10).toUpperCase();
    if (!['AHL', 'DPR'].includes(caseType)) return res.status(400).json({ error: 'Case type must be AHL or DPR' });
    const bagTagReport = body.formVersion === 3;
    const photoReport = [2, 3].includes(body.formVersion);
    let bagIdentifications;
    try { bagIdentifications = photoReport ? CbsReport.normalizeBags(body.bagIdentifications) : []; }
    catch(error) { return res.status(400).json({error:error.message}); }
    const firstFlight = Array.isArray(body.flightRows) ? body.flightRows[0] || {} : {};
    if (!sanitizeCbsText(body.phone, 80)) return res.status(400).json({ error: 'Phone is required' });
    if (!bagTagReport && !sanitizeCbsText(body.ticketNumber, 80)) return res.status(400).json({ error: 'Ticket number is required' });
    if (!bagTagReport && (!sanitizeCbsText(firstFlight.flightNo, 20) || !sanitizeCbsText(firstFlight.flightDate, 20) || (!photoReport && (!sanitizeCbsText(firstFlight.origin, 20) || !sanitizeCbsText(firstFlight.destination, 20))))) return res.status(400).json({ error: 'First flight row is required' });
    let delivery;
    try { delivery = PirDelivery.normalize(body); }
    catch (error) { return res.status(400).json({ error: error.message }); }
    const normalizedBagTags = normalizeCbsBagTags(bagTagReport ? bagIdentifications.map(bag=>bag.tag) : body.bagTags || body.bagTag);
    if (!normalizedBagTags && !photoReport) return res.status(400).json({ error: 'Bag tag is required' });
    if (!sanitizeCbsText(body.issueDate, 40)) return res.status(400).json({ error: 'Issue date is required' });
    if (!body.passengerSignature) return res.status(400).json({ error: 'Passenger signature is required' });
    const now = new Date().toISOString();
    let attachments = sanitizeCbsAttachments(body.attachments);
    if (!Array.isArray(body.attachments) || body.attachments.length > 6 || attachments.length !== body.attachments.length) {
      return res.status(400).json({ error: 'Use no more than 6 attachments in total, including bag tags, boarding pass and all photos, with each file no larger than 3 MB.' });
    }
    if (attachments.some(attachment => Buffer.from(attachment.contentBase64, 'base64').length > 3 * 1024 * 1024)) return res.status(400).json({ error: 'Each attachment must be 3 MB or smaller.' });
    const missingAttachmentTypes = missingRequiredCbsAttachmentTypes(attachments, caseType, body.evidenceVersion);
    if (missingAttachmentTypes.length) return res.status(400).json({ error: 'Missing required baggage attachments: ' + missingAttachmentTypes.join(', ') });
    const requiredBagTypes = caseType === 'DPR' ? ['bagtag', 'damagephoto', 'tagonbag'] : ['bagtag'];
    const bagCount = Array.isArray(body.bagIdentifications) ? body.bagIdentifications.length : normalizedBagTags.split('/').length;
    for (let bagNumber = 1; body.evidenceVersion === 1 && bagNumber <= bagCount; bagNumber++) {
      if (requiredBagTypes.some(type => !attachments.some(item => item.bagNumber === bagNumber && item.attachmentType.toLowerCase() === type))) return res.status(400).json({error:'Each bag needs its receipt and required baggage photos.'});
    }
    if (body.evidenceVersion === 1 && caseType === 'DPR' && attachments.some(item => ['damagephoto','tagonbag'].includes(item.attachmentType.toLowerCase()) && !item.mimeType.startsWith('image/'))) return res.status(400).json({error:'Damage and tag-on-bag evidence must be photos.'});
    const otherAttachmentCount = attachments.filter((attachment) => String(attachment.attachmentType || '').trim().toLowerCase() === 'other').length;
    if (otherAttachmentCount > 4) return res.status(400).json({ error: 'Use no more than 4 Others attachments.' });
    if (photoReport && !bagTagReport && (!/^[A-Z0-9]{2,3}\d{1,4}$/i.test(String(firstFlight.flightNo || '').trim()) || !/^\d{4}-\d{2}-\d{2}$/.test(String(firstFlight.flightDate || '')))) return res.status(400).json({error:'Valid flight number and date are required'});
    if (bagTagReport) { try { CbsReport.validateBagTagPhotos(bagIdentifications, attachments); } catch(error) { return res.status(400).json({error:error.message}); } }
    let damagedBags;
    if(bagTagReport&&caseType==='DPR'&&body.damagedBags!==undefined){try{damagedBags=CbsReport.normalizeDamagedBags(body.damagedBags,bagIdentifications);}catch(error){return res.status(400).json({error:error.message});}}
    const contentsRows = bagTagReport ? bagIdentifications.flatMap(bag=>(bag.contentsRows||[]).map(item=>({category:`Bag ${bag.number} · ${item.category}`,description:item.description}))) : buildCbsContentsRows(body);
    const record = {
      ...(photoReport ? {formVersion:body.formVersion,bagIdentifications,flightRows:bagTagReport?[]:[{flightNo:sanitizeCbsText(firstFlight.flightNo,20).toUpperCase(),flightDate:sanitizeCbsText(firstFlight.flightDate,20)}],tagPhotoCount:attachments.filter(a=>a.attachmentType==='bagTag').length,damageAreas:Array.isArray(body.damageAreas)?body.damageAreas.filter(x=>['front','back','left','right','top','bottom'].includes(x)):[]} : {}),
      ...(damagedBags?{damagedBags}:{}),
      ...(body.evidenceVersion === 1 ? {evidenceVersion:1} : {}),
      caseType,
      status: 'Open',
      passengerName,
      email,
      phone: sanitizeCbsText(body.phone, 80),
      ticketNumber: sanitizeCbsText(body.ticketNumber, 80),
      classOfTravel: sanitizeCbsText(body.classOfTravel, 40).toUpperCase(),
      departureOrigin: sanitizeCbsText(body.departureOrigin, 40).toUpperCase(),
      language: sanitizeCbsText(body.language, 5) === 'zh' ? 'zh' : 'en',
      flightRoute: photoReport ? '' : buildCbsFlightRoute(body),
      bagTag: normalizedBagTags,
      destinationOnBags: sanitizeCbsText(body.destinationOnBags, 80).toUpperCase(),
      ...delivery,
      ...(caseType === 'DPR' ? {permanentAddress:sanitizeCbsText(body.dprAddress, 500)} : {}),
      ahlBagDescription: sanitizeCbsText(body.ahlBagDescription, 500),
      ahlBagBrandTag: sanitizeCbsText(body.ahlBagBrandTag, 200),
      ahlBagType: sanitizeCbsText(body.ahlBagType, 160),
      ahlFeatures: sanitizeCbsText(body.ahlFeatures, 500),
      ahlOtherFeatures: sanitizeCbsText(body.ahlOtherFeatures, 500),
      ahlContents: sanitizeCbsText(body.ahlContents, 1000),
      dprDamageLevel: sanitizeCbsText(body.dprDamageLevel, 40),
      dprBagInfo: sanitizeCbsText(body.dprBagInfo, 500),
      dprAddress: sanitizeCbsText(body.dprAddress, 500),
      dprBagType: sanitizeCbsText(body.dprBagType, 160),
      dprInnerDamage: sanitizeCbsText(body.dprInnerDamage, 1000),
      additionalInformation: sanitizeCbsText(body.additionalInformation, 1000),
      contentsRows,
      contentsDetails: cbsContentsText(contentsRows),
      issueDate: sanitizeCbsText(body.issueDate, 40),
      passengerSignature: body.passengerSignature ? 'Included in report' : '',
      passengerSignatureDataUrl: body.passengerSignature,
      damageSketch: body.damageSketch,
      submittedAt: now,
      updatedAt: now,
      updateNote: 'Case created'
    };
    await appendCbsCase(record);
    const reportAttachments = photoReport ? await CbsReport.prepareReportAttachments(attachments) : attachments;
    const pdfBuffer = createPirPdf({...record, reportAttachments});
    // Email and Discord both receive the same attachments. Run the independent
    // deliveries together so a multi-file submission does not have to keep the
    // mobile request open for the sum of both upload times.
    const emailDelivery = sendCbsCaseEmail({
        passengerEmail: record.email,
        subject: '[DO NOT REPLY] China Eastern Baggage Case',
        html: buildCbsEmailHtml(record),
        emailContext:{...record,template:'received'},
        pdfBuffer,
        filename: 'baggage-report.pdf',
        attachments
      })
      .then((emailResults) => ({ emailResults, emailError: '' }))
      .catch((mailErr) => {
        console.error('CBS case email error:', mailErr);
        return { emailResults: [], emailError: cbsEmailErrorMessage(mailErr) };
      })
      .then(async (delivery) => {
        await logCbsCaseEmail({ record, emailError:delivery.emailError }, { title:CbsEmailLog.CREATED_TITLE, by:'System', eventAt:record.submittedAt });
        return delivery;
      });
    const discordDelivery = sendCbsAttachmentsToDiscord(record, attachments, pdfBuffer)
      .then((discord) => ({ discord, discordError: '' }))
      .catch((discordErr) => {
        console.error('CBS attachments Discord post failed:', discordErr);
        return { discord: null, discordError: discordErr?.message || 'CBS attachments Discord post failed.' };
      });
    const deliveryWaitMs = Math.max(1000, Number(process.env.CBS_CREATE_DELIVERY_WAIT_MS) || 15000);
    let deliveryPending = false;
    const completedDeliveries = await Promise.race([
      Promise.all([emailDelivery, discordDelivery]),
      new Promise((resolve) => setTimeout(() => {
        deliveryPending = true;
        resolve([{ emailResults: [], emailError: '' }, { discord: null, discordError: '' }]);
      }, deliveryWaitMs))
    ]);
    const [{ emailResults, emailError }, { discord, discordError }] = completedDeliveries;
    return res.status(201).json({ created: true, record, emailResults, emailError, discord, discordError, deliveryPending });
  } catch (err) {
    console.error('CBS case create error:', err);
    return res.status(500).json({ error: err?.message || 'CBS case save failed' });
  }
});

// Save whether a case email was really accepted for sending. The email has already
// been attempted, so a logging problem must never fail the request.
async function logCbsCaseEmail({ record, emailError = '' }, { title, to, by, eventAt }) {
  try {
    await recordCbsCaseEmail({ rowNumber:record?.rowNumber, submittedAt:record?.submittedAt, eventAt, title, to:to || record?.email, by, error:emailError });
  } catch (error) {
    console.error('CBS email log error:', error);
  }
}

// Rebuild a sent CBS email for Case Activity's Preview button. Email bodies are not
// stored, so this renders the same template and email layout from the case as it is now.
// Read-only: nothing is sent. Under /cbs-*, so only approved MUFC computers can call it.
function cbsEmailPreviewMessage(title, record, { availableDate = '', estimatedArrivalTime = '' } = {}) {
  switch (title) {
    case 'Pick-up Bags - available': case 'Contact PAX to Pick-up Bags': return baggagePickupAtLaxEmail(record);
    case 'Pick-up Bags - future available': return baggageFuturePickupAtLaxEmail(record, availableDate);
    case 'Baggage transfer status update - ETA': return rushToLaxInformationEmail(record, record.worldTracerFileNumber || '', estimatedArrivalTime);
    case 'Address Confirm Request Email': return addressConfirmRequestEmail(record);
    case 'Baggage Pick-Up / Delivery Method Confirmation': return baggagePickupDeliveryMethodConfirmationEmail(record);
    case 'Sent authorization form to passenger': case 'Require Open Bag Authorization at PVG': return openBagAuthorizationPvgEmail(record);
    case 'Explanation - Baggage Open by Custom': return baggageInspectionExplanationEmail(record);
    case 'Reason: Baggage Picked Up by Another Passenger': return baggagePickedUpByAnotherPassengerEmail(record);
    case 'Pick up Wrong bags': return incorrectBaggagePickupEmail(record);
    case 'Sent Open Bag Authorization to PVG': return signedOpenBagAuthorizationToPvgEmail(record);
    // Emails sent automatically by a case update (titles from cbsEmailLog.js).
    case 'Case Created Confirmation': return { subject:'[DO NOT REPLY] China Eastern Baggage Case', html:buildCbsEmailHtml(record), emailContext:{ ...record, template:'received' } };
    case 'WorldTracer File Number': return worldTracerUpdateEmail(record, record.worldTracerFileNumber || '');
    case 'Requested Bags': return requestedBagsUpdateEmail(record, record.worldTracerFileNumber || '');
    case 'Shipping - ADC Delivery': case 'Shipping - MBI Delivery': return adcShippingUpdateEmail(record, record.worldTracerFileNumber || '');
    case 'Shipping - FedEx Delivery': return fedexShippingUpdateEmail(record, record.worldTracerFileNumber || '', record.trackingNumber, record.shippingAddress);
    case 'Shipping - Pick Up at Airport': return airportPickupClosureEmail(record, record.worldTracerFileNumber || '');
    case 'Shipping - Passenger Pay for Shipping': return passengerPaidShippingEmail(record, record.worldTracerFileNumber || '');
    case 'Lost Baggage - Case Closed': return lostBaggageUpdateEmail(record, record.worldTracerFileNumber || '');
    case 'Final Destination make Report': return finalDestinationReportEmail(record);
    default: return null;
  }
}

app.get('/cbs-email-preview', async (req, res) => {
  try {
    const kind = req.query.kind === 'onhand' ? 'onhand' : 'passenger';
    const rowNumber = sanitizeCbsText(req.query.row, 20);
    const title = sanitizeCbsText(req.query.title, 160);
    const detail = sanitizeCbsText(req.query.text, 500);
    const pick = (name) => (detail.match(new RegExp(name + ':\\s*(\\d{4}-\\d{2}-\\d{2})', 'i')) || [])[1] || '';
    const rows = kind === 'onhand' ? await getCbsUnresolvedBaggageCases({ includeResolved: true }) : await getCbsCases();
    const record = rows.find((row) => String(row.rowNumber) === rowNumber);
    if (!record) return res.status(404).json({ error: 'Case not found' });
    const message = cbsEmailPreviewMessage(title, record, { availableDate: pick('Available Date'), estimatedArrivalTime: pick('Estimated (?:Arrival Time|arrival date)') });
    if (!message) return res.status(404).json({ error: 'No preview for this email' });
    const html = require('./cbsReport').emailShell({ subject: message.subject, html: message.html, text: message.text, record: message.emailContext });
    res.set('Cache-Control', 'no-store');
    return res.json({ subject: message.subject, html });
  } catch (err) {
    console.error('CBS email preview error:', err);
    return res.status(500).json({ error: 'Email preview failed' });
  }
});

// "$1,234.5" → "1234.50"; '' clears the price, null is not a price.
function cbsInvoicePrice(value) {
  const text = sanitizeCbsText(value, 40).replace(/[$,\s]/g, '');
  if (!text) return '';
  return /^\d{1,7}(?:\.\d{1,2})?$/.test(text) ? Number(text).toFixed(2) : null;
}

app.post('/cbs-cases/:rowNumber/update', async (req, res) => {
  try {
    // Only the invoice of a shipment that was already saved: no passenger email, no new event.
    if (req.body?.type === 'shipping_invoice') {
      const price = cbsInvoicePrice(req.body.price);
      if (price === null) return res.status(400).json({ error: 'Enter the price as a number, for example 125.50' });
      const invoice = await updateCbsShippingInvoice(req.params.rowNumber, { invoiceNumber: sanitizeCbsText(req.body.invoiceNumber, 80).toUpperCase(), price });
      if (invoice.notFound) return res.status(404).json({ error: 'Case not found' });
      if (invoice.notFedex) return res.status(400).json({ error: 'Only a FedEx shipment has an invoice' });
      return res.json(invoice);
    }
    const updateFields = buildCbsUpdateFields(req.body || {});
    if (updateFields?.updateEvent) updateFields.updateEvent.by = sanitizeCbsText(req.body?.updatedBy, 160);
    if (updateFields?.followUpEvent) updateFields.followUpEvent.by = sanitizeCbsText(req.body?.updatedBy, 160);
    if (!updateFields || updateFields.error) return res.status(400).json({ error: updateFields?.error || 'Valid case update details are required' });
    const isSignedPvgEmail = updateFields.updateEvent?.key === 'email' && updateFields.updateEvent.title === 'Sent Open Bag Authorization to PVG';
    const emailAttachments = isSignedPvgEmail ? sanitizeCbsAttachments(req.body?.attachments) : [];
    if (isSignedPvgEmail && emailAttachments.length !== 1) {
      return res.status(400).json({ error: 'A signed Letter of Authorization attachment is required' });
    }
    const result = await updateCbsCase(req.params.rowNumber, updateFields);
    if (result.notFound) return res.status(404).json({ error: 'Case not found' });
    if (result.noDelivery) return res.status(400).json({ error: 'A damage (DPR) case has no delivery information' });
    if (updateFields.updateEvent?.key === 'upcoming_rush') {
      Object.assign(result, await finishUpcomingRushUpdate(result.record, updateFields.updateEvent, sanitizeCbsText(req.body?.updatedBy, 160)));
    }
    if (updateFields.updateEvent?.key === 'worldtracer') {
      const fileNumber = updateFields.updateEvent.fields[0][1];
      const record = { ...result.record, worldTracerFileNumber: fileNumber };
      if (!updateFields.skipPassengerEmail) {
        const message = worldTracerUpdateEmail(record, fileNumber);
        try {
          result.email = await sendCbsCaseEmail({
            passengerEmail: record.email,
            subject: message.subject,
            html: message.html, emailContext:message.emailContext,
            ccOperations: false
          });
        } catch (mailErr) {
          result.emailError = cbsEmailErrorMessage(mailErr);
          console.error('CBS WorldTracer update email error:', mailErr);
        }
      }
      if (String(record.caseType || '').toUpperCase() === 'DPR') {
        try {
          result.discord = await sendDprWorldTracerUpdateToDiscord(record, fileNumber);
        } catch (discordErr) {
          result.discordError = discordErr?.message || 'DPR WorldTracer Discord notification failed.';
          console.error('CBS DPR WorldTracer Discord notification error:', discordErr);
        }
      }
    }
    if (updateFields.updateEvent?.key === 'requested_bags') {
      const record = result.record;
      const fileNumber = record.worldTracerFileNumber || '';
      const message = requestedBagsUpdateEmail(record, fileNumber);
      try {
        result.email = await sendCbsCaseEmail({
          passengerEmail: record.email,
          subject: message.subject,
          html: message.html, emailContext:message.emailContext,
          text: message.text,
          ccOperations: false
        });
      } catch (mailErr) {
        result.emailError = cbsEmailErrorMessage(mailErr);
        console.error('CBS requested bags update email error:', mailErr);
      }
    }
    if (updateFields.updateEvent?.key === 'email') {
      const record = result.record;
      const pickupEmail = updateFields.updateEvent.title === 'Pick-up Bags - available';
      const futurePickupEmail = updateFields.updateEvent.title === 'Pick-up Bags - future available';
      const transferEtaEmail = updateFields.updateEvent.title === 'Baggage transfer status update - ETA';
      const addressConfirmEmail = updateFields.updateEvent.title === 'Address Confirm Request Email';
      const pickupDeliveryMethodEmail = updateFields.updateEvent.title === 'Baggage Pick-Up / Delivery Method Confirmation';
      const requirePvgAuthorizationEmail = ['Sent authorization form to passenger', 'Require Open Bag Authorization at PVG'].includes(updateFields.updateEvent.title);
      const baggageInspectionEmail = updateFields.updateEvent.title === 'Explanation - Baggage Open by Custom';
      const anotherPassengerEmail = updateFields.updateEvent.title === 'Reason: Baggage Picked Up by Another Passenger';
      const wrongBagsEmail = updateFields.updateEvent.title === 'Pick up Wrong bags';
      const estimatedArrivalTime = updateFields.updateEvent.fields.find(([key]) => key === 'Estimated Arrival Time')?.[1] || '';
      const availableDate = updateFields.updateEvent.fields.find(([key]) => key === 'Available Date')?.[1] || '';
      const message = anotherPassengerEmail ? baggagePickedUpByAnotherPassengerEmail(record) : pickupEmail
        ? baggagePickupAtLaxEmail(record)
        : (futurePickupEmail
          ? baggageFuturePickupAtLaxEmail(record, availableDate)
          : (transferEtaEmail
            ? rushToLaxInformationEmail(record, record.worldTracerFileNumber || '', estimatedArrivalTime)
            : (addressConfirmEmail
              ? addressConfirmRequestEmail(record)
              : (pickupDeliveryMethodEmail
                ? baggagePickupDeliveryMethodConfirmationEmail(record)
                : (requirePvgAuthorizationEmail
                  ? openBagAuthorizationPvgEmail(record)
                  : (baggageInspectionEmail ? baggageInspectionExplanationEmail(record) : (wrongBagsEmail ? incorrectBaggagePickupEmail(record) : signedOpenBagAuthorizationToPvgEmail(record))))))));
      const emailTo = pickupEmail || futurePickupEmail || transferEtaEmail || addressConfirmEmail || pickupDeliveryMethodEmail || requirePvgAuthorizationEmail || baggageInspectionEmail || wrongBagsEmail || anotherPassengerEmail ? record.email : updateFields.updateEvent.fields.find(([key]) => key === 'Email To')?.[1];
      try {
        if (requirePvgAuthorizationEmail) {
          const authorizationForm = await getCbsOpenBagAuthorizationPdf();
          result.email = await sendCbsCaseEmail({ passengerEmail:emailTo, subject:message.subject, html:message.html, emailContext:message.emailContext, text:message.text, pdfBuffer:authorizationForm.buffer, filename:authorizationForm.name, ccOperations:false });
        } else {
          result.email = await sendCbsCaseEmail({ passengerEmail:emailTo, subject:message.subject, html:message.html, emailContext:message.emailContext, text:message.text, attachments:emailAttachments, ccOperations:false });
        }
      } catch (mailErr) {
        result.emailError = cbsEmailErrorMessage(mailErr);
        console.error(transferEtaEmail ? 'CBS baggage transfer ETA email error:' : (pickupEmail ? 'CBS baggage pickup passenger email error:' : 'CBS signed PVG authorization email error:'), mailErr);
      }
    }
    const shippedMethod = updateFields.updateEvent?.key === 'shipping'
      ? new Map(updateFields.updateEvent.fields || []).get('Shipping Method')
      : '';
    const courierDeliveryMethods = ['ADC - All Day Courier', 'MBI DELIVERY'];
    if (courierDeliveryMethods.includes(shippedMethod)) {
      const record = result.record;
      const fileNumber = record.worldTracerFileNumber || '';
      const message = adcShippingUpdateEmail(record, fileNumber);
      try {
        result.email = await sendCbsCaseEmail({ passengerEmail: record.email, subject: message.subject, html: message.html, emailContext:message.emailContext, text: message.text, ccOperations: false });
      } catch (mailErr) {
        result.emailError = cbsEmailErrorMessage(mailErr);
        console.error('CBS ADC shipping update email error:', mailErr);
      }
    }
    if (updateFields.updateEvent?.key === 'shipping' && updateFields.updateEvent.fields.some(([key, value]) => key === 'Shipping Method' && value === 'FedEx Delivery')) {
      const record = result.record;
      const fileNumber = record.worldTracerFileNumber || '';
      const message = fedexShippingUpdateEmail(record, fileNumber, record.trackingNumber, record.shippingAddress);
      try {
        result.email = await sendCbsCaseEmail({ passengerEmail: record.email, subject: message.subject, html: message.html, emailContext:message.emailContext, text: message.text, ccOperations: false });
      } catch (mailErr) {
        result.emailError = cbsEmailErrorMessage(mailErr);
        console.error('CBS FedEx shipping update email error:', mailErr);
      }
    }
    if (updateFields.updateEvent?.key === 'shipping' && updateFields.updateEvent.fields.some(([key, value]) => key === 'Shipping Method' && value === 'Pick Up at Airport')) {
      const record = result.record;
      const fileNumber = record.worldTracerFileNumber || '';
      const message = airportPickupClosureEmail(record, fileNumber);
      try {
        result.email = await sendCbsCaseEmail({ passengerEmail: record.email, subject: message.subject, html: message.html, emailContext:message.emailContext, text: message.text, ccOperations: false });
      } catch (mailErr) {
        result.emailError = cbsEmailErrorMessage(mailErr);
        console.error('CBS airport pickup closure email error:', mailErr);
      }
    }
    if (updateFields.updateEvent?.key === 'shipping' && updateFields.updateEvent.fields.some(([key, value]) => key === 'Shipping Method' && value === 'Passenger Pay for Shipping')) {
      const record = result.record;
      const fileNumber = record.worldTracerFileNumber || '';
      const message = passengerPaidShippingEmail(record, fileNumber);
      try {
        result.email = await sendCbsCaseEmail({ passengerEmail: record.email, subject: message.subject, html: message.html, emailContext:message.emailContext, text: message.text, ccOperations: false });
      } catch (mailErr) {
        result.emailError = cbsEmailErrorMessage(mailErr);
        console.error('CBS passenger-paid shipping email error:', mailErr);
      }
    }
    if (updateFields.updateEvent?.key === 'final_destination') {
      const message = finalDestinationReportEmail(result.record);
      try {
        result.email = await sendCbsCaseEmail({ passengerEmail: result.record.email, subject: message.subject, html: message.html, emailContext:message.emailContext, text: message.text, ccOperations: false });
      } catch (mailErr) {
        result.emailError = cbsEmailErrorMessage(mailErr);
        console.error('CBS final destination email error:', mailErr);
      }
    }
    if (updateFields.updateEvent?.key === 'lost') {
      const record = result.record;
      const fileNumber = record.worldTracerFileNumber || '';
      const message = lostBaggageUpdateEmail(record, fileNumber);
      try {
        result.email = await sendCbsCaseEmail({ passengerEmail: record.email, subject: message.subject, html: message.html, emailContext:message.emailContext, text: message.text, ccOperations: false });
      } catch (mailErr) {
        result.emailError = cbsEmailErrorMessage(mailErr);
        console.error('CBS lost baggage email error:', mailErr);
      }
      try {
        result.discord = await sendLostBaggageUpdateToDiscord(fileNumber);
      } catch (discordErr) {
        result.discordError = discordErr?.message || 'Lost baggage Discord notification failed.';
        console.error('CBS lost baggage Discord notification error:', discordErr);
      }
    }
    if (result.email || result.emailError) {
      const event = updateFields.updateEvent;
      const to = event.title === 'Sent Open Bag Authorization to PVG' ? new Map(event.fields).get('Email To') : result.record.email;
      await logCbsCaseEmail(result, { title:CbsEmailLog.titleFor(event), to, by:event.by, eventAt:result.record.updatedAt });
    }
    return res.json(result);
  } catch (err) {
    console.error('CBS case update error:', err);
    return res.status(500).json({ error: err?.message || 'CBS case update failed' });
  }
});

app.post('/cbs-cases/:rowNumber/link-on-hand', async (req, res) => {
  try {
    const onHandId = sanitizeCbsText(req.body?.onHandId, 120);
    const updatedBy = sanitizeCbsText(req.body?.updatedBy, 160);
    const record = (await getCbsCases()).find((row) => String(row.rowNumber) === String(req.params.rowNumber));
    const onHand = (await getCbsUnresolvedBaggageCases()).find((row) => String(row.rowNumber) === onHandId && !row.resolvedAt);
    if (!record || !onHand) return res.status(404).json({ error:'Passenger Filed or On-hand case not found' });
    const upcomingEvent = (record.updateEvents || []).filter((event) => event.key === 'upcoming_rush').at(-1);
    const rushTag = new Map(upcomingEvent?.fields || []).get('Rush Tag');
    if (!rushTag || normalizedCbsLinkTag(rushTag) !== normalizedCbsLinkTag(onHand.bagTag)) return res.status(409).json({ error:'Rush Tag no longer matches this On-hand bag' });
    const worldTracerFileNumber = sanitizeCbsText(record.worldTracerFileNumber, 120).toUpperCase();
    if (worldTracerFileNumber) await updateCbsUnresolvedBaggageWorldTracer(onHandId, worldTracerFileNumber, updatedBy);
    await resolveCbsUnresolvedBaggageCase(onHandId, 'linked-passenger-file', `Linked to ${worldTracerFileNumber || 'Passenger Filed'} | Bag tag: ${onHand.bagTag}`, updatedBy);
    const result = await updateCbsCase(req.params.rowNumber, {
      status:record.status,
      updateNote:`ON-HAND MATCH | Bag Tag: ${onHand.bagTag}`,
      updateEvent:{ key:'on_hand_match', title:'On-hand Match', by:updatedBy, fields:[['Bag Tag', onHand.bagTag], ...(worldTracerFileNumber ? [['WorldTracer', worldTracerFileNumber]] : [])] }
    });
    return res.json({ linked:true, record:result.record });
  } catch (err) {
    console.error('CBS On-hand link error:', err);
    return res.status(500).json({ error:err?.message || 'On-hand link failed' });
  }
});

app.post('/cbs-cases/:rowNumber/comments/delete', async (req, res) => {
  try {
    const at = sanitizeCbsText(req.body?.at, 40);
    const comment = sanitizeCbsText(req.body?.comment, 500);
    if (!at || !comment) return res.status(400).json({ error:'A comment identifier is required' });
    const result = await deleteCbsCaseComment(req.params.rowNumber, { at, comment });
    if (result.notFound) return res.status(404).json({ error:'Case not found' });
    if (result.commentNotFound) return res.status(404).json({ error:'Comment not found or already deleted' });
    if (result.invalid) return res.status(400).json({ error:'A valid comment is required' });
    return res.json(result);
  } catch (err) {
    console.error('CBS comment delete error:', err);
    return res.status(500).json({ error:err?.message || 'Comment delete failed' });
  }
});

app.post('/cbs-unresolved-baggage/:rowNumber/comments/delete', async (req, res) => {
  try {
    const at = sanitizeCbsText(req.body?.at, 40);
    const comment = sanitizeCbsText(req.body?.comment, 500);
    if (!at || !comment) return res.status(400).json({ error:'A comment identifier is required' });
    const result = await deleteCbsUnresolvedBaggageComment(req.params.rowNumber, { at, comment });
    if (result.notFound) return res.status(404).json({ error:'On-hand case not found' });
    if (result.commentNotFound) return res.status(404).json({ error:'Comment not found or already deleted' });
    return res.json(result);
  } catch (err) {
    console.error('CBS On-hand comment delete error:', err);
    return res.status(500).json({ error:err?.message || 'On-hand comment delete failed' });
  }
});

app.get('/test-baggage-report', async (req, res) => {
  try {
    const rows = await getTestBaggageReportRows({ from: req.query.from, to: req.query.to, bagTag: req.query.bagTag });
    return res.json({ rows, source: 'sheet' });
  } catch (err) {
    console.error('Test baggage report error:', err);
    return res.status(500).json({ error: err?.message || 'Baggage report lookup failed' });
  }
});

app.get('/test-baggage/:bagTag', async (req, res) => {
  try {
    const bagTag = normalizeTestBagTag(req.params.bagTag);
    if (!isValidTestBagTag(bagTag)) return res.status(400).json({ error: 'Bag tag must match MU123456, B6123456, or 3U515289 format' });
    const record = await findTestBaggageByTag(bagTag);
    return res.json({ found: Boolean(record), record });
  } catch (err) {
    console.error('Test baggage lookup error:', err);
    return res.status(500).json({ error: err?.message || 'Baggage lookup failed' });
  }
});

app.post('/test-baggage', async (req, res) => {
  try {
    const noTag = req.body?.noTag === true;
    const bagTag = noTag ? "No Tag" : normalizeTestBagTag(req.body?.bagTag);
    if (!noTag && !isValidTestBagTag(bagTag)) return res.status(400).json({ error: 'Bag tag must match MU123456, B6123456, or 3U515289 format' });
    const direction = cleanBodyText(req.body?.direction, 20).toLowerCase();
    if (!['inbound', 'outbound'].includes(direction)) return res.status(400).json({ error: 'Direction must be inbound or outbound' });
    if (noTag && (direction !== 'inbound' || !['Passenger bag', 'Inbound rush'].includes(req.body?.bagType) || String(req.body?.location || '').trim().toLowerCase() !== 'office')) {
      return res.status(400).json({ error: 'No Tag bags must be inbound Passenger bag or Inbound rush at Office' });
    }
    const date = cleanBodyText(req.body?.date, 20);
    if (!/^\d{4}-\d{2}-\d{2}$/.test(date)) return res.status(400).json({ error: 'Missing or invalid date' });
    const flight = cleanBodyText(req.body?.flight, 20).toUpperCase();
    if (!/^[A-Z]{2}\d{1,4}[A-Z]?$/.test(flight)) return res.status(400).json({ error: 'Missing or invalid flight number' });
    const rushTagNumber = cleanBodyText(req.body?.rushTagNumber, 80).toUpperCase();
    if (rushTagNumber && !isValidRushBagTag(rushTagNumber)) return res.status(400).json({ error: 'RUSH tag must use an airline code followed by 6 digits, for example DL123456, B6123456, or 3U515289' });
    let bagIdentification;
    if (noTag) {
      const input = req.body?.bagIdentification || {};
      bagIdentification = {color:cleanBodyText(input.color, 10).toUpperCase(), type:cleanBodyText(input.type, 10).toUpperCase(), descriptors:cleanBodyText(input.descriptors, 80).toUpperCase()};
      const elements = bagIdentification.descriptors.split(',').map(value => value.trim()).filter(Boolean);
      if ((bagIdentification.color && !BaggageGuide.colors.some(item => item[0] === bagIdentification.color))
        || (bagIdentification.type && !BaggageGuide.types.some(item => item[0] === bagIdentification.type))
        || elements.length > 3 || new Set(elements).size !== elements.length
        || elements.some(code => !BaggageGuide.descriptors.some(item => item[0] === code))
        || (elements.includes('X-M') && elements.some(code => code !== 'X-M' && BaggageGuide.descriptors.find(item => item[0] === code)?.[5] === 'material'))
        || (elements.includes('X-E') && elements.some(code => code !== 'X-E' && BaggageGuide.descriptors.find(item => item[0] === code)?.[5] === 'external'))) {
        return res.status(400).json({error:'Select valid baggage color, type, and up to 3 compatible descriptive elements'});
      }
      bagIdentification.descriptors = elements.join(',');
    }
    const saveRecord = noTag ? appendCbsUnresolvedBaggageCase : appendTestBaggageRecord;
    const result = await saveRecord({
      bagIdentification,
      bagTag,
      direction,
      flight,
      date,
      bagType: cleanBodyText(req.body?.bagType, 80),
      location: cleanBodyText(req.body?.location, 120),
      status: cleanBodyText(req.body?.status, 80) || (direction === 'inbound' ? 'Bag location update' : ''),
      comment: cleanBodyText(req.body?.comment, 500),
      rushTagNumber,
      rushToWhere: cleanBodyText(req.body?.rushToWhere, 120),
      akeNumber: cleanBodyText(req.body?.akeNumber, 80),
      worldTracerFileNumber: cleanBodyText(req.body?.worldTracerFileNumber, 120),
      submittedBy: cleanBodyText(req.body?.submittedBy, 160)
    });
    if (!noTag) await linkOutboundRushBag(result, { ...req.body, bagTag, direction, date, flight, rushTagNumber });
    return res.status(result.created ? 201 : 200).json(result);
  } catch (err) {
    console.error('Test baggage create error:', err);
    if (err?.code === 429 || /quota exceeded|rate limit/i.test(String(err?.message || ''))) {
      res.set('Retry-After', '60');
      return res.status(429).json({ error: 'Google Sheets is temporarily busy. Please wait 60 seconds and submit again.' });
    }
    return res.status(500).json({ error: err?.message || 'Baggage save failed' });
  }
});

app.post('/test-baggage/:bagTag/update', async (req, res) => {
  try {
    const bagTag = normalizeTestBagTag(req.params.bagTag);
    if (!isValidTestBagTag(bagTag)) return res.status(400).json({ error: 'Bag tag must match MU123456, B6123456, or 3U515289 format' });
    const type = cleanBodyText(req.body?.type, 40).toLowerCase();
    if (!['rush', 'location', 'shipping'].includes(type)) return res.status(400).json({ error: 'Invalid update type' });
    const result = await updateTestBaggageRecord(bagTag, {
      type,
      updatedBy: cleanBodyText(req.body?.updatedBy, 160),
      rushTagNumber: cleanBodyText(req.body?.rushTagNumber, 80),
      rushToWhere: cleanBodyText(req.body?.rushToWhere, 120),
      akeNumber: cleanBodyText(req.body?.akeNumber, 80),
      worldTracerFileNumber: cleanBodyText(req.body?.worldTracerFileNumber, 120),
      comment: cleanBodyText(req.body?.comment, 500),
      location: cleanBodyText(req.body?.location, 120),
      trackingNumber: cleanBodyText(req.body?.trackingNumber, 160),
      shippingFee: cleanBodyText(req.body?.shippingFee, 80)
    });
    if (result.notFound) return res.status(404).json({ error: 'Bag not found' });
    return res.json(result);
  } catch (err) {
    console.error('Test baggage update error:', err);
    return res.status(500).json({ error: err?.message || 'Baggage update failed' });
  }
});

require('./reissueReports').mount(app);
const deniedPush = require('./has/server/approvalPush').getPushService(pbbService.employees.db);
require('./refuseReports').mount(app,{push:deniedPush,nameOf:user=>pbbService.profiles.linked(user)?.name,
  reviewers:require('./deniedReviewers').createReviewers({push:deniedPush})});
require('./caseReports').mount(app,{nameOf:user=>pbbService.profiles.linked(user)?.name,
  peopleOf:emails=>require('./cbsAvatars').lookupPeople(pbbService.employees,emails)});
require('./seatRequests').mount(app,{push:deniedPush,nameOf:user=>pbbService.profiles.linked(user)?.name,photoOf:require('./seatRequests').photosFrom(pbbService.employees.db)});
app.get('/reports/version', (req,res)=>{try{const db=require('./reportSqlite').local();db.ready();res.set('Cache-Control','no-store');res.json({revision:db.revision(),modules:Object.fromEntries(require('./reportSqlite').types.map(type=>[type,db.revision(type)]))});}catch(err){res.status(503).json({error:err.message});}});

app.get('/vip-report', async (req, res) => {
  try {
    const isoDate = String(req.query.date || '').trim();
    if (isoDate && !/^\d{4}-\d{2}-\d{2}$/.test(isoDate)) return res.status(400).json({ error: 'Invalid date' });
    const rows = require('./reportSqlite').local().query('vip',{from:req.query.from||isoDate,to:req.query.to||isoDate,flight:req.query.flight||''});
    return res.json({ rows, source: 'sqlite', scanned: true });
  } catch (err) {
    console.error('VIP report error:', err);
    return res.status(500).json({ error: err?.message || 'VIP report lookup failed' });
  }
});


app.get('/psm-report', async (req, res) => {
  try {
    const from = String(req.query.from || req.query.date || '').trim();
    const to = String(req.query.to || from).trim();
    const dateRe = /^\d{4}-\d{2}-\d{2}$/;
    if (!dateRe.test(from) || !dateRe.test(to)) return res.status(400).json({ error: 'Missing or invalid date range' });
    const fromDate = new Date(`${from}T00:00:00Z`);
    const toDate = new Date(`${to}T00:00:00Z`);
    if (Number.isNaN(fromDate.getTime()) || Number.isNaN(toDate.getTime()) || fromDate > toDate) {
      return res.status(400).json({ error: 'Invalid date range' });
    }
    const rows = require('./reportSqlite').local().query('psmMsg',{from,to,flight:req.query.flight||''});
    return res.json({ rows, source: 'sqlite' });
  } catch (err) {
    console.error('PSM report error:', err);
    return res.status(500).json({ error: err?.message || 'PSM report lookup failed' });
  }
});

// Use POST because the production web app calls this API cross-origin and the
// established CORS contract permits GET/POST/OPTIONS. A PATCH request is
// rejected by the browser during preflight before it can reach this handler.
app.post('/psm-report/remark', async (req, res) => {
  try {
    // The deterministic key can contain a newline when Detail has multiple
    // PSM/MSG lines. Do not pass it through cleanBodyText, which replaces
    // control characters and would prevent the Sheet row from matching.
    const key = String(req.body?.key || '').trim().slice(0, 5000);
    const remark = cleanBodyText(req.body?.remark, 1000);
    if (!key) return res.status(400).json({ error: 'Missing report row key' });
    const result = await updatePsmMsgReportRemark(key, remark);
    if (result.notFound) return res.status(404).json({ error: 'Authorization Report row not found' });
    return res.json(result);
  } catch (err) {
    console.error('Authorization Report remark update error:', err);
    return res.status(500).json({ error: err?.message || 'Remark save failed' });
  }
});

app.get('/inad-report', async (req, res) => {
  try {
    const rows = require('./reportSqlite').local().query('inad',{from:req.query.from||'',to:req.query.to||'',flight:req.query.flight||''});
    return res.json({ rows, source: 'sqlite' });
  } catch (err) {
    console.error('INAD report error:', err);
    return res.status(500).json({ error: err?.message || 'INAD report lookup failed' });
  }
});

app.get('/wch-report', async (req, res) => {
  try {
    const from = String(req.query.from || req.query.date || '').trim();
    const to = String(req.query.to || from).trim();
    const dateRe = /^\d{4}-\d{2}-\d{2}$/;
    if (!dateRe.test(from) || !dateRe.test(to)) return res.status(400).json({ error: 'Missing or invalid date range' });
    const fromDate = new Date(`${from}T00:00:00Z`);
    const toDate = new Date(`${to}T00:00:00Z`);
    if (Number.isNaN(fromDate.getTime()) || Number.isNaN(toDate.getTime()) || fromDate > toDate) {
      return res.status(400).json({ error: 'Invalid date range' });
    }
    const rows = await getWheelchairReportRows(from, to);
    return res.json({ rows, source: 'sqlite' });
  } catch (err) {
    console.error('WCH report error:', err);
    return res.status(500).json({ error: err?.message || 'WCH report lookup failed' });
  }
});

app.get(
  '/sales-report/meta',
  async (req, res) => {
    try {
      const flightNo = String(req.query.flightNo || '').toUpperCase();
      const flightDate = String(req.query.flightDate || '').toUpperCase();
      if (!flightNo || !flightDate) {
        return res.status(400).json({ error: 'Missing flightNo or flightDate' });
      }
      const meta = await getSalesReportMeta(flightNo, flightDate);
      return res.json(meta);
    } catch (err) {
      return res.status(500).json({ error: err?.message || 'Sales report lookup failed' });
    }
  }
);

app.get(
  '/sales-report/download',
  async (req, res) => {
    try {
      const flightNo = String(req.query.flightNo || '').toUpperCase();
      const flightDate = String(req.query.flightDate || '').toUpperCase();
      if (!flightNo || !flightDate) {
        return res.status(400).json({ error: 'Missing flightNo or flightDate' });
      }
      const result = await downloadSalesReportByFlight(flightNo, flightDate);
      if (!result) return res.status(404).json({ error: 'Sales report not found' });
      res.setHeader('Content-Type', 'application/vnd.ms-excel');
      res.setHeader('Content-Disposition', `attachment; filename="${result.fileName}"`);
      return res.send(Buffer.from(result.content));
    } catch (err) {
      return res.status(500).json({ error: err?.message || 'Sales report download failed' });
    }
  }
);


app.get('/sales-details-report', async (req, res) => {
  try {
    const from = String(req.query.from || req.query.date || '').trim();
    const to = String(req.query.to || from).trim();
    const dateRe = /^\d{4}-\d{2}-\d{2}$/;
    if (!dateRe.test(from) || !dateRe.test(to)) return res.status(400).json({ error: 'Missing or invalid date range' });
    const fromDate = new Date(`${from}T00:00:00Z`);
    const toDate = new Date(`${to}T00:00:00Z`);
    if (Number.isNaN(fromDate.getTime()) || Number.isNaN(toDate.getTime()) || fromDate > toDate) {
      return res.status(400).json({ error: 'Invalid date range' });
    }
    const result = await getSalesDetailsReportRows(from, to, {flight:req.query.flight||''});
    return res.json({ ...result, source: 'sqlite' });
  } catch (err) {
    console.error('Sales details report error:', err);
    return res.status(500).json({ error: err?.message || 'Sales details report lookup failed' });
  }
});

// Entry snapshots never read logs, email or report sources.
app.get('/dashboard-snapshot',async(req,res)=>{
  res.set('Cache-Control','no-store');
  const flight=normalizeSupportedFlight(req.query.flightNo),date=String(req.query.flightDate||operationalDate()).toUpperCase();
  if(!flight||date!==operationalDate())return res.status(400).json({error:'Choose today’s flight.'});
  try{
    const modules=flightModules.get(flight,date),complete=require('./flightModuleState').KEYS.every(key=>modules[key]?.complete);
    const operational=flightDayStore.get(flight,date);
    const saved=dashboardSySnapshot.get(flight,date);
    const sy=operational?{...(saved||{}),...operational}:complete?{flightNo:flight,flightDate:date,crewApis:{steps:Object.values(modules).filter(step=>step.key!=='fsc')}}:null;
    if(sy){flightModules.apply(sy,require('./flightModuleState').isoDate(date));const authContext=await resolveAuthContextFromRequest(req);sy.permissions=authContext.permissions;}
    return res.json({sy:flightAnswer(req,sy),allModulesComplete:complete});
  }catch(error){res.status(503).json({error:'Saved flight data is unavailable.'});}
});

app.get(

  '/search',

  async (req, res) => {

    try {

      const rawQuery =
        String(req.query.q || '')
          .trim()
          .toUpperCase();

      let q = rawQuery;

      q =
        q.replace(
          /^FF(?:\/|\s+)/i,
          ''
        );

      if (!q) {

        return res.json({

          error:
            'Missing query'
        });
      }

      // =========================
      // Date Search
      // Example:
      // 230/20APR
      // 7812545625555/20APR
      // MU5656565/20APR
      // 32A/20APR
      // =========================
      let date = null;
      let yearSuffix = null;

      const dateSuffixMatch =
        q.match(
          /^(.*)\/(\d{2}[A-Z]{3})(\d{2})?$/i
        );

      if (dateSuffixMatch) {

        q =
          dateSuffixMatch[1]
            .trim()
            .toUpperCase();

        date =
          dateSuffixMatch[2]
            .trim()
            .toUpperCase();

        yearSuffix =
          (dateSuffixMatch[3] || new Date().getUTCFullYear().toString().slice(-2))
            .trim()
            .toUpperCase();
      }

      // An optional flight number keeps irregular operations isolated from the
      // normal MU586 dashboard, for example: SY MU9586/09AUG26.
      const syRawMatch = rawQuery.match(
        /^SY(\+)?(?:\s+([A-Z]{2}\d{1,4}[A-Z]?))?(?:\/(\d{2}[A-Z]{3})(\d{2})?)?$/i
      );
      const isSYRawQuery = Boolean(syRawMatch);
      if (!isSYRawQuery) {
        return res.status(410).json({ error: 'Passenger lookup is unavailable. Only SY flight queries are supported.' });
      }


      const selectedFlight = normalizeSupportedFlight(req.query.flightNo || syRawMatch?.[2] || 'MU586');
      if (!selectedFlight || (syRawMatch?.[2] && syRawMatch[2] !== selectedFlight)) return res.status(400).json({ error: 'Flight does not match selection.' });
      const selectedDate = date ? date + yearSuffix : String(req.query.flightDate || operationalDate()).toUpperCase();
      if(req.query.core==='1'&&!date&&!syRawMatch?.[1]){
        const cached=dashboardSySnapshot.get(selectedFlight,selectedDate);
        if(cached){const authContext=await resolveAuthContextFromRequest(req);flightModules.apply(cached,require('./flightModuleState').isoDate(cached.flightDate));return res.json({sy:flightAnswer(req,{...cached,permissions:authContext.permissions}),core:true,cached:true});}
      }

      // =========================
      // Load Log
      // =========================
      let log = null;
      let eterm = null;

      // Archive
      if (date) {

        log =
          await getFlightLogByDate(
            date,
            yearSuffix
          );

        if (!log && !dateSuffixMatch?.[3]) {
          const previousYearSuffix = String(Number(yearSuffix) - 1).padStart(2, '0');
          log = await getFlightLogByDate(date, previousYearSuffix);
          if (log) yearSuffix = previousYearSuffix;
        }
      }

      // Today
      else {

        log =
          await getLatestFlightLog();
        if (!syRawMatch?.[1]) eterm = await etermLog.get(selectedFlight, selectedDate);
      }

      if (!log && !eterm) {

        return res.json({

          error:
            'Unable to load .log files'
        });
      }

      // =========================
      // Parse
      // =========================
      const preparationLog = log;
      log = scopedLog(log, selectedFlight, selectedDate);
      parseIncrementalLog(log);

      parsePDLog(log);

      if (normalizeBoardingFlight(selectedFlight)) {
        const pdNbrd = eterm ? eterm.nbrd : nbrdEntriesFromPd(preparationLog, selectedFlight, selectedDate);
        if (pdNbrd.length) boardingLive.saveNbrd(selectedFlight, pdNbrd, {}, selectedDate);
      }

      const syMatch = syRawMatch;
      if (syMatch) {
        const preferNextDay = Boolean(syMatch[1]) && !date;
        const requestedFlightNo = selectedFlight;
        const syDate = syMatch[3] ? syMatch[3].toUpperCase() : date;
        const syInfo = eterm ? eterm.sy : findSYInfo(log, syDate, {
          preferNextDay,
          preparationLog,
          completedSteps:flightModules.get(requestedFlightNo,require('./flightModuleState').shiftedDate(syDate?(syDate.length===5?syDate+selectedDate.slice(-2):syDate):selectedDate,preferNextDay?1:0)),
          preferredFlightNo: requestedFlightNo,
          strictPreferredFlight: true
        });
        if (!syInfo) {
          return res.json({ error: `No SY section found for ${requestedFlightNo}${syDate ? `/${syDate}` : ''}.` });
        }
        if(syInfo.flightDate===operationalDate()){
          const operational=flightDayStore.get(syInfo.flightNo,syInfo.flightDate);
          Object.assign(syInfo,{gate:operational?.gate||null,bdt:operational?.bdt||null,ed:operational?.ed||null,sd:operational?.sd||null});
        }
        // Tells the pages whether an empty list means "none" or "this server has no such data".
        syInfo.logSource = eterm ? 'eterm' : 'sy-bnd';
        const boardingNbrdVersion = boardingNbrdSnapshotVersion(selectedFlight, selectedDate, eterm ? eterm.signature : log);
        if (normalizeBoardingFlight(selectedFlight) && Array.isArray(syInfo.bnAudit)) {
          boardingLive.saveNbrd(selectedFlight, nbrdEntriesFromFb(syInfo.bnAudit), { version: boardingNbrdVersion }, selectedDate);
        }
        const year = Number(yearSuffix || new Date().getUTCFullYear().toString().slice(-2));
        const fullYear = year >= 100 ? year : (year >= 70 ? 1900 + year : 2000 + year);
        const m = String(syInfo.flightDate || '').toUpperCase().match(/(\d{2})([A-Z]{3})(\d{2})?/);
        const months = { JAN:'01', FEB:'02', MAR:'03', APR:'04', MAY:'05', JUN:'06', JUL:'07', AUG:'08', SEP:'09', OCT:'10', NOV:'11', DEC:'12' };
        const yearFromFlight = m?.[3] ? (2000 + Number(m[3])) : fullYear;
        const isoDate = m ? `${yearFromFlight}-${months[m[2]] || '01'}-${m[1]}` : '';
        if (eterm?.fscRate) flightModules.remember({ flightNo: syInfo.flightNo, fscRateSheetSync: { rate: eterm.fscRate, skipped: false, source: 'eterm' } }, isoDate);
        rememberCompletedPreflightSteps(syInfo, isoDate);
        applyCachedCompletedPreflightSteps(syInfo, isoDate);
        syInfo.fscRateSheetSync = flightModules.get(syInfo.flightNo,isoDate).fsc?.sync || fscRateSheetSyncCache.get(isoDate) || { skipped: true, reason: 'sync pending' };
        syInfo.bookingSheetSync = syBookingSheetSyncCache.get(isoDate) || { skipped: true, reason: 'sync pending' };
        syInfo.salesDetailsSheetSync = salesDetailsSheetSyncCache.get(isoDate) || { skipped: true, reason: 'sync pending' };
        if (!applyCachedPreflightStep(syInfo, isoDate, 'gdCheck')) {
          const gdStep = syInfo.crewApis?.steps?.find((step) => step.key === 'gdCheck');
          if (gdStep) {
            gdStep.searched = false;
            gdStep.tooltip = 'GD CHECK will update in the background.';
          }
        }
        if (!applyCachedPreflightStep(syInfo, isoDate, 'nextDayInfo')) {
          const nextDayStep = syInfo.crewApis?.steps?.find((step) => step.key === 'nextDayInfo');
          if (nextDayStep) {
            nextDayStep.searched = false;
            nextDayStep.tooltip = 'NEXTDAY INFO will update in the background.';
          }
        }
        const spml = eterm ? eterm.spml : parseSpmlLog(log, { flightNo:syInfo.flightNo, flightDate:syInfo.flightDate });
        if (eterm) mailChecks.apply(syInfo, eterm.crew, spml);
        if(req.query.core==='1'){
          const authContext=await resolveAuthContextFromRequest(req);
          const syPayload={...syInfo,spml,boardingNbrdVersion,permissions:authContext.permissions};dashboardSySnapshot.put(syPayload);
          return res.json({sy:flightAnswer(req,syPayload),core:true});
        }
        const bagInfoPromise = isoDate ? getSyBagInfoByDate(isoDate, syInfo.flightDate, syInfo.flightNo) : Promise.resolve(null);
        const outboundRushPromise = isoDate && syInfo.flightNo === 'MU586' && syInfo.flightDate === operationalDate()
          ? hasOutboundRushBaggage('MU586', isoDate).catch(error => {
            console.warn('Outbound rush check failed:', error?.message || error);
            return false;
          })
          : Promise.resolve(false);
        const mealEmailPromise = Promise.resolve(eterm ? null : {found:false,source:'local-client',reason:'Check Meal Order in local logs.'});
        const authContextPromise = resolveAuthContextFromRequest(req);

        if (isoDate && isoDate !== todayIsoUtc()) {
          await refreshDeferredSyData(syInfo, log, isoDate);
          rememberCompletedPreflightSteps(syInfo, isoDate);
          applyCachedCompletedPreflightSteps(syInfo, isoDate);
        } else {
          await refreshLocalPreflightChecks(syInfo, isoDate);
          rememberCompletedPreflightSteps(syInfo, isoDate);
          applyCachedCompletedPreflightSteps(syInfo, isoDate);
          if (eterm) {
            mailChecks.apply(syInfo, eterm.crew, spml);
            rememberCompletedPreflightSteps(syInfo, isoDate);
          }
          // Report rows still come from the published SY/BND sections, as before.
          const reportSy = eterm ? findSYInfo(log, syDate, { preparationLog, preferredFlightNo: requestedFlightNo, strictPreferredFlight: true }) : syInfo;
          if (reportSy) setImmediate(() => {
            refreshDeferredSyData(reportSy, log, isoDate).catch((err) => {
              console.warn('Deferred SY refresh skipped:', err?.message || err);
            });
          });
        }
        const [syBagInfo, mealEmail, authContext, hasOutboundRush] = await Promise.all([
          bagInfoPromise,
          mealEmailPromise,
          authContextPromise,
          outboundRushPromise
        ]);
        try {
          syInfo.bagRoomUnloadAlert = await notifyBagRoomUnloadAfterCc(syInfo, isoDate);
        } catch (err) {
          syInfo.bagRoomUnloadAlert = { sent:false, error:err?.message || 'Bag Room Unload alert failed.' };
          console.error('Bag Room Unload CC email error:', err);
        }
        if (mealEmail) spml.email = mealEmail;
        syInfo.spml = spml;
        setImmediate(() => syncSalesDetailsFromTodaySy(isoDate)
          .catch((err) => console.warn('Sales details sync skipped:', err?.message || err)));
        const syPayload = { ...syInfo, boardingNbrdVersion, bagSheet: syBagInfo, hasOutboundRush, permissions: authContext.permissions };
        dashboardSySnapshot.put(syPayload);
        // Exclude per-user permissions from the shared change signature.  The
        // event contains no flight data and merely asks clients to reconcile.
        publishSyRefresh(rawQuery, { ...syPayload, permissions: undefined });
        return res.json({ sy: flightAnswer(req, syPayload) });
      }
      if (isSYRawQuery) {
        return res.json({ error: 'SY query did not return SY payload.' });
      }



    }

    catch (err) {

      console.error(err);

      res.json({

        error:
          'Search failed'
      });
    }
  }
);





const DISCORD_BOARDING_LINE_PATTERN = /^\s*(?:[^\p{L}\p{N}]*\s*)?Boarding\s*[:：]/iu;

function removeBoardingLinesFromDiscordEmbedText(value) {
  if (typeof value !== 'string') return value;
  return value
    .split(/\r?\n/)
    .filter((line) => !DISCORD_BOARDING_LINE_PATTERN.test(line))
    .join('\n')
    .trimEnd();
}

function removeBoardingLinesFromDiscordValue(value) {
  if (typeof value === 'string') return removeBoardingLinesFromDiscordEmbedText(value);
  if (Array.isArray(value)) return value.map(removeBoardingLinesFromDiscordValue);
  if (value && typeof value === 'object') {
    return Object.fromEntries(Object.entries(value).map(([key, nestedValue]) => [key, removeBoardingLinesFromDiscordValue(nestedValue)]));
  }
  return value;
}

function removeBoardingLinesFromDiscordEmbeds(embeds) {
  if (!Array.isArray(embeds)) return embeds;
  return embeds.map(removeBoardingLinesFromDiscordValue);
}

async function sendNextDayInfoToDiscord(content) {
  const text = String(content || '').trim();
  if (!text) return { sent: false, reason: 'No NEXTDAY INFO email body to post.' };
  const channel = await client.channels.fetch(NEXTDAY_INFO_DISCORD_CHANNEL_ID);
  if (!channel) return { sent: false, reason: 'Discord channel not found.' };
  const chunks = text.match(/[\s\S]{1,1900}/g) || [text];
  for (const chunk of chunks) {
    await channel.send(chunk);
  }
  return { sent: true, channelId: NEXTDAY_INFO_DISCORD_CHANNEL_ID, chunks: chunks.length };
}

function deliveryError(result, fallback) {
  if (result.status === 'rejected') return result.reason?.message || fallback;
  if (result.value?.sent === false) return result.value.reason || fallback;
  return '';
}

function settleWithin(promise, timeoutMs, label) {
  let timer;
  return Promise.race([
    promise,
    new Promise((_, reject) => {
      timer = setTimeout(() => reject(new Error(`${label} timed out after ${Math.round(timeoutMs / 1000)} seconds.`)), timeoutMs);
    })
  ]).finally(() => clearTimeout(timer));
}

// ===============================
// NEXTDAY INFO Email API
// ===============================
app.post('/nextday-info/send', async (req, res) => {
  try {
    const flightNo = String(req.body?.flightNo || 'MU586').trim().toUpperCase() || 'MU586';
    const nextIso = addIsoDays(todayIsoUtc(), 1);
    const subjectDate = isoDateToEmailSubjectDate(nextIso);
    const subject = `${flightNo} ${subjectDate} flight information details`;
    // Re-read the operational log immediately before delivery. The page may have
    // retained an earlier SY/JCSY response while new figures were entered, and an
    // email must never be sent with those stale browser-side totals.
    const syDate = isoDateToSyDate(nextIso);
    const terminal = req.desktopUser && req.body?.terminalSy;
    const log = terminal ? '' : await getLatestFlightLog();
    const syInfo = terminal
      ? require('./terminalNextDay').validate(terminal, flightNo, syDate + nextIso.slice(2, 4))
      : log && syDate ? findSYInfo(log, syDate, {
        preferredFlightNo: flightNo,
        strictPreferredFlight: true
      }) : null;
    if (syInfo?.jcsy?.complete && !syInfo.jcsy.paginationComplete) {
      const jcsy = syInfo.jcsy;
      const progress = jcsy.bookedTotal
        ? `Read ${jcsy.parsedBookedTotal.total} of ${jcsy.bookedTotal.total} booked passengers; cabin totals must also match.`
        : 'The final ##TOTAL## page has not been read.';
      return res.status(400).json({ error: `JCSY pages are incomplete. ${progress} Run JCSY and continue PN1 through the final page, then retry.` });
    }
    const details = nextDayInfoDetailsFromSyInfo(syInfo);
    if (!details) return res.status(400).json({ error: 'Current SY or JCSY figures are incomplete. Run SY and JCSY again, then retry.' });
    const text = buildNextDayInfoEmailBody(subjectDate, details);
    const to = ['LAXHMXH@hallmark-aviation.com', 'dg-lax-lounge@qantas.com.au'];
    const cc = ['lax.mupax@hallmark-aviation.com', 'laxhmmu@gmail.com'];
    // Do not make Discord wait for Gmail. A stalled Gmail request previously left
    // the browser on SENDING forever and prevented the Discord attempt entirely.
    const [emailResult, discordResult] = await Promise.allSettled([
      settleWithin(sendNextDayInfoEmail({ to, cc, subject, text }), 35000, 'Email delivery'),
      settleWithin(sendNextDayInfoToDiscord(text), 35000, 'Discord delivery')
    ]);
    const email = emailResult.status === 'fulfilled' ? emailResult.value : null;
    const discordPost = discordResult.status === 'fulfilled' ? discordResult.value : null;
    const emailError = deliveryError(emailResult, 'NEXTDAY INFO email send failed.');
    const discordError = deliveryError(discordResult, 'Discord NEXTDAY INFO post failed.');
    if (emailError) console.error('NEXTDAY INFO email send failed:', emailResult.reason);
    if (discordError) console.error('NEXTDAY INFO Discord post failed:', discordResult.reason);
    const delivered = Boolean(email && discordPost?.sent && !emailError && !discordError);
    const sentAt = new Date().toISOString();
    const reason = [emailError && `Email: ${emailError}`, discordError && `Discord: ${discordError}`].filter(Boolean).join(' ');
    const step = {
      key: 'nextDayInfo', label: 'NEXTDAY INFO', complete: delivered, searched: true,
      time: sentAt.slice(11, 19), subject, details, detailText: buildNextDayInfoDetailLines(details), reason,
      tooltip: delivered
        ? `NEXTDAY INFO sent to ${to.join(', ')}; CC ${cc.join(', ')}: ${subject}`
        : `NEXTDAY INFO delivery failed. ${reason}`
    };
    if(delivered)flightModules.remember({flightNo,crewApis:{steps:[step]}},todayIsoUtc());
    return res.json({ ok: delivered, sentAt, subject, to, cc, messageId: email?.id || '', emailError, discordPost, discordError, details, detailText: step?.detailText || buildNextDayInfoDetailLines(details), step });
  } catch (err) {
    console.error('NEXTDAY INFO send failed:', err);
    return res.status(500).json({ error: err?.message || 'NEXTDAY INFO email send failed.' });
  }
});

// ===============================
// Send Message API
// ===============================
app.post('/send', createSendMessageHandler({
  client, etabAdvisory,
  removeBoardingLinesFromDiscordEmbedText,
  removeBoardingLinesFromDiscordEmbeds
}));
// ===============================
// Start Server
// ===============================
const PORT =
  process.env.PORT || 3000;

app.listen(

  PORT,

  () => {

    console.log(
      `Server running on ${PORT}`
    );
    syncTodayReportSheets();
    visaMonitor.start();
    briefingAutoArchive.start();
    if (process.env.CBS_AUTO_REPLY_ENABLED !== 'false') cbsAutoReply.start();
    setInterval(syncTodayReportSheets, 30 * 60 * 1000);
    runBagRoomUnloadExpiration().catch((err) => console.error('Bag Room expiration error:', err));
    setInterval(() => runBagRoomUnloadExpiration().catch((err) => console.error('Bag Room expiration error:', err)), 60 * 60 * 1000);
  }
);
