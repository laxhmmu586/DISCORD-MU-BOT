// MUFC 3.0.0 timeline: bottom row of glass cards on one rail, MEAL ORDER / INF TKT / TKT
// above it. Bottom cards span two sub-columns so a top card can sit over a card or between two.
(() => {
  const rail = document.querySelector('.timeline');
  if (!rail) return;
  rail.classList.add('a1-timeline');
  const line = document.createElement('div');
  line.className = 'a1-rail';
  line.setAttribute('aria-hidden', 'true');
  rail.prepend(line);
  const nodes = [...rail.querySelectorAll('.node')];
  for (const node of nodes) {
    if (!node.querySelector('.a1-dot')) node.insertAdjacentHTML('beforeend', '<span class="a1-dot" aria-hidden="true"></span>');
  }
  // Where each top card sits, as in the supplied A1 design.
  const anchors = { MEAL_ORDER: { over: 'GD_CHECK' }, INF_TKT: { between: ['FSC', 'NEXTDAY_INFO'] }, TKT: { over: 'NET' } };
  let frame = 0;
  function layout() {
    frame = 0;
    const visible = nodes.filter(node => !node.hidden);
    const bottom = visible.filter(node => node.dataset.timelineSide !== 'top');
    const top = visible.filter(node => node.dataset.timelineSide === 'top');
    const sub = Math.max(2, bottom.length * 2);
    rail.style.setProperty('--a1-sub', String(sub));
    bottom.forEach((node, index) => node.style.setProperty('--a1-col', `${index * 2 + 1} / span 2`));
    const used = new Set();
    for (const node of top) {
      const anchor = anchors[node.dataset.key] || {};
      const at = key => bottom.findIndex(item => item.dataset.key === key);
      let start;
      if (anchor.over && at(anchor.over) >= 0) start = at(anchor.over) * 2 + 1;
      else if (anchor.between && at(anchor.between[0]) >= 0) start = at(anchor.between[0]) * 2 + 2;
      else {
        // Unknown top card: between the bottom cards it sits between in the page.
        const before = bottom.filter(item => item.compareDocumentPosition(node) & Node.DOCUMENT_POSITION_FOLLOWING).length;
        start = Math.max(1, before * 2);
      }
      start = Math.min(Math.max(1, start), sub - 1);
      while ([start, start + 1].some(column => used.has(column)) && start < sub - 1) start += 1;
      used.add(start); used.add(start + 1);
      node.style.setProperty('--a1-col', `${start} / span 2`);
    }
  }
  // Centre the row when it fits the window; otherwise start at the left edge so it can be dragged.
  function centre() {
    const bottom = nodes.filter(node => !node.hidden && node.dataset.timelineSide !== 'top');
    if (!bottom.length) return;
    const first = bottom[0], last = bottom[bottom.length - 1];
    const width = last.offsetLeft + last.offsetWidth - first.offsetLeft;
    const inset = Math.max(24, Math.floor((rail.clientWidth - width) / 2));
    if (rail.style.getPropertyValue('--a1-inset') !== inset + 'px') rail.style.setProperty('--a1-inset', inset + 'px');
    // Stems from each card to the rail, measured so they meet at any window size.
    const lineBox = line.getBoundingClientRect();
    const railY = lineBox.top + lineBox.height / 2;
    for (const node of nodes) {
      if (node.hidden || node.matches(':hover')) continue;
      const top = node.dataset.timelineSide === 'top';
      const box = node.getBoundingClientRect();
      const stem = Math.max(8, Math.round(top ? railY - box.bottom : box.top - railY));
      if (node.style.getPropertyValue('--a1-stem') !== stem + 'px') node.style.setProperty('--a1-stem', stem + 'px');
    }
  }
  const schedule = () => { if (!frame) frame = requestAnimationFrame(() => { layout(); centre(); }); };
  new ResizeObserver(schedule).observe(rail);
  new MutationObserver(schedule).observe(rail, { subtree: true, attributes: true, attributeFilter: ['hidden', 'data-timeline-side'] });
  layout();
  centre();
})();

