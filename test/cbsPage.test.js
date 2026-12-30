const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');

const page = fs.readFileSync(path.join(__dirname, '..', 'public', 'public', 'cbs.html'), 'utf8');
const indexPage = fs.readFileSync(path.join(__dirname, '..', 'public', 'public', 'index.html'), 'utf8');
const pirForm = fs.readFileSync(path.join(__dirname, '..', 'public', 'public', 'pir-form.html'), 'utf8');
const wrongBaggageForm = fs.readFileSync(path.join(__dirname, '..', 'public', 'public', 'wrong-baggage-form.html'), 'utf8');
const transitForm = fs.readFileSync(path.join(__dirname, '..', 'public', 'public', '240.html'), 'utf8');
const drive = fs.readFileSync(path.join(__dirname, '..', 'googleDrive.js'), 'utf8');
const server = fs.readFileSync(path.join(__dirname, '..', 'index.js'), 'utf8');

test('CBS automatically finds Drive records and saves matching PNRs without a Check Record button', () => {
  assert.doesNotMatch(page, /id="record-check-(?:tab|form|card)"/);
  assert.doesNotMatch(page, /Check Record/);
  assert.match(server, /CBS_BAG_TAG_AIRLINES[\s\S]*'006':'DL'[\s\S]*'526':'WN'[\s\S]*'781':'MU'/);
  assert.match(server, /syncMissingCbsPnrRecords[\s\S]*updateCbsUnresolvedBaggageDetails[\s\S]*key:'record-pnr'/);
  assert.match(server, /selectedRecord = bestCbsPnrRecord\(lookup\.records\)/);
  assert.match(server, /ticketContent[\s\S]*recordType:'tkt'/);
  assert.match(server, /record\.includes\('===== RECORD ====='\)/);
  assert.match(server, /replaceEventKey:'record-pnr'/);
  assert.match(server, /app\.post\('\/cbs-record-sync'/);
  assert.match(server, /app\.get\('\/cbs-unresolved-baggage'[\s\S]*res\.json\(\{ rows, bagRoomUnloadNoticeSent \}\)[\s\S]*setImmediate\(\(\) => \{ startCbsUnresolvedBackgroundMaintenance\(rows\)/);
  assert.match(server, /runCbsUnresolvedBackgroundMaintenance[\s\S]*startCbsPnrRecordSync\(cases, rows, 'System'\)/);
  assert.match(page, /cbs-unresolved-baggage\$\{window\._forceCbsRefresh[\s\S]*signal:controller\.signal/);
  assert.match(page, /async function syncCbsPnrRecords[\s\S]*\/cbs-record-sync[\s\S]*Number\(data\.updated\) > 0/);
  assert.match(page, /renderUnresolvedBaggage\(data\.rows \|\| \[\], Boolean\(data\.bagRoomUnloadNoticeSent\)\);\s*syncCbsPnrRecords\(\)/);
  assert.match(drive, /1QbP-_qSoyIfv_H6NG8fSTxpTK8vfYSvR/);
  assert.match(drive, /1cKMKdeW4BbBY47_hMAW_N_lxnCt0Pulo/);
  assert.match(drive, /findCbsPnrRecordsByBagTag[\s\S]*slice\(-6\)/);
  assert.match(drive, /findCbsRecordDateFolders[\s\S]*listDriveDescendantFiles/);
  assert.doesNotMatch(server, /cbsPnrMissCache/);
});
test('240 nationality list keeps USA and CAN first and alphabetizes all other codes', () => {
  assert.match(transitForm, /const priorityCountryCodes=\['USA','CAN'\]/);
  assert.match(transitForm, /\.split\(' '\)\.sort\(\)/);
  const remainingCodes = transitForm.match(/\.\.\.'([^']+)'\.split\(' '\)\.sort\(\)/)?.[1].split(' ') || [];
  const renderedCodes = ['USA', 'CAN', ...remainingCodes.sort()];
  assert.deepEqual(renderedCodes.slice(0, 2), ['USA', 'CAN']);
  assert.deepEqual(renderedCodes.slice(2), renderedCodes.slice(2).sort());
  assert.equal(new Set(renderedCodes).size, renderedCodes.length);
});

test('240 nationality requires an explicit selection instead of defaulting to USA', () => {
  assert.match(transitForm, /new Option\('Please select one','',true,true\)/);
  assert.match(transitForm, /nationality\.options\[0\]\.disabled=true/);
  assert.match(transitForm, /nationalityErr\.textContent=valid\?'':'Please select one\.'/);
  assert.match(transitForm, /return validateNationality\(\)&validateBirthDate\(\)&validatePassport\(\)/);
  assert.match(transitForm, /for\(const number of \[1,2,3\]\)if\(!checkPage\(number\)\)/);
});

test('public baggage forms block duplicate submissions with a wait dialog', () => {
  for (const formPage of [pirForm, wrongBaggageForm]) {
    assert.match(formPage, /Please wait\. Do not submit again\./);
    assert.match(formPage, /请稍候，请勿重复提交。/);
    assert.match(formPage, /if \(submitting\) return;/);
    assert.match(formPage, /submittingDialog\.showModal\(\)/);
    assert.match(formPage, /form\.querySelector\('button\[type="submit"\]'\)\.disabled = true|submitButton\.disabled = true/);
  }
});

test('CBS sidebar uses the MUBC brand', () => {
  assert.match(page, /<a class="brand" href="\/flights\.html">MUBC<\/a>/);
  assert.doesNotMatch(page, /<a class="brand" href="index\.html">MUFC<\/a>/);
});

test('CBS dashboards use SSE invalidations and a small revision fallback', () => {
  assert.match(server, /app\.get\('\/cbs-live-stream'/);
  assert.match(server, /const cbsStreamClients = new Set\(\)/);
  assert.match(server, /broadcastCbsRefresh\(req\.path\)/);
  assert.match(page, /new EventSource\(`\$\{apiBase\}\/cbs-live-stream`\)/);
  assert.match(page, /stream\.addEventListener\('refresh', scheduleCbsLiveRefresh\)/);
  assert.match(page, /document\.activeElement\?\.closest\('form'\)/);
  assert.doesNotMatch(page, /setInterval\(scheduleCbsLiveRefresh, 30000\)/);
  const client=fs.readFileSync(path.join(__dirname,'../public/public/cbs-data.js'),'utf8');
  assert.match(client,/setInterval\(\(\)=>void check\(\),60000\)/);
  assert.match(server,/app\.get\('\/cbs-revision'/);
  assert.match(page, /id="cbs-live-status"/);
  assert.match(page, /cbsRefreshQueued = true[\s\S]*setTimeout\(refreshCbsData, 1000\)/);
  assert.match(page, /_forceCbsRefresh[\s\S]*\?refresh=1/);
  assert.match(page, /window\._silentCbsRefresh = true/);
  assert.match(page,/cbsDataCache\?\.has\('\/cbs-cases'\+cbsListParams\(\)\)/);
  assert.match(page, /window\._silentCbsRefresh && window\._cbsRowsSignature === signature/);
  assert.match(page, /!window\._silentCbsRefresh \|\| window\._unresolvedBaggageSignature !== signature/);
  assert.match(page,/cbs-data-changed/);
  assert.match(server, /req\.path !== '\/cbs-record-sync'/);
  assert.match(server, /cbsPnrSyncRecent[\s\S]*reason:'recently synced'/);
});

test('mobile CBS navigation spans the viewport without table content widening the page', () => {
  assert.match(page, /html,body\{max-width:100%;overflow-x:hidden\}/);
  assert.match(page, /header,body\.sidebar-collapsed header\{left:0;right:0;width:auto;max-width:100%\}/);
  assert.match(page, /\.page-tabs\{left:0;right:0;width:auto;max-width:100%;overscroll-behavior-x:contain\}/);
  assert.match(page, /\.wrap,\.card,\.open-case-group,\.sheet-shell\{min-width:0;max-width:100%\}/);
  assert.match(page, /\.sheet-shell \.cbs-sheet\{display:table;min-width:980px;overflow:visible\}/);
});

test('updating one CBS case keeps the complete case list visible', () => {
  assert.match(page, /window\._selectedCbsRow = 0;\s*window\._expandedCbsCases = window\._expandedCbsCases \|\| new Set\(\);\s*window\._expandedCbsCases\.add\(`row-\$\{rowNumber\}`\);[\s\S]*await loadCases\(\)/);
  assert.doesNotMatch(page, /window\._selectedCbsRow = Number\(rowNumber\)/);
});

test('CBS storage reads and writes Google Sheets only', () => {
  assert.match(page, /const identifier = row\.rowNumber \|\| ''/);
  assert.match(drive, /async function getCbsCases\(\) \{[\s\S]*getCbsSheetRows/);
  assert.match(drive, /async function getCbsUnresolvedBaggageCases[\s\S]*spreadsheets\.values\.get/);
  assert.match(drive, /async function getCbsWorldTracerCases[\s\S]*getCbsRetainedSheetRows/);
  assert.match(drive, /async function getCbsMissingBagReports[\s\S]*getCbsMissingBagSheetRows/);
  assert.doesNotMatch(drive, /[Ff]irestore/);
});

test('Rush Bag list does not display the Created column', () => {
  const renderer = page.match(/function renderWorldTracerCases[\s\S]*?function updateRushBagAttention/)?.[0] || '';
  assert.doesNotMatch(renderer, /<th>Created<\/th>|创建时间|toLocaleString\(\)/);
  assert.match(renderer, /<td colspan="5"><form class="worldtracer-form onhand-update-form"/);
  assert.match(renderer, /data-created-at=/);
});

test('Rush Bag storage refreshes the sheet title after a tab rename', () => {
  assert.match(drive, /async function getCbsWorldTracerSheetTitle\(\)[\s\S]*cbsWorldTracerSheetTitle = await resolveSheetTitleByGid/);
  assert.match(drive, /async function getCbsWorldTracerCases\(\) \{[\s\S]*const title = await getCbsWorldTracerSheetTitle\(\)/);
  assert.match(drive, /async function appendCbsWorldTracerCase\(record = \{\}\) \{\s*const title = await getCbsWorldTracerSheetTitle\(\)/);
  assert.match(drive, /async function updateCbsWorldTracerCase\(rowNumbers = \[\], record = \{\}\) \{\s*const title = await getCbsWorldTracerSheetTitle\(\)/);
});

test('Rush Bag reads use a short cache that is invalidated after writes', () => {
  assert.match(drive, /CBS_WORLDTRACER_CACHE_TTL_MS/);
  assert.match(drive, /cbsWorldTracerCaseCache\.expiresAt > Date\.now\(\)/);
  assert.match(drive, /cbsWorldTracerCaseCache\.pending/);
  assert.equal((drive.match(/invalidateCbsWorldTracerCaseCache\(\);/g) || []).length >= 3, true);
});

test('Rush Bag navigation turns yellow when any case is missing a WorldTracer number', () => {
  const sharedWarningStyle = page.match(/\.page-tab:is\(\[data-has-open-reports="true"\],\[data-has-missing-worldtracer="true"\]\) \{([^}]*)\}/)?.[1] || '';
  for (const declaration of ['border-color:#f2c94c !important', 'background:#f7d154 !important', 'color:#3d3100 !important', 'box-shadow:inset 3px 0 0 #fff0a6,0 6px 18px rgba(242,201,76,.28) !important']) {
    assert.match(sharedWarningStyle, new RegExp(declaration.replace(/[().]/g, '\\$&')));
  }
  assert.match(page, /\.page-tab:is\(\[data-has-open-reports="true"\],\[data-has-missing-worldtracer="true"\]\) \.page-tab-icon \{ color:#3d3100 !important; \}/);
  assert.match(page, /const hasMissingWorldTracer = rows\.some\(\(row\) => !String\(row\.worldTracerFileNumber \|\| ''\)\.trim\(\)\)/);
  assert.match(page, /worldTracerTab\.dataset\.hasMissingWorldtracer = String\(hasMissingWorldTracer\)/);
  assert.match(page,/function loadActiveCbsModule/);assert.match(page,/section==='missing'&&!window\._missingSyncStarted/);
});

test('CBS sheets automatically remove data older than three years', () => {
  assert.match(drive, /async function pruneExpiredCbsRows\(\{ title, sheetId, range, dateIndexes, rowOffset = 0 \}, now = new Date\(\)\)/);
  assert.match(drive, /cutoff\.setUTCFullYear\(cutoff\.getUTCFullYear\(\) - 3\)/);
  assert.match(drive, /dateIndexes\.map\(\(dateIndex\) => row\[dateIndex\]\)/);
  assert.match(drive, /createdTime < cutoff\.getTime\(\)/);
  assert.match(drive, /sheetId, dimension:'ROWS'/);
  assert.match(drive, /expiredIndexes\.slice\(\)\.reverse\(\)\.map/);
  for (const gid of ['CBS_SHEET_GID', 'CBS_MISSING_BAG_SHEET_GID', 'CBS_UNRESOLVED_BAGGAGE_SHEET_GID', 'CBS_NOT_LOAD_BAGGAGE_SHEET_GID', 'CBS_WORLDTRACER_SHEET_GID']) {
    assert.match(drive, new RegExp(`getCbsRetainedSheetRows\\(\\{ title, sheetId:${gid},`));
  }
});

test('On-hand and Bag Room reads share a short cache and tolerate Sheets quota bursts', () => {
  assert.match(drive, /CBS_UNRESOLVED_CACHE_TTL_MS/);
  assert.match(drive, /cbsUnresolvedBaggageCache\.expiresAt > Date\.now\(\)/);
  assert.match(drive, /cbsUnresolvedBaggageCache\.pending/);
  assert.match(drive, /\/quota\|rate limit\|429\/i[\s\S]*return cbsUnresolvedBaggageCache\.rows/);
  const reader = drive.match(/async function getCbsUnresolvedBaggageCases[\s\S]*?\n}/)?.[0] || '';
  assert.match(reader, /CBS_UNRESOLVED_BAGGAGE_SHEET_GID/);
  assert.doesNotMatch(reader, /CBS_NOT_LOAD_BAGGAGE_SHEET_GID/);
  assert.equal((drive.match(/invalidateCbsUnresolvedBaggageCache\(\);/g) || []).length >= 9, true);
});

test('Passenger Filed reads share cached Sheets results and fall back during quota bursts', () => {
  assert.match(drive, /if \(cbsSheetCache\.pending\) return cbsSheetCache\.pending/);
  assert.match(drive, /cbsSheetCache\.hasLoaded && \/quota\|rate limit\|429\/i/);
  const casesReader = drive.match(/async function getCbsCases\(\)[\s\S]*?\n}/)?.[0] || '';
  assert.match(casesReader, /getCbsSheetRows\(\)/);
  assert.doesNotMatch(casesReader, /getCbsSheetRows\(\{ forceRefresh:true \}\);\s*await ensureCbsSheetHeaders[\s\S]*getCbsSheetRows\(\{ forceRefresh:true \}\)/);
  assert.match(drive, /if \(wrongBaggageCache\.pending\) return wrongBaggageCache\.pending/);
  assert.match(drive, /wrongBaggageCache\.hasLoaded && \/quota\|rate limit\|429\/i/);
});
test('public CBS forms do not CC the operations Gmail account', () => {
  const caseEmail = drive.match(/async function sendCbsCaseEmail[\s\S]*?\n}/)?.[0] || '';
  const wrongBaggageEmail = drive.match(/async function sendWrongBaggageCaseEmail[\s\S]*?\n}/)?.[0] || '';
  assert.match(caseEmail, /const cc = \[\];/);
  assert.match(wrongBaggageEmail, /const cc = \[\];/);
  assert.doesNotMatch(caseEmail, /laxhmmu@gmail\.com/);
  assert.doesNotMatch(wrongBaggageEmail, /laxhmmu@gmail\.com/);
  assert.match(caseEmail, /CBS_EMAIL_TIMEOUT_MS/);
  assert.match(caseEmail, /gmail\.users\.messages\.send\([\s\S]*\{ timeout \}\)/);
});

test('misconnection contact form acknowledgement does not CC the operations Gmail account', () => {
  const email = drive.match(/async function sendMisconnectionAssistanceEmail[\s\S]*?\n}/)?.[0] || '';
  assert.match(email, /const cc = \[\];/);
  assert.doesNotMatch(email, /laxhmmu@gmail\.com/);
});

test('CBS email updates explain an interrupted server connection instead of showing Failed to fetch', () => {
  assert.match(page, /The server connection was interrupted while sending the email/);
  assert.match(page, /check the case history before trying again/);
});

test('CBS Gmail sends are not aborted by a short client timeout', () => {
  const caseEmail = drive.match(/async function sendCbsCaseEmail[\s\S]*?\n}/)?.[0] || '';
  assert.doesNotMatch(caseEmail, /CBS_EMAIL_TIMEOUT_MS/);
  assert.doesNotMatch(caseEmail, /gmail\.users\.messages\.send\([\s\S]*\{ timeout \}\)/);
});

test('CBS email updates explain an interrupted server connection instead of showing Failed to fetch', () => {
  assert.match(page, /The server connection was interrupted while sending the email/);
  assert.match(page, /check the case history before trying again/);
});

test('CBS Gmail sends are not aborted by a short client timeout', () => {
  const caseEmail = drive.match(/async function sendCbsCaseEmail[\s\S]*?\n}/)?.[0] || '';
  assert.doesNotMatch(caseEmail, /CBS_EMAIL_TIMEOUT_MS/);
  assert.doesNotMatch(caseEmail, /gmail\.users\.messages\.send\([\s\S]*\{ timeout \}\)/);
});

test('CBS email updates explain an interrupted server connection instead of showing Failed to fetch', () => {
  assert.match(page, /The server connection was interrupted while sending the email/);
  assert.match(page, /check the case history before trying again/);
});

test('CBS Gmail sends are not aborted by a short client timeout', () => {
  const caseEmail = drive.match(/async function sendCbsCaseEmail[\s\S]*?\n}/)?.[0] || '';
  assert.doesNotMatch(caseEmail, /CBS_EMAIL_TIMEOUT_MS/);
  assert.doesNotMatch(caseEmail, /gmail\.users\.messages\.send\([\s\S]*\{ timeout \}\)/);
});

test('CBS email updates explain an interrupted server connection instead of showing Failed to fetch', () => {
  assert.match(page, /The server connection was interrupted while sending the email/);
  assert.match(page, /check the case history before trying again/);
});

test('CBS Gmail sends are not aborted by a short client timeout', () => {
  const caseEmail = drive.match(/async function sendCbsCaseEmail[\s\S]*?\n}/)?.[0] || '';
  assert.doesNotMatch(caseEmail, /CBS_EMAIL_TIMEOUT_MS/);
  assert.doesNotMatch(caseEmail, /gmail\.users\.messages\.send\([\s\S]*\{ timeout \}\)/);
});

test('CBS email updates explain an interrupted server connection instead of showing Failed to fetch', () => {
  assert.match(page, /The server connection was interrupted while sending the email/);
  assert.match(page, /check the case history before trying again/);
});

test('CBS Gmail sends are not aborted by a short client timeout', () => {
  const caseEmail = drive.match(/async function sendCbsCaseEmail[\s\S]*?\n}/)?.[0] || '';
  assert.doesNotMatch(caseEmail, /CBS_EMAIL_TIMEOUT_MS/);
  assert.doesNotMatch(caseEmail, /gmail\.users\.messages\.send\([\s\S]*\{ timeout \}\)/);
});

test('CBS email updates explain an interrupted server connection instead of showing Failed to fetch', () => {
  assert.match(page, /The server connection was interrupted while sending the email/);
  assert.match(page, /check the case history before trying again/);
});

test('CBS Gmail sends are not aborted by a short client timeout', () => {
  const caseEmail = drive.match(/async function sendCbsCaseEmail[\s\S]*?\n}/)?.[0] || '';
  assert.doesNotMatch(caseEmail, /CBS_EMAIL_TIMEOUT_MS/);
  assert.doesNotMatch(caseEmail, /gmail\.users\.messages\.send\([\s\S]*\{ timeout \}\)/);
});

