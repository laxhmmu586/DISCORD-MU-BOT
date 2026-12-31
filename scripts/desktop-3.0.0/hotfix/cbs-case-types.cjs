'use strict';
// LBS Open and Closed Case: four buttons (AHL, DPR, OHL, Unload Bag) instead of three. Closed Case
// lists go by closing time, newest first; Open Case keeps its order. Edits for the cbs.html of 3.1.4.
// Usage: node cbs-case-types.cjs <3.1.4 web folder> <output folder>  writes <output>/cbs.html
const CARDS = '#open-cases-card .case-summary-cards';
const CSS = `
    ${CARDS} { grid-template-columns:repeat(4,minmax(0,280px)); }
    @media (max-width:520px) { ${CARDS} { grid-template-columns:repeat(2,minmax(0,1fr)); } }
</style>`;
const typeButton = type => `<button class="case-stat-card${type === 'AHL' ? ' is-active' : ''}" type="button" role="tab" aria-selected="${type === 'AHL'}" data-case-group="passenger" data-case-type="${type}"><span class="case-stat-icon"><img class="cbs-art" src="/assets/cbs-icons/passenger.webp" alt="" width="38" height="38"></span><span class="case-stat-heading"><span class="case-stat-subtitle">${type}</span></span><strong class="case-stat-count" data-case-type-count="${type}">0</strong></button>`;
const HELPERS = `    // AHL and DPR apart; anything that is not DPR (Wrong Baggage Pickup too) is under AHL.
    let caseType='AHL',caseTypeCounts=null,caseTypeRequest='';
    function caseTypeOf(row) { return inferCaseType(row) === 'DPR' ? 'DPR' : 'AHL'; }
    // When the case was closed: the last Case Close, Lost or Final Destination; without one, the
    // shipment or DPR WorldTracer number that closed it; for old records without either, closedCaseDate.
    function closedSortTime(row) {
      let at = '';
      for (const event of parseUpdateNoteEvents(row)) {
        if (event.key === 'reopen') at = '';
        else if (['closed', 'lost', 'final_destination'].includes(event.key)) at = event.at || at;
        else if (!at && (event.key === 'shipping' || (event.key === 'worldtracer' && inferCaseType(row) === 'DPR'))) at = event.at;
      }
      return Date.parse(at) || Date.parse(closedCaseDate(row)) || 0;
    }
    function newestResolved(row) { return Math.max(0, ...row.history.map((item) => Date.parse(item.resolvedAt) || 0)); }
    // The list the numbers belong to: Open Case, or the chosen month of Closed Case.
    function caseTypeScope() { return window._caseView === 'closed' ? 'closed|' + (window._closedMonth || '') : 'open'; }
    function countCaseTypes(rows) {
      caseTypeCounts = { scope:caseTypeScope(), AHL:0, DPR:0 };
      rows.forEach((row) => { caseTypeCounts[caseTypeOf(row)]++; });
      void showCaseTypeCounts();
    }
    // The server only counts AHL and DPR together, so on the OHL and Unload Bag tabs the passenger
    // cases are read (from the page's cache when they are there) to count them apart.
    async function showCaseTypeCounts() {
      const closed = window._caseView === 'closed', scope = caseTypeScope(), known = caseTypeCounts?.scope === scope ? caseTypeCounts : null;
      const summary = window._cbsSummary?.caseCounts, total = summary ? (closed ? summary.closed[window._closedMonth] : summary.open)?.passenger || 0 : null;
      for (const type of ['AHL', 'DPR']) document.querySelector(\`[data-case-type-count="\${type}"]\`).textContent = known ? String(known[type]) : total === 0 ? '0' : '…';
      document.querySelector('[data-case-title-count="passenger"]').textContent = known ? \`(\${known[caseType]})\` : '';
      if (activeCbsSection !== (closed ? 'closed' : 'open') || activeCbsGroup === 'passenger' || (closed && !window._closedMonthChosen)) return;
      if (known && (total === null || known.AHL + known.DPR === total)) return;
      const request = scope + '|' + total;
      if (caseTypeRequest === request) return;
      caseTypeRequest = request;
      try {
        const res = await fetch(\`\${apiBase}/cbs-cases?view=\${closed ? 'closed&month=' + encodeURIComponent(window._closedMonth) : 'open'}\`);
        const data = await parseJson(res);
        if (!res.ok) throw new Error(data.error || 'Case loading failed');
        if (caseTypeScope() === scope) countCaseTypes(data.rows || []);
      } catch (error) { caseTypeRequest = ''; console.error('AHL / DPR count failed:', error); }
    }
    function markCaseButtons() {
      document.querySelector('#passenger-title').textContent = caseType;
      caseCategoryButtons.forEach((button) => {
        const active = button.dataset.caseGroup === activeCbsGroup && (activeCbsGroup !== 'passenger' || button.dataset.caseType === caseType);
        button.classList.toggle('is-active', active);
        button.setAttribute('aria-selected', String(active));
      });
    }
    window.addEventListener('cbs-data-changed', (event) => { if (!event.modules || event.modules.some((name) => name.startsWith('passenger:'))) { caseTypeRequest = ''; if (activeCbsGroup !== 'passenger') caseTypeCounts = null; } });
    function setCaseCount(group, count) {
      if (group === 'passenger') { void showCaseTypeCounts(); return; }`;