// 3.0.0 icon set, drawn like the iOS app's Flights tiles: 24 x 24, white 2px lines, round caps and joins.
(() => {
  const doc = 'M6 3h9l4 4v14H6z M15 3v4h4';
  const ticket = 'M3 7h18v3a2 2 0 0 0 0 4v3H3v-3a2 2 0 0 0 0-4z';
  const bag = 'M5 9a2 2 0 0 1 2-2h10a2 2 0 0 1 2 2v9a2 2 0 0 1-2 2H7a2 2 0 0 1-2-2z M9 7V3h6v4 M9 10v7 M15 10v7 M8 20v2 M16 20v2';
  const person = 'M12 4a3 3 0 1 1 0 6 3 3 0 0 1 0-6z M6 21v-2a6 6 0 0 1 12 0v2';
  const ICONS = {
    CREW_APIS: 'M12 6.5a3 3 0 1 1 0 6 3 3 0 0 1 0-6z M6 21v-1.5a6 6 0 0 1 12 0V21 M7.5 5 12 2.8 16.5 5 M8.5 6.5h7',
    GD_CHECK: doc + ' M9 14l2 2 4-4.5',
    MEAL_ORDER: 'M6 3v6a2.5 2.5 0 0 0 5 0V3 M8.5 3v18 M17 21V3c-2 1.6-3 4.3-3 8 0 1.3.9 2 3 2',
    FSC: 'M4 8h15 M15 4l4 4-4 4 M20 16H5 M9 12l-4 4 4 4',
    INF_TKT: ticket + ' M12 9.2a1.6 1.6 0 1 1 0 3.2 1.6 1.6 0 0 1 0-3.2z M9.6 15.6a2.4 2.4 0 0 1 4.8 0',
    NEXTDAY_INFO: 'M4 7a2 2 0 0 1 2-2h12a2 2 0 0 1 2 2v12a2 2 0 0 1-2 2H6a2 2 0 0 1-2-2z M4 10h16 M8 3v4 M16 3v4 M9 15.5h6 M13 13.5l2 2-2 2',
    TKT: ticket + ' M9 12l2 2 4-4.5',
    NET: 'M12 3a9 9 0 1 1 0 18 9 9 0 0 1 0-18z M12 3c-2.6 2.5-3.8 5.5-3.8 9s1.2 6.5 3.8 9 M12 3c2.6 2.5 3.8 5.5 3.8 9s-1.2 6.5-3.8 9 M3 12h18',
    MISSING_BAG: bag,
    DUP_BAG: 'M3 10a2 2 0 0 1 2-2h7a2 2 0 0 1 2 2v8a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2z M6 8V5h4v3 M14 9h3a2 2 0 0 1 2 2v7a2 2 0 0 1-2 2h-3 M15 8V5h3v4',
    CHD: 'M12 6a2.5 2.5 0 1 1 0 5 2.5 2.5 0 0 1 0-5z M8 21v-3.5a4 4 0 0 1 8 0V21 M18.5 3.5a2 2 0 1 1 0 4 2 2 0 0 1 0-4z M18.5 7.5V12',
    DUP_NAME: 'M9 5a3 3 0 1 1 0 6 3 3 0 0 1 0-6z M3 20v-1.5a6 6 0 0 1 12 0V20 M15.5 5.2a3 3 0 0 1 0 5.6 M18 13.6a6 6 0 0 1 3 4.9V20',
    GOV: 'M12 3l7 3v5c0 4.6-3 8-7 10-4-2-7-5.4-7-10V6z M9 12l2 2 4-4.5',
    WEBEDI: 'M5 6a1.5 1.5 0 0 1 1.5-1.5h11A1.5 1.5 0 0 1 19 6v10H5z M2.5 19.5h19 M10 16.5v3 M14 16.5v3',
    NBRD: 'M5 5a2 2 0 0 1 2-2h10a2 2 0 0 1 2 2v14a2 2 0 0 1-2 2H7a2 2 0 0 1-2-2z M9 8h6 M9 12h6 M9 16h3.5',
    CCL: 'M5 3h9l3 3v4 M17 18v3H5V3 M8 9h5 M8 13h4 M12 16h9 M18 13l3 3-3 3',
    CC: 'M5 3h9v18H5z M11 12h.01 M21 12h-5 M18.5 9 16 12l2.5 3',
    INITIAL_FLIGHT: 'M3 12l7-2V4l2-2 2 2v6l7 2v2l-7-1v5l2 2H8l2-2v-5l-7 1z',
    BDT_CHG: 'M20 12a8 8 0 1 1-2.3-5.7 M20 3.5v4h-4 M12 8v4.5l3 1.8',
    WARNING: 'M12 3.5 21.5 20h-19z M12 10v4.5 M12 17.5h.01',
    TELEX: 'M7 3h10a2 2 0 0 1 2 2v16H5V5a2 2 0 0 1 2-2z M9 8h6 M9 12h6 M9 16l1.5 1.5L14 14'
  };
  const svg = d => `<svg class="a1-icon" viewBox="0 0 24 24" aria-hidden="true"><path d="${d}"/></svg>`;
  for (const node of document.querySelectorAll('.timeline .node[data-key]')) {
    const d = ICONS[node.dataset.key]; const box = node.querySelector('.node-icon');
    if (d && box) box.innerHTML = svg(d);
  }
  const warn = document.querySelector('#warning-action .detail-action-icon');
  if (warn) warn.innerHTML = svg(ICONS.WARNING);
  const telex = document.querySelector('.flight-telex svg');
  if (telex) telex.outerHTML = svg(ICONS.TELEX);
})();