test('CBS email updates explain an interrupted server connection instead of showing Failed to fetch', () => {
  assert.match(page, /The server connection was interrupted while sending the email/);
  assert.match(page, /check the case history before trying again/);
});

test('CBS Gmail sends are not aborted by a short client timeout', () => {
  const caseEmail = drive.match(/async function sendCbsCaseEmail[\s\S]*?\n}/)?.[0] || '';
  assert.doesNotMatch(caseEmail, /CBS_EMAIL_TIMEOUT_MS/);
  assert.doesNotMatch(caseEmail, /gmail\.users\.messages\.send\([\s\S]*\{ timeout \}\)/);
});

test('CBS email updates explain an interrupted server connection instead of showing Failed to fetch', () => {
  assert.match(page, /The server connection was interrupted while sending the email/);
  assert.match(page, /check the case history before trying again/);
});

test('CBS Gmail sends are not aborted by a short client timeout', () => {
  const caseEmail = drive.match(/async function sendCbsCaseEmail[\s\S]*?\n}/)?.[0] || '';
  assert.doesNotMatch(caseEmail, /CBS_EMAIL_TIMEOUT_MS/);
  assert.doesNotMatch(caseEmail, /gmail\.users\.messages\.send\([\s\S]*\{ timeout \}\)/);
});

test('CBS email updates explain an interrupted server connection instead of showing Failed to fetch', () => {
  assert.match(page, /The server connection was interrupted while sending the email/);
  assert.match(page, /check the case history before trying again/);
});

test('CBS Gmail sends are not aborted by a short client timeout', () => {
  const caseEmail = drive.match(/async function sendCbsCaseEmail[\s\S]*?\n}/)?.[0] || '';
  assert.doesNotMatch(caseEmail, /CBS_EMAIL_TIMEOUT_MS/);
  assert.doesNotMatch(caseEmail, /gmail\.users\.messages\.send\([\s\S]*\{ timeout \}\)/);
});

test('CBS email updates explain an interrupted server connection instead of showing Failed to fetch', () => {
  assert.match(page, /The server connection was interrupted while sending the email/);
  assert.match(page, /check the case history before trying again/);
});

test('CBS Gmail sends are not aborted by a short client timeout', () => {
  const caseEmail = drive.match(/async function sendCbsCaseEmail[\s\S]*?\n}/)?.[0] || '';
  assert.doesNotMatch(caseEmail, /CBS_EMAIL_TIMEOUT_MS/);
  assert.doesNotMatch(caseEmail, /gmail\.users\.messages\.send\([\s\S]*\{ timeout \}\)/);
});

test('CBS email updates explain an interrupted server connection instead of showing Failed to fetch', () => {
  assert.match(page, /The server connection was interrupted while sending the email/);
  assert.match(page, /check the case history before trying again/);
});

test('CBS Gmail sends are not aborted by a short client timeout', () => {
  const caseEmail = drive.match(/async function sendCbsCaseEmail[\s\S]*?\n}/)?.[0] || '';
  assert.doesNotMatch(caseEmail, /CBS_EMAIL_TIMEOUT_MS/);
  assert.doesNotMatch(caseEmail, /gmail\.users\.messages\.send\([\s\S]*\{ timeout \}\)/);
});

test('CBS email updates explain an interrupted server connection instead of showing Failed to fetch', () => {
  assert.match(page, /The server connection was interrupted while sending the email/);
  assert.match(page, /check the case history before trying again/);
});

test('CBS page uses the Lake Baggage System browser title', () => {
  assert.match(page, /<title>Lake Baggage System<\/title>/);
  assert.doesNotMatch(page, /<title>CBS Cases<\/title>/);
});