const EDITS = [
  ['    .case-stat-icon img.cbs-art { width:38px; height:38px; }\n</style>', '    .case-stat-icon img.cbs-art { width:38px; height:38px; }' + CSS],
  // Buttons: AHL and DPR replace "Passenger Filed AHL / DPR"; the words crossed out by the owner go.
  [/<button class="case-stat-card is-active"[^>]*data-case-group="passenger">.*<\/button>/, typeButton('AHL') + '\n        ' + typeButton('DPR')],
  ['<span class="case-stat-label">On-hand</span>', ''],
  ['<span class="case-stat-label">Bag Room Unload Bag</span>', '<span class="case-stat-heading"><span class="case-stat-subtitle">Unload Bag</span></span>'],
  ['Passenger Filed <span data-case-title-count="passenger">(0)', '<span id="passenger-title">AHL</span> <span data-case-title-count="passenger">'],
  ['    function setCaseCount(group, count) {', HELPERS],
  [`      caseCategoryButtons.forEach((button) => {
        const active = button.dataset.caseGroup === group;
        button.classList.toggle('is-active', active);
        button.setAttribute('aria-selected', String(active));
      });
`, '      markCaseButtons();\n'],
  ["button.addEventListener('click', () => selectCaseGroup(button.dataset.caseGroup)));", `button.addEventListener('click', () => {
      const type = button.dataset.caseType, loaded = activeCbsGroup === 'passenger';
      if (type) caseType = type;
      // AHL and DPR are one list from the server: switching between them needs no new request.
      if (type && loaded) { markCaseButtons(); renderCases(); } else selectCaseGroup(button.dataset.caseGroup);
    }));`],
  // Newest closed first. A bag tag with several closed records counts by its latest one.
  ['      }).sort((a, b) => Number(Boolean(a.history.find((item) => !item.resolvedAt)))', '      }).sort((a, b) => showClosed ? newestResolved(b) - newestResolved(a) : Number(Boolean(a.history.find((item) => !item.resolvedAt)))'],
  [`      const rows = sortedCaseRows(sourceRows).filter(`, `      const matching = sortedCaseRows(sourceRows).filter(`],
  ["      setCaseCount('passenger', rows.length);\n      const pagination = paginateRows(rows, `${showClosed ? 'closed' : 'open'}-passenger`);", `      const selectedType = caseType, rows = matching.filter((row) => caseTypeOf(row) === selectedType);
      if (showClosed) { const closedAt = new Map(rows.map((row) => [row, closedSortTime(row)])); rows.sort((a, b) => closedAt.get(b) - closedAt.get(a)); }
      const listKey = \`\${showClosed ? 'closed' : 'open'}-\${selectedType}-passenger\`;
      setCaseCount('passenger', rows.length);
      const pagination = paginateRows(rows, listKey);`],
  ['<p class="muted">No matching cases.</p>${baggageHtml}', '<p class="muted">No matching cases.${query && matching.length ? ` ${matching.length} found under ${selectedType === \'AHL\' ? \'DPR\' : \'AHL\'}.` : \'\'}</p>${baggageHtml}'],
  ["${listPaginationHtml(`${showClosed ? 'closed' : 'open'}-passenger`, pagination)}", '${listPaginationHtml(listKey, pagination)}'],
  ["['closed-passenger', 'closed-on-hand',", "['closed-AHL-passenger', 'closed-DPR-passenger', 'closed-on-hand',"],
  ["        // Drive uploads can change while the case rows stay identical.\n", "        if (activeCbsSection !== 'shipment') countCaseTypes(nextRows);\n        // Drive uploads can change while the case rows stay identical.\n"],
];
// The Core pages have LF; every text must be there exactly once.
function apply(text) {
  for (const [from, to] of EDITS) {
    if (text.split(from).length !== 2 || (from instanceof RegExp && from.global)) throw Error('3.1.4 text not found once: ' + String(from).slice(0, 120));
    text = text.replace(from, () => to);
  }
  return text;
}
if (require.main === module) {
  const fs = require('node:fs'), path = require('node:path'), [web, out] = process.argv.slice(2);
  fs.mkdirSync(out, { recursive: true });
  fs.writeFileSync(path.join(out, 'cbs.html'), apply(fs.readFileSync(path.join(web, 'cbs.html'), 'utf8')));
}
module.exports = { EDITS, apply };
