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
  }
  const schedule = () => { if (!frame) frame = requestAnimationFrame(() => { layout(); centre(); }); };
  new ResizeObserver(schedule).observe(rail);
  new MutationObserver(schedule).observe(rail, { subtree: true, attributes: true, attributeFilter: ['hidden', 'data-timeline-side'] });
  layout();
  centre();
})();