test('Shipment sits above Closed Case and groups shipped cases by courier and month', () => {
  assert.match(page, /id="shipment-tab"[\s\S]*>Shipment<\/span><\/button>\s*<button[^>]*id="closed-cases-tab"/);
  for (const method of ['adc', 'mbi', 'fedex']) {
    assert.match(page, new RegExp(`data-shipment-method="${method}"`));
    assert.match(page, new RegExp(`data-shipment-count="${method}"`));
  }
  assert.match(page, /data-shipment-method="adc"[^>]*>[\s\S]*?ADC - All Day Courier/);
  assert.match(page, /data-shipment-method="mbi"[^>]*>[\s\S]*?MBI DELIVERY/);
  assert.match(page, /function normalizeShippingMethodLabel\(value\)/);
  assert.match(page, /return \/\^MBI\\b\/i\.test\(text\) \? 'MBI DELIVERY' : value/);
  assert.match(page, /data-shipment-method="fedex"[^>]*>[\s\S]*?FedEx Delivery/);
  assert.doesNotMatch(page, /class="case-stat-icon">(?:ADC|MBI|FX)<\/span>/);
  assert.match(page, /function shipmentDetails\(row\)/);
  assert.match(page, /filter\(\(item\) => item\.key === 'shipping'\)/);
  assert.match(page, /sort\(\(a, b\) => \(Date\.parse\(b\.shipment\.date\) \|\| 0\) - \(Date\.parse\(a\.shipment\.date\) \|\| 0\)\)/);
  assert.match(page, /function paginateShipmentsByMonth\(shipments\)/);
  assert.match(page, /id="shipment-month" type="month" aria-label="Shipment month"/);
  assert.match(page, /\.month-filter \{[^}]*flex:0 0 220px;[^}]*width:220px;[^}]*min-width:220px;/);
  assert.match(page, /shipmentMonth\?\.addEventListener\('change'/);
  assert.match(page, /const pagination = paginateShipmentsByMonth\(searchedShipments\)/);
  assert.match(page, /pagination\.rows\.forEach\(\(\{ shipment \}\) => \{ counts\[shipment\.category\] \+= 1; \}\)/);
  assert.match(page, /\.case-stat-count \{[^}]*justify-self:end;[^}]*text-align:right;/);
  assert.match(page, /\.\.\.\(window\._unresolvedBaggageSourceRows \|\| \[\]\)/);
  assert.match(page, /find\(\(\[key\]\) => \/\^BDO\$\/i\.test\(String\(key\)\)\)/);
  assert.doesNotMatch(page, /const fields = \(shipment\.event\.fields \|\| \[\]\).*shipping method/);
  assert.match(page, /data-toggle-shipment="\$\{escapeHtml\(detailKey\)\}" role="button" tabindex="0" aria-expanded="\$\{expanded\}"/);
  assert.match(page, /data-shipment-detail="\$\{escapeHtml\(detailKey\)\}"/);
  assert.match(page, /function toggleShipmentDetails\(summary\)/);
  assert.match(page, /shipmentOutput\?\.addEventListener\('click'/);
  assert.match(page, /shipmentOutput\?\.addEventListener\('keydown'/);
  assert.match(page, /trackingControlHtml\(row, 'progress'\)/);
  assert.match(page, /fullPassengerFileHtml\(row\)/);
  assert.match(page, /id="closed-month" type="month" aria-label="Closed case month" hidden/);
  assert.match(page, /function ensureClosedMonth\(\)/);
  assert.match(page, /monthKeyForDate\(closedCaseDate\(row\)\) === selectedClosedMonth/);
  assert.match(page, /archived && monthKeyForDate\(row\.resolvedAt\) === selectedClosedMonth/);
  assert.match(page, /closedMonth\?\.addEventListener\('change'/);
});

test('CBS refresh reloads only the active module without restarting the page', () => {
  assert.match(drive, /async function getCbsCases\(\) \{[\s\S]*getCbsSheetRows/);
  assert.match(page, /await loadActiveCbsModule\(\)/);
  assert.doesNotMatch(page, /sidebarRefresh\.addEventListener\('click', \(\) => window\.location\.reload\(\)\)/);
});
test('CBS cached lists are revision-validated rather than trusted indefinitely',()=>{
 const client=fs.readFileSync(path.join(__dirname,'../public/public/cbs-data.js'),'utf8');assert.match(client,/cbs-revision/);assert.match(client,/data.modules\[name\]!==saved.modules\[name\]/);assert.match(client,/cbs-data-offline/);
});

test('Add Baggage records are added to and displayed in Open Case', () => {
  assert.match(drive, /CBS_UNRESOLVED_BAGGAGE_SHEET_GID = Number\(process\.env\.CBS_UNRESOLVED_BAGGAGE_SHEET_GID \|\| 523026916\)/);
  assert.match(page, /title="Add Baggage"/);
  assert.match(page, /id="open-cases-tab"[\s\S]*id="worldtracer-tab"[\s\S]*id="add-baggage-tab"[\s\S]*id="missing-report-alert"[\s\S]*id="email-tab"[\s\S]*id="baggage-chart-tab"[\s\S]*id="closed-cases-tab"/);
  assert.match(page, /<h1>Add Baggage<\/h1>/);
  assert.doesNotMatch(page, />Add On-hand</);
  assert.match(drive, /await appendCbsUnresolvedBaggageCase\(cleanRecord\);/);
  assert.match(page, /await loadUnresolvedBaggage\(\);\s*showSection\('open'\);/);
});

test('CBS sections omit auxiliary descriptions and Add Baggage starts blank', () => {
  for (const description of [
    'Passenger Filed and On-hand files are shown together on this page.',
    'Closed Passenger Filed and completed On-hand cases are shown here.',
    'Passenger bags entered as inbound remain here until resolved.',
    'Create a Rush Bag case and save it to the operations sheet.',
    'MU rows imported from Early Bag Storage missed bag email.',
    'Select a subject and complete the required email details.',
    'Search a bag tag, then add the inbound or outbound On-hand record here.',
    'Select either chart to open the original high-resolution image.',
    'Enter a bag tag number to search.'
  ]) assert.doesNotMatch(page, new RegExp(description.replace(/[.*+?^${}()|[\]\\]/g, '\\$&')));
  assert.match(page, /<div id="add-baggage-output"><\/div>/);
  assert.match(page, /addBaggageOutput\.replaceChildren\(\)/);
});

test('On-hand only includes Office bags and excludes gate bags and Co-mail', () => {
  assert.match(page, /<option>Gate bag<\/option>/);
  assert.match(page, /<option>Co-mail<\/option>/);
  assert.match(page, /<select name="location" required><option>Office<\/option><option>Transfer<\/option><\/select>/);
  assert.match(indexPage, /<option value="Office"><\/option><option value="Transfer"><\/option><option value="CBS"><\/option>/);
  assert.match(drive, /\.filter\(\(row\) => !isCbsOnHandExcludedBag\(row\)\)/);
  assert.match(drive, /if \(isCbsOnHandExcludedBag\(record\)\) return \{ created: false, excluded: true \};/);
  assert.match(drive, /new Set\(\['gate bag', 'co-mail'\]\)/);
  assert.match(drive, /location !== 'office'/);
  assert.match(drive, /\[record\.status, record\.bagType\][\s\S]*excludedTypes\.has/);
});

test('Not Load Bags have a separate Bag Room Unload Bag category with On-hand resolutions', () => {
  assert.match(page, /<h2 id="bag-room-unload-title">Bag Room Unload Bag<\/h2>/);
  assert.match(page, /function isNotLoadBag\(row = \{\}\)/);
  assert.match(page, /renderUnresolvedBaggageGroup\(regularRows, unresolvedBaggageOutput, 'On-hand'\)/);
  assert.match(page, /renderUnresolvedBaggageGroup\(notLoadRows, bagRoomUnloadOutput, 'Bag Room Unload Bag'\)/);
  assert.match(page, /function resolutionOptionsHtml\(isBagRoom\)/);
  assert.match(page, /isBagRoom \? '<option value="change-type">Change Type<\/option>'/);
  assert.match(page, /resolutionOptionsHtml\(isNotLoadBag\(active\)\)/);
});

test('Open Case uses selectable summary cards with live category counts', () => {
  assert.match(page, /class="case-summary-cards"/);
  assert.match(page, /data-case-group="passenger"/);
  assert.match(page, /data-case-group="on-hand"/);
  assert.match(page, /data-case-group="bag-room"/);
  assert.match(page, /data-case-group="passenger"[^>]*>[\s\S]*?<span class="case-stat-subtitle">AHL \/ DPR<\/span>/);
  assert.match(page, /data-case-group="on-hand"[^>]*>[\s\S]*?<span class="case-stat-subtitle">OHL<\/span>/);
  assert.match(page, /\.case-stat-label,\.case-stat-subtitle \{ color:inherit;/);
  assert.match(page, /function selectCaseGroup\(group\)/);
  assert.match(page, /function setCaseCount\(group, count\)/);
  assert.match(page, /Search case \/ bag tag\.\.\./);
  assert.match(page, /grid-template-columns:repeat\(3,minmax\(220px,280px\)\)/);
  assert.match(page, /case-summary-cards\{grid-template-columns:repeat\(3,minmax\(0,1fr\)\);width:100%;overflow:visible\}/);
  assert.match(page, /grid-template-rows:38px 48px auto/);
  assert.match(page, /data-case-group="bag-room"[^>]*>[\s\S]*?<span class="case-stat-label">Bag Room Unload Bag<\/span>/);
  assert.match(page, /case-stat-card\[data-case-group="bag-room"\] \{ border-color:#ead88a; background:linear-gradient\(135deg,#fffdf2,#fff5c7\); color:#8a6500; \}/);
  assert.match(page, /case-stat-card\[data-case-group="bag-room"\] \.case-stat-label \{ white-space:nowrap/);
  assert.doesNotMatch(page, /case-stat-chevron/);
});

test('On-hand and Bag Room rows only show Rush Tag when at least one row has one', () => {
  assert.match(page, /const showRushTag = rows\.some\(\(row\) => String\(row\.rushTagNumber \|\| ''\)\.trim\(\)\)/);
  assert.match(page, /const rushTagHeading = showRushTag \? '<th>Rush Tag<\/th>' : ''/);
  assert.match(page, /const rushTagCell = showRushTag \?/);
  assert.match(page, /const columnCount = \(showRushTag \? 6 : 5\) \+ \(isBagRoomGroup \? 2 : 0\)/);
  assert.doesNotMatch(page, /<th>Type \/ Status<\/th><th>Location<\/th>/);
  assert.match(page, /editableBagTagHtml\(row\.rushTagNumber/);
  assert.match(server, /async function matchBagRoomUnloadCasesForRush/);
  assert.match(server, /normalizedCbsLinkTag\(row\.bagTag\) === originalTag/);
  assert.match(server, /updateCbsUnresolvedBaggageRush\(row\.rowNumber, \{/);
  assert.match(server, /'Rush Bag automation'/);
  assert.match(drive, /rushTagNumber:cbsUnresolvedRushTag\(updateEvents\)/);
  assert.match(drive, /filter\(\(item\) => item\?\.key !== 'on-hand-rush'\)/);
  // Regular On-hand cases keep their Rush link open; only Bag Room Unload bags close.
  assert.match(server, /if \(!row \|\| row\.resolvedAt \|\| !isBagRoomUnloadRow\(row\)\) return null;/);
  assert.match(server, /result\.matchedBagRoomUnloadCases = await matchBagRoomUnloadCasesForRush\(result\.record\)/);
});

test('Bag Room Unload bags close automatically when their status becomes Rush', () => {
  assert.match(server, /resolveCbsUnresolvedBaggageCase\(row\.rowNumber, 'on-hand-rush', `AUTO CLOSE \| Status changed to Rush/);
  assert.match(server, /const closed = await closeBagRoomUnloadRushCase\(result\.record, rushTagNumber, updatedBy\)/);
  assert.match(server, /const closed = await closeBagRoomUnloadRushCase\(linked\.record \|\| row, rushBag\.rushTagNumber, 'Rush Bag automation'\)/);
  assert.match(server, /const rushedCount = await closeRushedBagRoomUnloadCases\(rows\)/);
  assert.match(server, /await closeBagRoomUnloadRushCase\(row, rushBag\.rushTagNumber, 'Rush Bag reconciliation'\)/);
});

test('On-hand Close for Shipping moves the bag to a new AHL case without the old WorldTracer number', () => {
  assert.match(server, /if \(action === 'close-for-shipping'\) \{/);
  assert.match(server, /ahlBagDescription:'Created from On-hand Close for Shipping'/);
  assert.match(server, /worldTracerFileNumber:'', submittedAt:now/);
  assert.match(server, /await appendCbsCase\(ahl\);\s+const result = await resolveCbsUnresolvedBaggageCase\(req\.params\.rowNumber, 'close-for-shipping'/);
  assert.match(server, /return res\.json\(\{ \.\.\.result, linkedAhl:true, ahl \}\)/);
  assert.match(require('node:fs').readFileSync(require('node:path').join(__dirname, '..', 'cbsModules.js'), 'utf8'), /'close-for-shipping'/);
});

test('Bag Room cases show a four-day status timer and automatically close when expired', () => {
  assert.match(page, /function bagRoomTimerHtml\(row\)/);
  assert.match(page, /Closing soon/);
  assert.match(page, /timer-one/);
  assert.match(page, /timer-two/);
  assert.match(page, /isBagRoomGroup \? '<th>Status<\/th><th>Timer<\/th>'/);
  assert.doesNotMatch(page, /isBagRoomGroup \? '<th>Type<\/th>/);
  assert.match(server, /async function closeExpiredBagRoomUnloadCases\(rows = \[\], today = todayIsoUtc\(\)\)/);
  assert.match(page, /const daysLeft = Math\.max\(0, 3 - ageDays\)/);
  assert.match(server, /return bagRoom && !timeLimitReleased && ageDays >= 4/);
  assert.match(server, /\['worldtracer', 'pvg', 'on-hand-rush'\]\.includes/);
  assert.match(page, /\['worldtracer', 'pvg', 'on-hand-rush'\]\.includes/);
  assert.match(page, /if \(timeLimitReleased\) return '-'/);
  assert.doesNotMatch(page, /No time limit/);
  assert.match(server, /resolveCbsUnresolvedBaggageCase\(row\.rowNumber, 'expired', 'AUTO CLOSE \| 4-day Bag Room limit reached', 'System'\)/);
  assert.match(server, /const expiredCount = await closeExpiredBagRoomUnloadCases\(rows\)/);
  assert.match(server, /setInterval\(\(\) => runBagRoomUnloadExpiration\(\)[^\n]+60 \* 60 \* 1000\)/);
});

test('Bag Room status changes from Open to Rush after a Rush bag is linked', () => {
  assert.match(page, /const bagRoomStatus = row\.resolvedAt \? 'Closed' : \(String\(row\.rushTagNumber \|\| ''\)\.trim\(\) \? 'Rush' : 'Open'\)/);
  assert.match(page, /bagRoomStatus === 'Rush' \? ' rush-status' : ''/);
  assert.match(page, /\.cbs-sheet \.rush-status \{ color:#16803c; \}/);
});

test('On-hand and Bag Room cases can save and display PVG Filed information', () => {
  assert.match(page, /<option value="pvg">PVG Filed<\/option>/);
  assert.match(page, /if \(action === 'pvg'\)[^\n]+<input name="pvg"/);
  assert.match(page, /<th>WorldTracer #<\/th><th>PVG Filed<\/th><th>Bag Tag<\/th>/);
  assert.match(page, /const pvgFields = new Map\(allUpdateEvents\.filter\(\(event\) => event\.key === 'pvg'\)/);
  assert.match(server, /action === 'pvg' && !pvg/);
  assert.match(drive, /key: passengerName \? 'passenger-name' : \(pvg \? 'pvg'/);
});

test('growing Rush and case lists paginate by record count while Missing Reports paginate by month', () => {
  assert.match(page, /const LIST_PAGE_SIZE = 20/);
  assert.match(page, /function paginateRows\(rows, key\)/);
  assert.match(page, /data-list-page=/);
  assert.match(page, /paginateRows\(rows, 'rush-bags'\)/);
  assert.match(page, /function paginateRowsByMonth\(rows, key\)/);
  assert.match(page, /paginateRowsByMonth\(rows, 'missing-reports'\)/);
  assert.match(page, /year:'numeric', month:'long'/);
  assert.match(page, /paginateRows\(rows, `\$\{showClosed \? 'closed' : 'open'\}-passenger`\)/);
  assert.match(page, /const listKey = `\$\{showClosed \? 'closed' : 'open'\}-\$\{isNotLoadBag\(rows\[0\]\) \? 'bag-room' : 'on-hand'\}`/);
});

test('Not Load Bags are automatically copied to the Bag Room Unload Google Sheet', () => {
  assert.match(drive, /CBS_NOT_LOAD_BAGGAGE_SHEET_GID = Number\(process\.env\.CBS_NOT_LOAD_BAGGAGE_SHEET_GID \|\| 1393047851\)/);
  assert.match(drive, /function isNotLoadBaggageRecord[\s\S]*not\\s\+load/);
  assert.match(drive, /async function appendCbsNotLoadBaggageCase[\s\S]*getCbsNotLoadBaggageSheetTitle/);
  assert.match(drive, /await appendCbsNotLoadBaggageCase\(\{ \.\.\.record, \.\.\.saved \}\);/);
});

test('MU586 Bag Room CC alerts stay disabled until explicitly enabled', () => {
  assert.match(server, /const BAG_ROOM_UNLOAD_ALERT_ENABLED = String\(process\.env\.BAG_ROOM_UNLOAD_ALERT_ENABLED \|\| ''\)\.toLowerCase\(\) === 'true'/);
  assert.match(server, /async function notifyBagRoomUnloadAfterCc\(syInfo, isoDate\)/);
  assert.match(server, /if \(!BAG_ROOM_UNLOAD_ALERT_ENABLED\) return \{ sent:false, disabled:true/);
  assert.match(server, /step\.key === 'cc' && step\.complete/);
  assert.match(server, /row\.flightDate === isoDate/);
  assert.match(server, /if \(tags\.length < 5\) return \{ sent:false/);
  assert.match(server, /bagRoomUnloadAlertCompleted\.add\(isoDate\)/);
  assert.match(server, /async function loadBagRoomUnloadAlertStateOnce\(\)/);
  assert.match(server, /await writeBagRoomUnloadAlertState\(\{ sentDates:\[\.\.\.bagRoomUnloadAlertCompleted\] \}\)/);
  assert.match(server, /东航洛杉矶MU586\/\$\{flightDate\}不正常行李运输信息/);
  assert.match(drive, /to = '7X24bag@ceair\.com'/);
  assert.match(server, /syInfo\.bagRoomUnloadAlert = await notifyBagRoomUnloadAfterCc\(syInfo, isoDate\)/);
  assert.match(drive, /async function sendBagRoomUnloadAlertEmail/);
  assert.match(drive, /cbs-bag-room-alert-state\.json/);
  assert.match(drive, /async function readBagRoomUnloadAlertState\(\)/);
  assert.match(drive, /async function writeBagRoomUnloadAlertState\(state = \{\}\)/);
  assert.doesNotMatch(drive, /in:sent to:\$\{to\} subject:/);
});

test('On-hand cases match the passenger case layout and support WorldTracer progress', () => {
  assert.match(page, /<th>WorldTracer #<\/th><th>PVG Filed<\/th><th>Bag Tag<\/th>\$\{rushTagHeading\}\$\{isBagRoomGroup \? \'<th>Flight<\/th>\' : \'\'\}<th>Date<\/th>/);
  assert.doesNotMatch(page, /\$\{rushTagHeading\}<th>Direction<\/th>/);
  assert.match(page, /const dateBands = new Map\(\)/);
  assert.match(page, /case-summary-row \$\{dateBand\}/);
  assert.match(page, /\.case-summary-row\.date-band-a td \{ background:#f8fbff; \}/);
  assert.match(page, /\.case-summary-row\.date-band-b td \{ background:#f7fbf8; \}/);
  assert.match(page, /class="case-detail-layout"><div class="case-progress-column">\$\{unresolvedProgressHtml\(progressRow\)\}/);
  assert.match(page, /<option value="worldtracer">WorldTracer<\/option>/);
  assert.match(drive, /getCbsUnresolvedBaggageSheetTitle/);
  assert.match(page, /active\.rowNumber/);
  assert.match(drive, /rows\.find\(\(row\) => cbsRecordMatchesId\(row, rowNumber\)\)/);
  assert.match(drive, /'WorldTracer File Number'/);
  assert.match(drive, /!L\$\{target\.rowNumber\}/);
  assert.match(drive, /!L1:M1`[\s\S]*CBS_UNRESOLVED_BAGGAGE_HEADERS\[12\]/);
  assert.match(server, /action === 'worldtracer'/);
});

test('case list first columns use the abbreviated WorldTracer heading', () => {
  assert.equal((page.match(/<th>WorldTracer #<\/th>/g) || []).length, 3);
  assert.doesNotMatch(page, /<th>WorldTracer (?:File Number|File)<\/th>/);
});

test('Passenger, On-hand, and Bag Room cases support replaceable PNR and TKT Record tabs', () => {
  assert.doesNotMatch(page, /<option value="passenger-name">Passenger Name<\/option>/);
  assert.match(page, /<option value="record-pnr">Record - PNR<\/option><option value="record-tkt">Record - TKT<\/option>/);
  assert.match(page, /<option value="record-tkt">Record - TKT<\/option><option value="comment">Comment<\/option>/);
  assert.match(page, /action === 'record-pnr' \|\| action === 'record-tkt'/);
  assert.match(page, /function recordTextareaHtml\(type, savedRecord = ''\)/);
  assert.match(page, /if \(key === 'record-pnr' \|\| key === 'record-tkt'\) return recordTextareaHtml\(key, values\.savedRecord \|\| ''\)/);
  assert.match(page, /class="record-tab-panel unresolved-record"/);
  assert.match(page, /\.unresolved-record pre \{[^}]*overflow:auto[^}]*font:12px[^}]*"Courier New"[^}]*white-space:pre/);
  assert.match(page, /name="record" maxlength="5000" rows="8" wrap="off" spellcheck="false"/);
  assert.match(page, /textarea\.record-textarea \{[^}]*overflow:auto[^}]*font:700 14px[^}]*"Courier New"[^}]*white-space:pre/);
  assert.match(page, /<textarea class="record-textarea" name="record"/);
  assert.match(page, /Record saved — view the original layout in History/);
  assert.match(page, /function savedOnHandRecord\(rowNumber, type\)/);
  assert.match(page, /function recordTabsHtml\(events = \[\], key = ''\)/);
  assert.match(page, /data-record-tab=/);
  assert.match(page, /role="tablist" aria-label="Saved records"/);
  assert.match(page, /role="tabpanel" data-record-panel=/);
  assert.match(page, /button\.setAttribute\('aria-selected', String\(selected\)\)/);
  assert.match(page, /Updating will replace this existing Record/);
  assert.match(page, /action === 'comment'[^\n]+name="commentPreset" data-comment-preset/);
  assert.match(page, /Passenger request Pick up at LAX/);
  assert.match(page, /row\.updateEvents \|\| \[\]/);
  assert.match(page, /item\.key === 'comment' \? ' tracking-chip--comment'/);
  assert.match(server, /action === 'record-pnr' \|\| action === 'record-tkt' \|\| action === 'comment'/);
  assert.match(server, /updateCbsUnresolvedBaggageDetails/);
  assert.match(drive, /'Passenger Name', 'Update Events'/);
  assert.match(drive, /!Q\$\{target\.rowNumber\}:R\$\{target\.rowNumber\}/);
  assert.match(drive, /function sanitizeSheetMultilineText[\s\S]*replace\(\/\\r\\n\?\/g, '\\n'\)/);
  assert.match(drive, /const isRecordEvent = key === 'record-pnr' \|\| key === 'record-tkt' \|\| key === 'record'/);
  assert.match(drive, /isRecordEvent \? sanitizeSheetMultilineText\(field\[1\], 5000\) : sanitizeSheetText\(field\[1\], 500\)/);
  assert.match(drive, /item\.key !== `record-\$\{recordType\}`/);
  assert.match(server, /function sanitizeCbsRecord[\s\S]*\.slice\(0, maxLength\)/);
  assert.match(server, /const record = sanitizeCbsRecord\(req\.body\?\.record, 5000\)/);
  assert.match(server, /type === 'record-pnr' \|\| type === 'record-tkt'/);
  assert.match(page, /recordTabsHtml\(row\.updateEvents \|\| \[\], `passenger-/);
  assert.match(page, /\$\{passengerNotificationHtml\(row\)\}\$\{passengerRecordPanel\}/);
  assert.match(page, /const historyHtml = resolvedHistory\.length \?[^;]+<\/section>` : '';/);
  assert.match(page, /\$\{formHtml\}\$\{commentsHtml\}\$\{historyHtml\}\$\{recordPanelHtml\}/);
  assert.match(page, /class="record-panel-card"><h3>Records<\/h3>/);
  assert.match(page, /function unresolvedCommentsHtml\(events = \[\], rowNumber = ''\)/);
  assert.match(page, /data-delete-unresolved-comment/);
  assert.match(server, /app\.post\('\/cbs-unresolved-baggage\/:rowNumber\/comments\/delete'/);
  assert.match(drive, /async function deleteCbsUnresolvedBaggageComment\(rowNumber, target = \{\}\)/);
  assert.match(page, /type === 'record-pnr' && item\.key === 'record'/);
  assert.match(page, /get\('Record'\) \|\| ''/);
  assert.match(page, /await new Promise\(\(resolve\) => setTimeout\(resolve, 750\)\)/);
  assert.match(page, /Unable to connect to the server\. Your update was not confirmed/);
});

test('Bag Room cases can change type and close out of Open Case', () => {
  assert.match(page, /option value="Rush bag">Rush bag<\/option><option value="Gate Bag">Gate Bag<\/option>/);
  assert.match(page, /'change-type'\]\)/);
  assert.match(server, /action === 'change-type'/);
  assert.match(server, /resolveCbsUnresolvedBaggageCase\(req\.params\.rowNumber, 'change-type'/);
  assert.match(drive, /async function changeCbsUnresolvedBaggageType/);
  assert.match(drive, /!E\$\{target\.rowNumber\}:F\$\{target\.rowNumber\}/);
});

test('completed On-hand cases move from Open Case to Closed Case', () => {
  assert.match(page, /new Set\(\['on-hand-rush', 'shipped', 'passenger-collected', 'case-close'\]\)/);
  assert.match(page, /const archived = Boolean\(row\.resolvedAt\) && archivedResolutions\.has\(String\(row\.resolution \|\| ''\)\.toLowerCase\(\)\)/);
  assert.match(page, /return showClosed \? archived : !archived/);
  assert.match(page, /onHandGroup\.hidden = false/);
  assert.match(page, /section === 'closed' \? 'Closed On-hand' : 'On-hand'/);
  assert.match(page, /renderUnresolvedBaggage\(window\._unresolvedBaggageSourceRows \|\| \[\]\)/);
  assert.match(server, /return res\.json\(\{ rows \}\)/);
  assert.doesNotMatch(server, /rows\.filter\(\(row\) => String\(row\.resolution \|\| ''\)\.toLowerCase\(\) !== 'on-hand-rush'/);
});

test('creating a Rush update keeps the On-hand case open', () => {
  assert.match(server, /updateCbsUnresolvedBaggageRush\(req\.params\.rowNumber, \{ originalTagNumber, rushTagNumber \}, updatedBy\)/);
  assert.match(drive, /async function updateCbsUnresolvedBaggageRush\(rowNumber, rush = \{\}, updatedBy = '', knownTarget = null\)/);
  assert.match(drive, /key:'on-hand-rush', title:'Create Rush'/);
  assert.match(drive, /!R\$\{target\.rowNumber\}/);
  const rushBlock = server.match(/if \(action === 'on-hand-rush'\) \{([\s\S]*?)\n    \}/)?.[1] || '';
  assert.doesNotMatch(rushBlock, /resolveCbsUnresolvedBaggageCase/);
  assert.match(rushBlock, /return res\.json\(result\)/);
});

test('On-hand WorldTracer updates sync to the matching Rush Bag case', () => {
  assert.match(server, /async function syncOnHandWorldTracerToRushBag\(record, updatedBy = ''\)/);
  assert.match(server, /normalizedCbsLinkTag\(rushBag\.originalTagNumber\) === originalTag/);
  assert.match(server, /updateCbsWorldTracerCase\(rushBag\.rowNumbers, \{/);
  assert.match(server, /result\.syncedRushBagCases = await syncOnHandWorldTracerToRushBag\(result\.record, updatedBy\)/);
});

test('On-hand progress updates sync to the home-page baggage search', () => {
  assert.match(server, /async function syncOnHandStatusToBaggage\(record, action, body = \{\}\)/);
  for (const status of ['WorldTracer Updated', 'Reopened', 'Create Rush', 'Passenger Collected / Case Closed', 'Case Closed', 'Shipped', 'Other']) {
    assert.match(server, new RegExp(status.replace(/[.*+?^${}()|[\]\\]/g, '\\$&')));
  }
  assert.match(server, /await updateTestBaggageRecord\(record\.bagTag, \{/);
  assert.match(server, /type: 'cbs'/);
  assert.equal((server.match(/await syncOnHandStatusToBaggage\(result\.record, action, req\.body\)/g) || []).length, 4);
  assert.match(drive, /else if \(updateType === 'cbs'\)/);
  assert.match(drive, /next\.status = sanitizeSheetText\(update\.status, 120\)/);
  assert.match(drive, /type: sanitizeSheetText\(update\.eventType, 80\) \|\| updateType/);
});

test('Other On-hand updates remain actionable in Open Case', () => {
  assert.match(page, /const active = row\.history\.find\(\(item\) => !item\.resolvedAt \|\| \['other', 'email'\]\.includes/);
  assert.match(page, /const formHtml = active/);
  assert.match(page, /<option value="other">Other resolution<\/option>/);
});

test('On-hand progress sorts Other resolutions with later comments by timestamp', () => {
  const progress = page.match(/function unresolvedProgressHtml\(row\) \{[\s\S]*?\n    \}/)?.[0] || '';
  assert.match(progress, /timestamp:Date\.parse\(event\.at \|\| ''\)/);
  assert.match(progress, /if \(aHasTime && bHasTime\) return a\.timestamp - b\.timestamp/);
  assert.match(progress, /sortedEvents\.slice\(\)\.reverse\(\)/);
  assert.doesNotMatch(progress, /events\.slice\(\)\.reverse\(\)/);
});

test('On-hand Case Close requires notes and archives the case', () => {
  assert.match(page, /<option value="case-close">Case Close<\/option>/);
  assert.match(page, /if \(action === 'case-close'\) return '<label class="wide"><span>Notes<\/span><textarea name="note" placeholder="Enter case close notes" required><\/textarea><\/label>'/);
  assert.match(server, /'passenger-collected', 'case-close', 'shipped'/);
  assert.match(server, /'case-close': 'Case Closed'/);
});

test('Passenger Collected closes an On-hand case without requiring notes', () => {
  assert.match(page, /if \(action === 'passenger-collected'\) return ''/);
  assert.doesNotMatch(page, /action === 'passenger-collected' \? 'Who collected the bag\?'/);
  assert.match(server, /let resolutionNote = action === 'passenger-collected' \? 'Passenger Collected \/ Case Closed' : note/);
  assert.match(server, /'passenger-collected': 'Passenger Collected \/ Case Closed'/);
  assert.match(server, /resolveCbsUnresolvedBaggageCase\(req\.params\.rowNumber, action, resolutionNote, updatedBy\)/);
});

test('case progress identifies the staff member who made each update', () => {
  assert.match(page, /function currentUpdater\(\)/);
  assert.match(page, /function updaterDisplayName\(value\)/);
  assert.match(page, /updater\.split\('@'\)\[0\]/);
  assert.match(page, /async function currentUpdater\(\)/);
  assert.match(page, /auth\.onAuthStateChanged\(\(nextUser\)/);
  assert.match(page, /return updaterDisplayName\(user\?\.email \|\| user\?\.displayName \|\| ''\)/);
  assert.match(page, /payload\.updatedBy = await currentUpdater\(\)/);
  assert.match(page, /if \(!payload\.updatedBy\) return alert\('Your signed-in account could not be identified/);
  assert.match(page, /Updated by: \$\{escapeHtml\(updaterDisplayName\(event\.by\)\)\}/);
  assert.match(page, /Updated by: \$\{escapeHtml\(updaterDisplayName\(item\.by\)\)\}/);
  assert.match(page, /escapeHtml\(updaterDisplayText\(item\.detail\)\)/);
  assert.match(page, /by: event\.by \|\| event\.updatedBy \|\| 'System'/);
  assert.match(page, /by:row\.submittedBy \|\| row\.createdBy \|\| 'System'/);
  assert.match(page, /by:row\.resolvedBy \|\| updaterFromText\(row\.resolutionNote\) \|\| 'System'/);
  assert.match(drive, /createdBy: sanitizeSheetText\(record\.submittedBy, 160\)/);
  assert.match(drive, /resolvedBy:sanitizeSheetText\(resolvedBy, 160\)/);
  assert.match(drive, /worldTracerUpdatedBy:sanitizeSheetText\(updatedBy, 160\)/);
  assert.match(server, /updateFields\.updateEvent\.by = sanitizeCbsText\(req\.body\?\.updatedBy, 160\)/);
  assert.match(server, /Updated by: \$\{updatedBy\}/);
  assert.match(drive, /by: sanitizeSheetText\(fallback\.by \|\| event\.by, 160\)/);
  assert.match(drive, /'WorldTracer Updated By'/);
});

test('Closed On-hand cases can update WorldTracer or reopen', () => {
  assert.match(page, /<option value="worldtracer">Update WorldTracer<\/option><option value="reopen">Reopen<\/option>/);
  assert.match(page, /if \(action === 'reopen'\) return '<p class="muted wide">Reopen this case and return it to Open Case\.<\/p>'/);
  assert.match(page, /value="\$\{escapeHtml\(worldTracerFileNumber\)\}" required/);
  assert.match(server, /if \(action === 'reopen'\) \{/);
  assert.match(server, /reopenCbsUnresolvedBaggageCase\(req\.params\.rowNumber\)/);
  assert.match(drive, /async function reopenCbsUnresolvedBaggageCase\(rowNumber\)/);
  assert.match(drive, /!I\$\{target\.rowNumber\}:K\$\{target\.rowNumber\}/);
});

test('On-hand shipping uses the Passenger Filed delivery methods without email handling', () => {
  const onHandFields = page.match(/if \(action === 'shipped'\) return `([\s\S]*?)`;/)?.[1] || '';
  for (const method of ['ADC - All Day Courier', 'MBI DELIVERY', 'BDO', 'FedEx Delivery', 'Passenger Pay for Shipping']) assert.match(onHandFields, new RegExp(method));
  assert.match(onHandFields, /data-shipping-tracking hidden/);
  assert.match(onHandFields, /data-shipping-address hidden/);
  assert.match(server, /if \(action === 'shipped'\) \{/);
  assert.match(server, /A tracking number is required for FedEx Delivery/);
});

test('Create Rush only asks for a WorldTracer file when the On-hand case has none', () => {
  assert.match(page, /worldTracerFileNumber \? `<input type="hidden" name="worldTracerFileNumber"/);
  assert.match(page, /data-world-tracer-file="\$\{escapeHtml\(active\.worldTracerFileNumber\)\}"/);
  assert.match(page, /unresolvedUpdateFieldsHtml\(select\.value, form\.dataset\.bagTag, form\.dataset\.worldTracerFile\)/);
});

test('On-hand tags can be exchanged from Add On-hand and Resolution', () => {
  assert.match(page, /data-add-baggage-mode="exchange">Exchange/);
  assert.match(page, /const exchangeButton = '<button type="button" data-add-baggage-mode="exchange">Exchange<\/button>'/);
  assert.match(page, /direction === 'exchange'/);
  assert.match(page, /Select Current Open On-hand/);
  assert.match(page, /name="onHandRowNumber"/);
  assert.match(page, /newTagNumber[^>]+value="\$\{escapeHtml\(bagTag\)\}" readonly/);
  assert.match(page, /<option value="exchange">Exchange<\/option>/);
  assert.match(page, /name="newTagNumber"/);
  assert.match(page, /payload\.action = 'exchange'/);
  assert.match(page, /encodeURIComponent\(payload\.onHandRowNumber\)/);
  assert.match(server, /if \(action === 'exchange'\)/);
  assert.match(server, /exchangeCbsUnresolvedBaggageTag\(req\.params\.rowNumber, newTagNumber, updatedBy\)/);
});

test('On-hand exchange is saved to Google Sheets and shows old and new tags', () => {
  assert.match(drive, /'Exchange History'/);
  assert.match(drive, /async function exchangeCbsUnresolvedBaggageTag/);
  assert.match(drive, /Tag exchanged: \$\{target\.bagTag\} -> \$\{nextTag\}/);
  assert.match(drive, /JSON\.stringify\(exchangeHistory\)/);
  assert.match(page, /exchange-tag-old/);
  assert.match(page, /exchange-tag-new/);
  assert.match(page, /grid-template-columns:max-content 74px max-content/);
  assert.match(page, /exchange-tag-flow"><span class="exchange-tag-old">\$\{escapeHtml\(lastExchange\.oldTag\)\}<\/span><span class="exchange-tag-arrow"[^>]*>→/);
  assert.match(page, /exchange-tag-arrow-label">Exchange<\/span>/);
  assert.match(page, /<span class="exchange-tag-new">\$\{editableBagTagHtml\(row\.bagTag,active\|\|row\)\}<\/span>/);
  assert.match(page, /\.exchange-tag-arrow::before,\.exchange-tag-arrow::after/);
  assert.match(page, /detail:`\$\{exchange\.oldTag\} → \$\{exchange\.newTag\}`/);
  assert.match(page, /<col style="width:\$\{isBagRoomGroup \? 200 : 310\}px">\$\{rushTagColumn\}/);
});

test('home Baggage add flow also supports On-hand Exchange', () => {
  assert.match(indexPage, /data-test-create-mode="exchange"/);
  assert.match(indexPage, /function renderTestExchangeForm\(newTag, rows = \[\]\)/);
  assert.match(indexPage, /async function renderTestAddChoice\(bagTag\)/);
  assert.match(indexPage, /const exchangeButton = `<button class="test-choice-card" type="button" data-test-create-mode="exchange">/);
  assert.match(indexPage, /Select current Open On-hand/);
  assert.match(indexPage, /data-test-exchange-form/);
  assert.match(indexPage, /submitTestExchange\(exchangeForm\)/);
  assert.match(indexPage, /action:"exchange", newTagNumber, updatedBy:currentUserName\(\)/);
  assert.match(server, /latestExchange\?\.oldTag \|\| record\.bagTag/);
  assert.match(drive, /next\.bagTag = newBagTag/);
});

test('Not load bags hides and disables Current location', () => {
  assert.match(indexPage, /data-test-outbound-location/);
  assert.match(indexPage, /const needsLocation = status !== "Not load bags"/);
  assert.match(indexPage, /locationInput\.disabled = !needsLocation/);
  assert.match(page, /data-add-outbound-location hidden/);
  assert.match(page, /const needsLocation = status\.value !== 'Not load bags'/);
  assert.match(page, /locationInput\.disabled = !needsLocation/);
  assert.match(page, /if \(!needsLocation\) locationInput\.value = ''/);
});

test('Outbound form orders shared fields and supports adding multiple bag tags', () => {
  const outbound = indexPage.match(/if \(mode === "outbound"\) \{([\s\S]*?)\n        \}/)?.[1] || '';
  assert.ok(outbound.indexOf('<span>Date</span>') < outbound.indexOf('<span>Type</span>'));
  assert.ok(outbound.indexOf('<span>Type</span>') < outbound.indexOf('${bagTagInput}'));
  assert.match(outbound, /class="test-outbound-bag-tags" data-test-outbound-bag-tags/);
  assert.match(indexPage, /\.test-outbound-bag-tags \{\s*grid-column: 1 \/ -1/);
  assert.match(outbound, /data-test-add-bag-tag[^>]*aria-label="Add another bag tag">\+/);
  assert.match(indexPage, /data-test-outbound-bag-tags[^\n]*input\[name="bagTag"\]/);
  assert.match(indexPage, /insertAdjacentHTML\("beforeend"/);
  assert.match(indexPage, /data-test-remove-bag-tag/);
  assert.match(indexPage, /for \(const entry of entries\)/);
  const cbsOutbound = page.match(/if \(direction === 'outbound'\) return `([\s\S]*?)`;\r?\n/)?.[1] || '';
  assert.ok(cbsOutbound.indexOf('<span>Date</span>') < cbsOutbound.indexOf('<span>Type</span>'));
  assert.ok(cbsOutbound.indexOf('<span>Type</span>') < cbsOutbound.indexOf('<span>Bag Tag Number</span>'));
  assert.match(cbsOutbound, /data-add-outbound-bag-tags/);
  assert.match(cbsOutbound, /data-add-outbound-bag-tag[^>]*aria-label="Add another bag tag">\+/);
  assert.match(page, /formData\.getAll\('bagTag'\)/);
  assert.match(page, /for \(const payload of payloads\)/);
});

test('home Baggage search avoids duplicate requests and repeated submissions', () => {
  assert.match(indexPage, /let testBagSearchPending = false/);
  assert.match(indexPage, /if \(!testOutput \|\| testBagSearchPending\) return/);
  assert.match(indexPage, /const data = await apiJson\(`\/test-baggage\/\$\{encodeURIComponent\(bagTag\)\}`\)/);
  const searchBody = indexPage.match(/async function searchTestBag\(event\) \{([\s\S]*?)\n      \}/)?.[1] || '';
  assert.doesNotMatch(searchBody, /cbs-unresolved-baggage/);
  assert.match(searchBody, /searchButton\.disabled = true/);
  assert.match(searchBody, /searchButton\.disabled = false/);
});

test('Baggage creation returns a clear retry response for Sheets quota limits', () => {
  assert.match(server, /err\?\.code === 429 \|\| \/quota exceeded\|rate limit\/i/);
  assert.match(server, /res\.set\('Retry-After', '60'\)/);
  assert.match(server, /Google Sheets is temporarily busy\. Please wait 60 seconds and submit again\./);
});

test('home Baggage Update menu supports Exchange', () => {
  assert.match(indexPage, /data-test-update-mode="exchange"/);
  assert.match(indexPage, /<button type="button" data-test-update-mode="exchange" class="\$\{activeMode === "exchange"/);
  assert.match(indexPage, /activeMode === "exchange"/);
  assert.match(indexPage, /field\("New tag number", "newTagNumber"/);
  assert.match(indexPage, /test-exchange-old.*record\.bagTag/);
  assert.match(indexPage, /test-exchange-arrow-label">Exchange/);
  assert.match(indexPage, /if \(mode === "exchange"\)/);
  assert.match(indexPage, /This bag does not have an Open On-hand case/);
  assert.match(indexPage, /action:"exchange", newTagNumber, updatedBy:currentUserName\(\)/);
});

test('CBS passenger information keeps all operationally required fields visible', () => {
  const requiredFields = page.match(/const requiredPassengerFields = \[([\s\S]*?)\n\s*\];/)?.[1] || '';
  for (const label of ['Passenger Name', 'Email', 'Phone', 'Ticket Number', 'Flight']) {
    assert.match(requiredFields, new RegExp(`label\\('${label.replace(/[.*+?^${}()|[\]\\]/g, '\\$&')}'`));
  }
  assert.doesNotMatch(requiredFields, /label\('Bag Tag'/);
  assert.match(page, /requiredFieldGrid\(passengerFields\)/);
  assert.match(page, /PirDelivery.fields\(row,\s*document.documentElement.lang\)/);
  assert.match(page, /fieldGrid\(deliveryFields\)/);
});

test('CBS tracking offers the request bags stage', () => {
  assert.match(page, /key:'requested_bags', text:'Request Bags'/);
  assert.match(page, /if \(key === 'requested_bags'\) return input\('From which station\?', 'fromStation'\)/);
  assert.match(page, /requested\[\\s_-\]\*bags\?/);
  assert.doesNotMatch(page, /event\.key === 'requested_bags' \? 'Update'/);
  assert.match(page, /tracking-step-number/);
  assert.match(page, /const latestClass = index === currentEventIndex \? ' is-latest'/);
  assert.match(page, /tracking-chip:not\(:last-child\)::after \{ content:""/);
  assert.match(page, /label\('Case Progress', '案件进度'\)/);
  assert.match(page, /content:"CURRENT"/);
});

test('CBS tracking sends the authorization form to the passenger from Email', () => {
  assert.doesNotMatch(page, /key:'open_bag_authorization_pvg', text:'Require Open Bag Authorization at PVG'/);
  assert.match(page, /value="require_open_bag_authorization_pvg">Sent authorization form to passenger/);
  assert.match(server, /title:'Sent authorization form to passenger'/);
  assert.match(page, /PVG open-bag authorization email/);
  assert.match(server, /【需要您的授权】行李开箱检查通知/);
  assert.match(server, /Authorization Required for Baggage Inspection at PVG/);
  assert.match(server, /getCbsOpenBagAuthorizationPdf\(\)/);
  assert.match(server, /pdfBuffer:\s*authorizationForm\.buffer/);
  assert.match(server, /filename:\s*authorizationForm\.name/);
  assert.match(drive, /const defaultFileId = \['1Nfs3j7DcXYe', 'zPgcyKz894P', 'X8nNX3-GrA'\]\.join\(''\)/);
  assert.match(drive, /CBS_OPEN_BAG_AUTHORIZATION_FILE_ID \|\| defaultFileId/);
  assert.doesNotMatch(drive, /CBS_OPEN_BAG_AUTHORIZATION_FILE_ID is required/);
  assert.match(drive, /drive\.files\.get\(\{ fileId, alt:'media' \}/);
  assert.doesNotMatch(server, /assets', 'Letter of Authorization\.pdf'/);
});

test('CBS case progress runs newest-to-oldest and shows DPR automatic closure', () => {
  assert.match(page, /map\(\(group, index\) => \(\{ \.\.\.group, stepNumber:index \+ 1 \}\)\)\s*\.reverse\(\)/);
  assert.match(page, /caseType === 'DPR'/);
  assert.match(page, /Closed automatically after WorldTracer update/);
});

test('AHL case progress follows the fixed baggage workflow', () => {
  const workflow = page.match(/function orderedCaseProgressEvents[\s\S]*?function trackingControlHtml/)?.[0] || '';
  assert.match(workflow, /caseType !== 'AHL'/);
  const labels = ['Create Case', 'Update WorldTracer', 'Sent authorization form to passenger', 'Sent Open Bag Authorization to PVG', 'Request Bags', 'Baggage transfer status update - ETA', 'Shipping / Pick-up Bags / Other Update', 'Case Close'];
  let previous = -1;
  labels.forEach((label) => {
    const position = workflow.indexOf(`'${label}'`, previous + 1);
    assert.ok(position > previous, `${label} should follow the previous AHL stage`);
    previous = position;
  });
  assert.match(workflow, /const operationalUpdates = chronological\.filter\(\(event\) => !fixedEvents\.has\(event\)\)/);
});

test('DPR and AHL progress display stages that have not started', () => {
  assert.match(page, /const pending = \(key, title\) => \(\{ key, title, planned:true/);
  assert.match(page, /closed \|\| pending\('closed', 'Case Close'\)/);
  assert.match(page, /event\.planned \? `<small>\$\{label\('Not started', '尚未开始'\)\}<\/small>`/);
  assert.match(page, /const currentEventIndex = sortedEvents\.findIndex\(\(\{ event \}\) => !event\.planned\)/);
});

test('CBS Email stage sends a signed open-bag authorization file to PVG', () => {
  assert.match(page, /key:'email', text:'Email'/);
  assert.match(page, /Sent Open Bag Authorization to PVG/);
  assert.match(page, /authorization-upload-plus">\+<\/span>/);
  assert.match(page, /authorization-upload-title">Letter of Authorization<\/span>/);
  assert.match(page, /\[data-pvg-email-field\]\[hidden\],\[data-email-eta-field\]\[hidden\] \{ display:none; \}/);
  assert.match(page, /<span>Email To<\/span><select name="emailTo" required>/);
  assert.match(page, /pd-bag-intl@ceair\.com/);
  assert.match(page, /pd-bag-dom@ceair\.com/);
  assert.doesNotMatch(page, /accept="application\/pdf,\.pdf"/);
  assert.match(page, /Select the signed file/);
  assert.match(page, /reader\.readAsDataURL\(file\)/);
  assert.match(page, /payload\.attachments = \[\{ filename:file\.name/);
  assert.match(page, /mimeType:file\.type \|\| 'application\/octet-stream'/);
  assert.doesNotMatch(page, /const file = form\.elements\.authorizationFile/);
  assert.match(server, /attachments\.length !== 1/);
  assert.doesNotMatch(server, /attachments\[0\]\.mimeType !== 'application\/pdf'/);
  assert.match(server, /行李开箱检查授权文件 – WorldTracer \$\{fileNumber\}/);
  assert.match(server, /WorldTracer 案件编号：\$\{fileNumber\}/);
  assert.match(server, /行李牌号码：\$\{bagTag\}/);
  assert.match(server, /\['pd-bag-intl@ceair\.com', 'pd-bag-dom@ceair\.com'\]\.includes\(emailTo\)/);
  assert.match(server, /passengerEmail:emailTo/);
  assert.match(server, /attachments:emailAttachments/);
  assert.match(server, /A signed Letter of Authorization attachment is required/);
  assert.doesNotMatch(page.match(/const notifications = \[([\s\S]*?)\]\.filter/)?.[1] || '', /Signed authorization sent to PVG/);
  assert.match(page, /tracking-chip--email,\.tracking-chip--email\.is-latest/);
  assert.match(page, /event\.key === 'email' \? event\.title/);
  assert.match(page, /case-update\[data-update-mode="email"\] \{ grid-template-columns:minmax\(240px,420px\); \}/);
});

test('CBS form accepts optimized attachments and Discord posts them in batches', () => {
  assert.match(pirForm, /up to 4 files under Others \(22 MB total after photo optimization\)/);
  assert.match(pirForm, /if \(selectedCount > 20\)/);
  assert.match(pirForm, /if \(totalBytes > 22 \* 1024 \* 1024\)/);
  assert.match(pirForm, /try \{\s*payload\.attachments = await collectRequiredAttachments\(\)/);
  assert.match(server, /const maxAttachments = 20/);
  assert.match(server, /body\.attachments\.length > 20/);
  assert.match(server, /index \+= 10/);
  assert.match(server, /files: batches\[index\]/);
});

test('CBS form falls back to the original file when Safari cannot optimize an image', () => {
  assert.match(pirForm, /function fileToDataUrl\(file\)/);
  assert.match(pirForm, /imageFileToDataUrl\(file\)\.then\(\(result\) => \{/);
  assert.match(pirForm, /\}, \(\) => fileToDataUrl\(file\)\)/);
  assert.match(pirForm, /const mimeType = optimized \? 'image\/jpeg' : \(file\.type \|\| 'application\/octet-stream'\)/);
});

test('CBS form recognizes Safari Load failed as an interrupted request', () => {
  assert.match(pirForm, /failed to fetch\|load failed\|network request failed/);
});

test('CBS case creation sends email and Discord attachments in parallel', () => {
  assert.match(server, /const emailDelivery = sendCbsCaseEmail/);
  assert.match(server, /const discordDelivery = sendCbsAttachmentsToDiscord/);
  assert.match(server, /Promise\.all\(\[emailDelivery, discordDelivery\]\)/);
  assert.match(server, /CBS_CREATE_DELIVERY_WAIT_MS/);
  assert.match(server, /deliveryPending/);
  assert.match(pirForm, /Attachments are still being delivered/);
});

test('CBS tracking moves the baggage transfer ETA update under Email', () => {
  assert.doesNotMatch(page, /key:'information', text:'Information'/);
  assert.doesNotMatch(page, /name="informationType"/);
  assert.match(page, /value="baggage_transfer_status_eta">Baggage transfer status update - ETA/);
  assert.match(page, /name="estimatedArrivalTime" type="date" disabled required/);
  assert.match(page, /data-email-eta-field/);
  assert.doesNotMatch(page, /data-update-mode="information"/);
  assert.match(page, /Baggage transfer status update - ETA email/);
  assert.match(server, /emailAction === 'baggage_transfer_status_eta'/);
  assert.match(server, /updateEvent:\{ key:'email', title:'Baggage transfer status update - ETA'/);
});

test('CBS Email no longer offers the address confirmation request', () => {
  assert.doesNotMatch(page, /value="address_confirm_request">Address Confirm Request Email/);
  assert.match(server, /function addressConfirmRequestEmail\(record = \{\}\)/);
  assert.match(server, /Baggage Pick-Up \/ Delivery Address Confirmation – WorldTracer/);
  assert.match(server, /行李领取 \/ 配送地址确认 – WorldTracer/);
  assert.match(server, /Delivery to the Address on File/);
  assert.match(server, /配送至报失记录中的地址/);
  assert.match(server, /If we do not receive a response from you/);
  assert.match(server, /如果我们未收到您的回复/);
  assert.match(server, /emailAction === 'address_confirm_request'/);
  assert.match(server, /addressConfirmRequestEmail\(record\)/);
});

test('CBS Email offers baggage pickup or delivery method confirmation in all three entries', () => {
  assert.equal((page.match(/value="baggage_pickup_delivery_method_confirmation"/g) || []).length, 3);
  assert.match(page, /Baggage Pick-Up \/ Delivery Method Confirmation/);
  assert.match(server, /function baggagePickupDeliveryMethodConfirmationEmail\(record = \{\}\)/);
  assert.match(server, /Baggage Pick-Up \/ Delivery Method Confirmation – WorldTracer \$\{fileNumber\}/);
  assert.match(server, /行李领取 \/ 寄送方式确认 – WorldTracer \$\{fileNumber\}/);
  assert.match(server, /Before your baggage becomes available, we would like to confirm your preferred method/);
  assert.match(server, /Please select one of the following options/);
  assert.match(server, /You will pick up your baggage in person at Los Angeles International Airport \(LAX\)/);
  assert.match(server, /在您的行李可以领取或配送之前，我们希望提前确认您希望采用哪种方式接收行李/);
  assert.match(server, /请选择以下其中一种方式/);
  assert.match(server, /您将自行前往洛杉矶国际机场（LAX）领取行李/);
  assert.match(server, /您希望我们将行李配送至您在行李报失记录（Report）中提供的地址/);
  assert.match(server, /If we do not receive a response from you, we will proceed with delivery/);
  assert.match(server, /如果我们未收到您的回复，我们将默认按照您在行李报失记录（Report）中提供的地址安排配送/);
  assert.match(server, /baggagePickupDeliveryMethodConfirmationEmail\(record\)/);
  assert.match(server, /baggagePickupDeliveryMethodConfirmationEmail\(emailRecord\)/);
});

test('changing Current Stage replaces the form with fields for that stage', () => {
  assert.match(page, /const controls = select\.closest\('\.case-detail-right'\) \|\| select\.closest\('\.tracking-workspace'\)/);
  assert.match(page, /form\.dataset\.updateMode = select\.value/);
  assert.match(page, /fields\.innerHTML = inlineUpdateFieldsHtml\(select\.value, \{ event:form\.dataset\.hasUpcomingRush/);
  assert.match(page, /if \(key === 'worldtracer'\) return input\('File number', 'fileNumber'\)/);
  assert.doesNotMatch(page, /if \(key === 'information'\)/);
  assert.match(page, /if \(key === 'requested_bags'\) return input\('From which station\?', 'fromStation'\)/);
  assert.match(page, /if \(key === 'shipping'\) return \[shippingMethodSelect/);
  assert.doesNotMatch(page, /input\('AKE number\?', 'akeNumber'\)/);
});

test('Upcoming Rush updates populate the Passenger Filed summary', () => {
  assert.match(page, /requested_bags', text:'Requested Bags'[\s\S]*upcoming_rush', text:'Upcoming Rush'/);
  assert.match(page, /name="rushFlight" value="\$\{escapeHtml\(values\.rushFlight \|\| 'MU583'\)\}"[\s\S]*name="rushDate" type="date"[\s\S]*name="rushTagNumber"[\s\S]*required/);
  assert.match(server, /type === 'upcoming_rush'[\s\S]*Rush Flight[\s\S]*Rush Date[\s\S]*Rush Tag/);
  assert.match(page, /showUpcomingRush = rows\.some[\s\S]*showUpcomingRush \? '<th class="rush-date-heading">Rush Flight \/ Date<\/th><th>Rush Tag<\/th>' : ''/);
  assert.match(page, /const bagTagColumn = showUpcomingRush \? '<col style="width:180px">' : '<col>'/);
  assert.match(page, /item\.key === 'upcoming_rush'/);
  assert.match(page, /rushDate === todayKey \? '<span class="rush-today">Today<\/span>' : ''/);
  assert.match(page, /grid-template-columns:44px auto/);
  assert.match(page, /case-summary-row td \{ vertical-align:middle/);
  assert.match(page, /rush-tag-summary,\.on-hand-tag-summary \{ display:inline-flex; align-items:center; min-height:29px/);
  assert.match(page, /rush-date-heading \{ padding-left:64px !important/);
  assert.match(page, /class="rush-today-slot">\$\{rushToday\}<\/span><span>\$\{escapeHtml/);
  assert.match(page, /@keyframes rush-today-hop/);
  assert.match(page, /replace\(\/\^\(\[A-Z\]\{2\}\)\\s\*\(\\d\+\)\$\/i, '\$1 \$2'\)/);
  assert.match(page, /formattedFlight\}\/ \$\{formattedDate\}/);
  assert.match(page, /class="danger delete-upcoming-rush"[\s\S]*value="upcoming_rush_delete" formnovalidate>Delete Upcoming Rush/);
  assert.match(page, /button\.delete-upcoming-rush \{ grid-column:2/);
  assert.match(server, /deleteEventKey:'upcoming_rush'/);
  assert.match(drive, /currentEvents\.filter\(\(event\) => event\.key !== \(update\.replaceEventKey \|\| update\.deleteEventKey\)\)/);
});

test('Upcoming Rush updates notify the operations Discord channel', () => {
  assert.match(server, /CBS_UPCOMING_RUSH_DISCORD_CHANNEL_ID = process\.env\.CBS_UPCOMING_RUSH_DISCORD_CHANNEL_ID \|\| '1252032351131799654'/);
  assert.match(server, /async function sendUpcomingRushToDiscord\(record, updateEvent\)/);
  for (const field of ['Passenger', 'WorldTracer', 'Original bag tag', 'Rush flight', 'Rush date', 'Rush tag']) {
    assert.ok(server.includes(`\`${field}:`), field);
  }
  assert.doesNotMatch(server.match(/async function sendUpcomingRushToDiscord[\s\S]*?\n\}/)?.[0] || '', /Updated by:/);
  assert.match(server, /updateFields\.updateEvent\?\.key === 'upcoming_rush'[\s\S]*finishUpcomingRushUpdate\(result\.record, updateFields\.updateEvent/);
  assert.match(server, /sendUpcomingRushToDiscord\(record, updateEvent\)/);
  assert.match(server, /CBS Upcoming Rush Discord notification error/);
});

test('Rush Bag cases with MU586 notify Discord and treat WorldTracer as optional', () => {
  assert.match(server, /CBS_RUSH_BAG_DISCORD_CHANNEL_ID = process\.env\.CBS_RUSH_BAG_DISCORD_CHANNEL_ID \|\| '1574549650311221301'/);
  const sender = server.match(/async function sendRushBagToDiscord[\s\S]*?\n\}/)?.[0] || '';
  assert.doesNotMatch(sender, /if \(!worldTracerFileNumber\)/);
  assert.match(sender, /\.\.\.\(worldTracerFileNumber \? \[`WorldTracer File Number:/);
  assert.match(sender, /flightNumber[\s\S]*=== 'MU586'/);
  assert.match(sender, /Original Tag Number:/);
  assert.match(sender, /RUSH Tag Number:/);
  assert.match(sender, /RUSH Itinerary:/);
  assert.doesNotMatch(sender, /Updated by|updatedBy|employee/i);
  assert.match(server, /if \(!linked\.length\)[\s\S]*appendCbsWorldTracerCase\(record\)[\s\S]*addRushBagDiscordResult/);
  assert.match(server, /for \(const current of linked\)[\s\S]*updateCbsWorldTracerCase\(current\.rowNumbers/);
  assert.match(server, /linkedRecordsUpdated:linked\.length[\s\S]*addDuplicateRushBagDiscordResult/);
});

test('duplicate Rush Bag submissions do not notify Discord again', () => {
  assert.match(server, /findLinkedRushBagRecords\(existing, record\)/);
  assert.match(server, /withRushBagWriteLock/);
  assert.match(server, /created:false[\s\S]*updated:true[\s\S]*addDuplicateRushBagDiscordResult/);
  assert.match(server, /saveLinkedRushBag\(\{ worldTracerFileNumber, originalTagNumber, rushTagNumber, flightRows/);
});

test('new Rush itineraries default to todays MU586 LAX-PVG flight while added flights stay blank', () => {
  assert.match(page, /function defaultRushFlight\(\)/);
  assert.match(page, /return \{ flightDate, flightNumber:'MU586', from:'LAX', to:'PVG' \}/);
  assert.match(page, /addRushFlightRow\(defaultRushFlight\(\)\)/);
  assert.match(page, /data-unresolved-flight-rows>\$\{rushFlightRowHtml\(defaultRushFlight\(\)\)\}/);
  assert.match(page, /addRushFlight\?\.addEventListener\('click', \(\) => addRushFlightRow\(\)\)/);
  assert.match(page, /input\[type="date"\]\{width:100%;height:52px;min-height:52px/);
});

test('Missing Bag Report shows the LAXTEC phone contact', () => {
  assert.match(page, /class="missing-report-contact" href="tel:\+14243121860"/);
  assert.match(page, /LAXTEC: 424-312-1860/);
  assert.match(page, /aria-label="Call LAXTEC at 424-312-1860"/);
});

test('Missing Bag Report offers Create Rush and Acknowledge for open rows', () => {
  assert.match(page, /data-ack-missing="\$\{escapeHtml\(identifier\)\}">Acknowledge/);
  assert.match(page, /data-create-missing-rush="\$\{escapeHtml\(identifier\)\}"/);
  assert.match(page, /worldTracerForm\.dataset\.missingRow/);
  assert.match(page, /data-missing-original-tag="\$\{escapeHtml\(originalTagNumber\)\}"/);
  assert.match(page, /const originalTagNumber = String\(row\.bagTag \|\| ''\)\.trim\(\)\.toUpperCase\(\)/);
  assert.match(page, /Original tag number retained from the Missing Bag Report\. Please update it/);
  assert.match(server, /action === 'link-rush'/);
});

test('baggage tag fields accept alphanumeric airline designators including B6 and 3U', () => {
  assert.match(page, /function rushBagTagNumber\(value, airline = ''\)/);
  assert.match(page, /\^\[A-Z0-9\]\{2\}\[0-9\]\{6\}\$/);
  assert.match(page, /`\$\{airlineCode\}\$\{tag\.slice\(-6\)\}`/);
  assert.match(page, /pattern="\[A-Za-z0-9\]\{2\}\[0-9\]\{6\}" minlength="8" maxlength="8"/);
  assert.match(page, /DL123456, B6123456, or 3U515289/);
  assert.match(server, /function isValidRushBagTag\(value\)/);
  assert.match(server, /\^\[A-Z0-9\]\{2\}\[0-9\]\{6\}\$/);
  assert.match(server, /isValidRushBagTag\(record\.originalTagNumber\)/);
  assert.match(server, /isValidRushBagTag\(record\.rushTagNumber\)/);
  assert.match(server, /normalized\.match\(\/\^\(\[A-Z0-9\]\{2\}\)\(\\d\{6,\}\)\$\//);
  assert.match(indexPage, /pattern="\[A-Z0-9\]\{2\}\[0-9\]\{6\}"/);
  assert.match(drive, /function isValidTestBagTag\(value\)[\s\S]*?\^\[A-Z0-9\]\{2\}\\d\{6\}\$/);
  assert.match(drive, /exchangeCbsUnresolvedBaggageTag[\s\S]*?\^\[A-Z0-9\]\{2\}\\d\{6\}\$/);
  assert.doesNotMatch(drive, /Bag tag must match MU123456 format/);
});

test('Passenger Filed displays multiple bag tags on separate lines', () => {
  assert.match(page, /function bagTagSummaryHtml\(value,row\)/);
  assert.match(page, /split\(\/\\s\*\\\/\\s\*\/\)/);
  assert.match(page, /class="bag-tag-list">\$\{tags\.map\(\(tag\) => row\?editableBagTagHtml/);
  assert.match(page, /<td class="sheet-meta">\$\{bagTagSummaryHtml\(displayBagTag\(row\),row\)\}<\/td>/);
  assert.match(page, /\.bag-tag-list \{ display:inline-grid; gap:5px/);
});

test('Upcoming Rush matches can link and close an On-hand case', () => {
  assert.match(page, /function normalizedRushTag[\s\S]*replace\(\/\[\\s-\]\+\/g, ''\)/);
  assert.match(page, /matchingOnHandForCase[\s\S]*normalizedRushTag\(item\.bagTag\) === tag/);
  assert.match(page, /matchingPassengerCaseForOnHand[\s\S]*normalizedRushTag\(upcomingRushDetails\(item\)\.rushTag\) === tag/);
  assert.match(page, /if \(window\._unresolvedBaggageLoaded\) renderUnresolvedBaggage\(window\._unresolvedBaggageSourceRows \|\| \[\]\)/);
  assert.match(page, /class="rush-match on-hand-match">Match<\/span>/);
  assert.match(page, /<span class="on-hand-tag-summary">\$\{matchBadge\}<span class="bag-tag-value">/);
  assert.match(page, /<col style="width:190px"><col style="width:200px"><col style="width:120px">/);
  assert.match(page, /data-link-on-hand=[\s\S]*data-link-case=/);
  assert.match(page, /\/link-on-hand`[\s\S]*onHandId:link\.dataset\.linkOnHand/);
  assert.match(server, /syncUpcomingRushOnHand[\s\S]*updateCbsUnresolvedBaggageWorldTracer/);
  assert.match(server, /app\.get\('\/cbs-unresolved-baggage'[\s\S]*matchedCase[\s\S]*Upcoming Rush match/);
  assert.match(server, /app\.post\('\/cbs-cases\/:rowNumber\/link-on-hand'[\s\S]*linked-passenger-file[\s\S]*key:'on_hand_match'/);
  assert.match(page, /'linked-passenger-file'/);
});

test('Current Stage comments appear in an orange progress node and above Notify Passenger', () => {
  assert.match(page, /\{ key:'comment', text:'Comment' \}/);
  assert.match(page, /if \(key === 'comment'\) return '<select name="commentPreset" data-comment-preset>/);
  assert.match(page, /Passenger-related issue\. Self-pickup or delivery at passenger’s expense\./);
  assert.match(page, /<option value="Passenger request Pick up at LAX">Passenger request Pick up at LAX<\/option>/);
  assert.match(page, /<textarea name="comment" placeholder="Write a comment" required><\/textarea>'/);
  assert.match(page, /if \(commentPreset\.value && comment\) comment\.value = commentPreset\.value/);
  assert.match(page, /tracking-chip--comment,\.tracking-chip--comment\.is-latest/);
  assert.match(page, /tracking-chip--comment[^\n]*background:#fffaeb[^\n]*color:#b54708[^\n]*#f79009/);
  assert.match(page, /\.case-comments \{[^\n]*border:1px solid #fedf89[^\n]*background:#fffaeb/);
  assert.match(page, /function caseCommentsHtml\(row\)/);
  assert.match(page, /class="case-comment"[\s\S]*Comment by/);
  assert.match(page, /\$\{trackingControlHtml\(row, 'current'\)\}\$\{caseCommentsHtml\(row\)\}<div class="case-detail-content">\$\{detailHtml\}<\/div>/);
  assert.match(server, /updateEvent:\{ key:'comment', title:'Comment', fields:\[\['Comment', comment\]\] \}/);
});

test('each Passenger Filed comment can be deleted independently', () => {
  assert.match(page, /data-delete-case-comment/);
  assert.match(page, /data-comment-at="\$\{escapeHtml\(event\.at \|\| ''\)\}"/);
  assert.match(page, /data-comment-text="\$\{escapeHtml\(comment\)\}"/);
  assert.match(page, /Delete this comment\?/);
  assert.match(page, /\/cbs-cases\/\$\{encodeURIComponent\(caseId\)\}\/comments\/delete/);
  assert.match(server, /app\.post\('\/cbs-cases\/:rowNumber\/comments\/delete'/);
  assert.match(server, /deleteCbsCaseComment\(req\.params\.rowNumber, \{ at, comment \}\)/);
  assert.match(drive, /async function deleteCbsCaseComment\(rowNumber, target = \{\}\)/);
  assert.match(drive, /event\.key === 'comment' && event\.at === targetAt && comment === targetComment/);
  assert.match(drive, /currentEvents\.filter\(\(_, index\) => index !== eventIndex\)/);
  assert.match(drive, /spreadsheets\.values\.update/);
});

test('case progress uses a vertical left column with case controls and details on the right', () => {
  assert.match(page, /\.case-detail-layout \{[^}]*grid-template-columns:minmax\(280px,360px\) minmax\(0,1fr\)/);
  assert.match(page, /\.tracking-history \{ display:grid/);
  assert.doesNotMatch(page, /scroll-snap-type|scrollbar-gutter|history\.scrollLeft/);
  assert.match(page, /overflow-y:auto/);
  assert.match(page, /scrollbar-width:none/);
  assert.match(page, /tracking-history::-webkit-scrollbar \{ display:none; \}/);
  assert.match(page, /requestAnimationFrame\(syncCaseProgressHeights\)/);
  assert.match(page, /\.reverse\(\);/);
  assert.match(page, /tracking-chip:not\(:last-child\)::after \{ content:""/);
  assert.match(page, /case-progress-column/);
  assert.match(page, /case-detail-right/);
  assert.match(page, /trackingControlHtml\(row, 'progress'\)/);
  assert.match(page, /trackingControlHtml\(row, 'current'\)/);
  assert.match(page, /\$\{caseCommentsHtml\(row\)\}<div class="case-detail-content">\$\{detailHtml\}<\/div>\$\{passengerNotificationHtml\(row\)\}/);
});

test('repeated copies of the same email share one progress stage', () => {
  assert.match(page, /function groupRepeatedEmailEvents\(events\)/);
  assert.match(page, /event\.key === 'email'.*group\.event\.key === 'email' && group\.event\.title === event\.title/);
  assert.match(page, /existing\.repeats\.push\(event\)/);
  assert.match(page, /groupRepeatedEmailEvents\(events/);
  assert.match(page, /repeatIndex \+ 2/);
  assert.match(page, /email sent/);
  assert.match(page, /第 \$\{ordinal\} 封邮件发送时间/);
  assert.match(page, /tracking-chip-repeat/);
});

test('Sent Open Bag Authorization to PVG uses a pale yellow outlined progress stage', () => {
  assert.match(page, /event\.title === 'Sent Open Bag Authorization to PVG' \? ' tracking-chip--email-sent-pvg'/);
  assert.match(page, /\.tracking-chip--email-sent-pvg,\.tracking-chip--email-sent-pvg\.is-latest \{[^}]*background:#fffbe8; color:#8a5a00; box-shadow:inset 0 0 0 2px #f5c451/);
  assert.match(page, /\.tracking-chip--email-sent-pvg \.tracking-step-number,\.tracking-chip--email-sent-pvg\.is-latest \.tracking-step-number \{ background:#d99a00; \}/);
  assert.match(page, /\.tracking-chip--email-sent-pvg \.tracking-chip-title \{ color:#8a5a00; \}/);
});

test('CBS tracking offers a Lost update with no extra fields', () => {
  assert.match(page, /key:'lost', text:'Lost'/);
  assert.match(page, /if \(key === 'lost'\) return ''/);
  assert.match(page, /data-cbs-update-mode="lost"/);
  assert.match(page, /Lost baggage notification email/);
});

test('CBS tracking no longer offers Forward to MU', () => {
  assert.doesNotMatch(page, /forward_mu|Forward to MU/);
});

test('shipping updates offer courier and passenger-paid delivery methods', () => {
  const passengerCaseShipping = page.match(/const shippingMethodSelect = '([^']+)'/)?.[1] || '';
  assert.match(page, /select name="shippingMethod" data-shipping-method required/);
  for (const method of ['ADC - All Day Courier', 'MBI DELIVERY', 'FedEx Delivery', 'Passenger Pay for Shipping']) assert.match(page, new RegExp(`<option>${method}<\\/option>`));
  assert.doesNotMatch(passengerCaseShipping, /<option>BDO<\/option>/);
  assert.match(page, /data-shipping-bdo/);
  assert.match(page, /name="bdo"/);
  assert.match(page, /data-shipping-tracking placeholder="Tracking number" disabled hidden/);
  assert.match(page, /needsTracking = shippingMethod\.value === 'FedEx Delivery'/);
  assert.match(page, /trackingInput\.required = needsTracking/);
  assert.match(page, /showsAddress = \['ADC - All Day Courier', 'MBI DELIVERY'\]\.includes\(shippingMethod\.value\)/);
  assert.doesNotMatch(page, /\['ADC - All Day Courier', 'MBI DELIVERY', 'FedEx Delivery', 'Passenger Pay for Shipping'\]\.includes/);
  assert.match(page, /addressInput\.required = false/);
  assert.match(page, /bdoInput\.required = showsAddress/);
});

test('Passenger Filed shipping automatically closes the case after recording shipping', () => {
  assert.match(server, /status: airportPickup \? 'Closed - Pick Up at Airport' : 'Closed - Shipping'/);
  assert.match(server, /followUpEvent: \{ key:'closed', title:'Case Closed', fields:\[\['Comment', 'shipped'\]\] \}/);
  assert.match(server, /if \(updateFields\?\.followUpEvent\) updateFields\.followUpEvent\.by/);
  assert.match(drive, /const appendedEvents = followUpEvent \? \[historyEvent, followUpEvent\] : \[historyEvent\]/);
});

test('CBS passenger detail view can recover values from the original form snapshot', () => {
  assert.match(page, /JSON\.parse\(row\.originalFormData\s*\|\|\s*'\{\}'\)/);
});

test('CBS baggage details use visual cards with column N as the legacy fallback', () => {
  assert.match(page, /BaggageGuide.bagsFromRecord\(row\)/);
  assert.match(page, /BaggageGuide.cards\(bags,document.documentElement.lang,\{caseType\}\)/);
  assert.match(page, /row.baggageDetails\|\|row.dprBagInfo/);
  assert.match(page, /row.baggageDetails\|\|row.ahlBagDescription/);
});

test('CBS detail view omits the redundant journey and address section', () => {
  assert.doesNotMatch(page, /<h3>\$\{label\('Journey and address'/);
});

test('PIR form labels the optional attachment category as Others', () => {
  assert.match(pirForm, /<span class="en">Others<\/span><span class="zh">其他附件<\/span>/);
  assert.doesNotMatch(pirForm, />Other document<\/span>/);
});

test('AHL and DPR collect per-bag manual tags and photos without flight fields', () => {
  assert.doesNotMatch(pirForm, /name="flightNo1"|name="flightDate1"|name="flightOrigin1"|name="destination1"/);
  assert.match(pirForm, /data-bag-tag/);
  assert.match(pirForm, /data-attachment-type="bagTag"/);
  assert.match(pirForm, /payload\.formVersion = 3/);
});

test('PIR form limits Others attachments to 4 on the client and server', () => {
  assert.match(pirForm, /data-attachment-type="other" data-max-attachments="4"/);
  assert.match(pirForm, /You may upload up to 4 files under Others/);
  assert.match(server, /if \(otherAttachmentCount > 4\)/);
  assert.match(server, /Use no more than 4 Others attachments\./);
});

test('expanded CBS cases show passenger email notification status', () => {
  assert.match(page, /function passengerNotificationHtml\(row\)/);
  assert.match(page, /Create report email/);
  assert.match(page, /WorldTracer update email/);
  assert.match(page, /Baggage request from other station email/);
  assert.match(page, /ADC baggage delivery email/);
  assert.match(page, /FedEx baggage delivery email/);
  assert.match(page, /Airport pickup closure email/);
  assert.match(page, /Passenger-paid shipping email/);
  assert.match(page, /sentKeys\.add\('adc_shipping'\)/);
  assert.match(page, /\.filter\(\(\[key\]\) => sentKeys\.has\(key\)\)/);
  assert.match(page, /passenger-notify-item is-sent/);
  assert.doesNotMatch(page, /sent \? ' is-sent'/);
  assert.doesNotMatch(page, /label\('Sent', '已发送'\)/);
  assert.match(page, /passengerNotificationHtml\(row\)/);
});


test('Email can notify a Passenger Filed case that baggage is ready for LAX pickup', () => {
  assert.match(page, /<option value="contact_pax_pickup_bags">Pick-up Bags - available<\/option>/);
  assert.match(page, /payload\.emailAction === 'sent_open_bag_authorization_to_pvg'/);
  assert.match(page, /data-pvg-email-field/);
  assert.match(server, /您的行李已可在洛杉矶机场领取 - 中国东方航空公司/);
  assert.match(server, /Your Baggage Available for Pick-Up at LAX - China Eastern Airlines/);
  assert.match(server, /Tom Bradley International Terminal（TBIT）A68 柜台办公室/);
  assert.match(server, /领取时间：上午 7:00 – 下午 2:00/);
  assert.match(server, /Pick-up Hours: 7:00 AM – 2:00 PM/);
  assert.match(server, /pickupEmail \|\| futurePickupEmail \|\| transferEtaEmail \|\| addressConfirmEmail \|\| pickupDeliveryMethodEmail \|\| requirePvgAuthorizationEmail \? record\.email/);
  assert.match(page, /'Pick-up Bags - available', 'Pick-up Bags - future available'/);
  assert.match(page, /const pickupBagsEmail = event\.key === 'email' && \['Pick-up Bags - available', 'Pick-up Bags - future available'\]\.includes\(event\.title\)/);
  assert.match(page, /pickupBagsEmail \? 'Pick-up Bags Email Sent'/);
});

test('On-hand Email asks for a recipient and sends the pickup notice there', () => {
  assert.match(page, /<option value="email">Email<\/option>/);
  assert.match(page, /if \(action === 'email'\) return .*Pick-up Bags - available/);
  assert.match(page, /<span>Email To<\/span><input name="emailTo" type="email"/);
  assert.match(server, /if \(action === 'email'\) \{/);
  assert.match(server, /if \(!isValidEmail\(emailTo\)\)/);
  assert.match(server, /sendCbsCaseEmail\(\{ passengerEmail:emailTo/);
  assert.match(server, /resolveCbsUnresolvedBaggageCase\(req\.params\.rowNumber, action, resolutionNote, updatedBy\)/);
});

test('sidebar Email sends either a signed PVG authorization or a passenger pickup notice', () => {
  assert.match(page, /id="missing-report-alert"[\s\S]*id="email-tab"[\s\S]*id="baggage-chart-tab"/);
  assert.match(page, /id="standalone-email-form"/);
  assert.match(page, /Sent Open Bag Authorization to PVG[\s\S]*Pick-up Bags - available/);
  assert.match(page, /pd-bag-intl@ceair\.com[\s\S]*pd-bag-dom@ceair\.com/);
  assert.match(page, /name="authorizationFile" type="file" required/);
  assert.match(page, /name="passengerEmail" type="email" placeholder="Passenger email address"/);
  assert.match(page, /label\[hidden\] \{ display:none !important; \}/);
  assert.match(page, /fetch\(`\$\{apiBase\}\/cbs-email`/);
  assert.match(server, /app\.post\('\/cbs-email'/);
  assert.match(server, /signedOpenBagAuthorizationToPvgEmail\(\{\}\)/);
  assert.match(server, /baggagePickupAtLaxEmail\(\{\}\)/);
});

test('CBS removes the passenger-related pickup option from Comment and Email menus', () => {
  assert.doesNotMatch(page, /value="passenger_related_pickup_or_fedex"/);
  assert.doesNotMatch(page, /<option value="Passenger-related issue\. Self-pickup or delivery at passenger’s expense\.">/);
  assert.doesNotMatch(server, /passenger_related_pickup_or_fedex/);
  assert.doesNotMatch(server, /function passengerRelatedPickupOrFedexEmail/);
});

test('standalone, Passenger Filed, and On-hand Email menus stay synchronized', () => {
  for (const action of ['pickup_wrong_bags', 'sent_open_bag_authorization_to_pvg', 'contact_pax_pickup_bags', 'pickup_bags_future_available', 'baggage_transfer_status_eta', 'baggage_pickup_delivery_method_confirmation', 'require_open_bag_authorization_pvg']) {
    assert.equal((page.match(new RegExp(`value="${action}"`, 'g')) || []).length, 3, `${action} should appear in all three Email menus`);
  }
  assert.doesNotMatch(page, /\{ key:'open_bag_authorization_pvg'/);
  assert.doesNotMatch(server, /type === 'open_bag_authorization_pvg'/);
});

test('Email menus offer the bilingual baggage inspection explanation', () => {
  assert.equal((page.match(/<option value="baggage_open_by_customs">Explanation - Baggage Open by Custom<\/option>/g) || []).length, 3);
  assert.match(server, /function baggageInspectionExplanationEmail\(record = \{\}\)/);
  assert.match(server, /Explanation Regarding Baggage Inspection/);
  assert.match(server, /关于行李可能被开箱检查的说明/);
  assert.match(server, /U\.S\. Customs and Border Protection upon arrival in the United States/);
  assert.match(server, /美国海关及边境保护局（U\.S\. Customs and Border Protection）/);
  assert.match(server, /emailAction === 'baggage_open_by_customs'/);
  assert.match(server, /needsWorldTracer = !\['sent_open_bag_authorization_to_pvg', 'contact_pax_pickup_bags', 'baggage_open_by_customs', 'pickup_wrong_bags', 'baggage_picked_up_by_another_passenger'\]/);
});

test('future pickup email requires an available date in all three Email forms', () => {
  assert.equal((page.match(/value="pickup_bags_future_available"/g) || []).length, 3);
  assert.match(page, /name="availableDate" type="date"/);
  assert.doesNotMatch(page, /name="emailBody"/);
  assert.doesNotMatch(server, /emailBody|withEditableCbsEmailBody|sanitizeCbsEmailBody/);
  assert.match(server, /function baggageFuturePickupAtLaxEmail/);
  assert.match(server, /Baggage Pick-Up Notice – WorldTracer \$\{fileNumber\}/);
  assert.match(server, /行李领取通知 – WorldTracer \$\{fileNumber\}/);
  assert.match(page, /label\[hidden\] \{ display:none !important; \}/);
});

test('Email forms keep Language below all conditional detail fields', () => {
  const standaloneForm = page.match(/<form class="worldtracer-form" id="standalone-email-form">([\s\S]*?)<\/form>/)?.[1] || '';
  assert.ok(standaloneForm.indexOf('Estimated arrival date') < standaloneForm.indexOf('<span>Language</span>'));
  const onHandFields = page.match(/if \(action === 'email'\) return `([\s\S]*?)`;/)?.[1] || '';
  assert.ok(onHandFields.indexOf('Estimated arrival date') < onHandFields.indexOf('<span>Language</span>'));
});

test('standalone available pickup email offers English and Chinese', () => {
  assert.match(page, /data-standalone-language-field hidden><span>Language<\/span><select name="language" disabled required><option value="en">English<\/option><option value="zh">中文<\/option>/);
  assert.match(page, /const show = !isPvg/);
  assert.match(server, /const record = \{ language:sanitizeCbsText\(req\.body\?\.language, 5\) === 'zh' \? 'zh' : 'en' \};\s*const message = baggagePickupAtLaxEmail\(record\)/);
});

test('PVG inspection authorization email includes the WorldTracer reference', () => {
  const template = server.match(/function openBagAuthorizationPvgEmail\(record\)[\s\S]*?\n}/)?.[0] || '';
  assert.match(template, /WorldTracer \$\{fileNumber\}/);
  assert.match(template, /WorldTracer 案件编号：\$\{fileNumber\}/);
  assert.match(template, /WorldTracer Reference Number: \$\{fileNumber\}/);
});

test('Add On-hand records the signed-in account as creator', () => {
  assert.match(page, /payload\.submittedBy = await currentUpdater\(\)/);
  assert.match(drive, /createdBy: sanitizeSheetText\(record\.submittedBy, 160\)/);
});

test('Bag Room shows and sends the daily MU586 unload notice only above five bags', () => {
  assert.match(page, /id="bag-room-notice-button"[^>]*hidden>Send Unload Notice Email/);
  assert.match(page, /todayBagRoomTags\.size <= 5/);
  assert.match(page, /background:#d92d20[\s\S]*animation:bagRoomNoticePulse/);
  assert.match(page, /window\._bagRoomNoticeSent = true;\s*bagRoomNoticeButton\.hidden = true/);
  assert.match(page, /fetch\(`\$\{apiBase\}\/cbs-bag-room-unload-notice`/);
  assert.match(server, /app\.post\('\/cbs-bag-room-unload-notice'/);
  assert.match(server, /bagRoomUnloadNoticeWasSent\(isoDate\)/);
  assert.match(server, /bagRoomUnloadAlertCompleted\.add\(isoDate\);[\s\S]*writeBagRoomUnloadAlertState/);
  assert.match(server, /res\.json\(\{ rows, bagRoomUnloadNoticeSent \}\)/);
  assert.match(page, /renderUnresolvedBaggage\(data\.rows \|\| \[\], Boolean\(data\.bagRoomUnloadNoticeSent\)\)/);
  assert.match(drive, /async function hasSentBagRoomUnloadAlertEmail\(subject\)/);
  assert.match(server, /if \(tags\.length <= 5\)/);
  assert.match(server, /subject:`MU586\/\$\{flightDate\}行李未装运通知`/);
  assert.match(drive, /to = '7X24bag@ceair\.com'/);
  assert.match(drive, /cc = \['xldou@ceair\.com', 'laxapmu@chinaeastern-usa\.com'\]/);
  assert.match(server, /机场行李分拣延误/);
});

test('Bag Room notice succeeds when a service account cannot create optional Drive state', () => {
  assert.match(drive, /service accounts do not have storage quota\|storage quota/);
  assert.match(drive, /Gmail sent history will be used instead/);
  assert.match(drive, /return \{ fileId:'', skipped:true, reason:'service-account-storage' \}/);
  assert.match(server, /async function persistBagRoomUnloadAlertState\(\)/);
  assert.match(server, /const stateSaved = await persistBagRoomUnloadAlertState\(\);[\s\S]*res\.json\(\{ sent:true, count:tags\.length, tags, email, stateSaved \}\)/);
});
