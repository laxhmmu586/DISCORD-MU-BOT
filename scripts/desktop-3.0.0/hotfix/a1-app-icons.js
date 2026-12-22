// Timeline icons that look like the iOS app's Flight Control tiles (owner's wish, 2026-12-22).
// Drawn for MUFC: the app itself uses Apple's SF Symbols, which may not be used on Windows.
(() => {
  const NS = 'viewBox="0 0 24 24" aria-hidden="true"';
  // s: line, f: filled, b: thick line (figures and cutlery). A badge sits in a corner cut out of the icon.
  const s = (d) => `<path d="${d}"/>`;
  const f = (d) => `<path class="f" d="${d}"/>`;
  const b = (d, width = 2.2) => `<path class="b" style="stroke-width:${width}px!important" d="${d}"/>`;
  const dot = (x, y, r) => `<circle class="f" cx="${x}" cy="${y}" r="${r}"/>`;
  const badge = (key, x, y, icon, mark) =>
    `<mask id="mi-${key}" maskUnits="userSpaceOnUse" x="0" y="0" width="24" height="24"><rect class="on" width="24" height="24"/><circle class="off" cx="${x}" cy="${y}" r="5.9"/></mask>`
    + `<g mask="url(#mi-${key})">${icon}</g><circle cx="${x}" cy="${y}" r="4.3"/>${mark}`;
  const doc = 'M14 2.8H7.3A1.8 1.8 0 0 0 5.5 4.6v14.8a1.8 1.8 0 0 0 1.8 1.8h9.4a1.8 1.8 0 0 0 1.8-1.8V7.3z M13.8 3v4.7h4.6';
  const ticket = s('M4.5 5.5h15a2 2 0 0 0 2.2 2.2v8.6a2 2 0 0 0-2.2 2.2h-15a2 2 0 0 0-2.2-2.2V7.7a2 2 0 0 0 2.2-2.2z') + s('M8 8.8h8v6.4H8z')
    + f('M5 9h1.5v1.5H5z M5 11.25h1.5v1.5H5z M5 13.5h1.5V15H5z M17.5 9H19v1.5h-1.5z M17.5 11.25H19v1.5h-1.5z M17.5 13.5H19V15h-1.5z');
  const ICONS = {
    CREW_APIS: badge('crew', 6, 17.2, s('M13.5 2.8a8.7 8.7 0 1 1 0 17.4 8.7 8.7 0 0 1 0-17.4z') + dot(13.5, 9, 3.1) + f('M7.6 17.3c1-2.7 3.2-4 5.9-4s4.9 1.3 5.9 4a8.7 8.7 0 0 1-11.8 0z'), s('m4.2 17.4 1.3 1.3 2.4-2.9')),
    GD_CHECK: s(doc) + s('M8.8 12.5h6.4 M8.8 16.2h6.4'),
    MEAL_ORDER: b('M8 11.5v9', 2.4) + b('M4.7 3.2v5.3a3.3 3.3 0 0 0 6.6 0V3.2 M8 3.2V11', 1.7) + f('M18.8 2.6v17.9a1.25 1.25 0 0 1-2.5 0v-6h-1.5c-.5 0-.8-.3-.8-.9.1-5.2 1.7-9.3 4-11.3.4-.3.8-.1.8.3z'),
    FSC: s('M21 7.5H3.5 M8 3 3.5 7.5 8 12 M3 16.5h17.5 M16 12l4.5 4.5L16 21'),
    INF_TKT: ticket,
    TKT: ticket,
    NEXTDAY_INFO: badge('next', 18, 17.2, s('M4.5 3.6h14a2 2 0 0 1 2 2v12a2 2 0 0 1-2 2h-14a2 2 0 0 1-2-2v-12a2 2 0 0 1 2-2z') + f('M2.5 8.6v-3a2 2 0 0 1 2-2h14a2 2 0 0 1 2 2v3z')
      + [[9.5, 11.5], [13, 11.5], [16.5, 11.5], [6, 14], [9.5, 14], [13, 14], [6, 16.6], [9.5, 16.6]].map(([x, y]) => dot(x, y, 0.95)).join(''), s('M18 15.2v4 M16 17.2h4')),
    NET: s('M12 2.8a9.2 9.2 0 1 1 0 18.4 9.2 9.2 0 0 1 0-18.4z M12 2.8c-5.3 4.7-5.3 13.7 0 18.4 M12 2.8c5.3 4.7 5.3 13.7 0 18.4 M12 2.8v18.4 M2.8 12h18.4 M4.6 7h14.8 M4.6 17h14.8'),
    MISSING_BAG: s('M4.5 7h15a2 2 0 0 1 2 2v9a2 2 0 0 1-2 2h-15a2 2 0 0 1-2-2V9a2 2 0 0 1 2-2z M8.5 7V5.5A1.7 1.7 0 0 1 10.2 3.8h3.6a1.7 1.7 0 0 1 1.7 1.7V7 M7 7v13 M17 7v13'),
    CHD: dot(9.5, 3.5, 1.9) + b('M9.3 8v5.5', 3.6) + b('M9.3 13.5 7 20.8 M9.8 13.5l2 3.3.700 4', 2.1) + b('M8.6 7.5 5.3 9.6l-.8 3.2 M10.3 7.7l2.2 3.2 3 1.7', 1.7)
      + dot(18.2, 10.9, 1.4) + b('M18.2 14.3v2.6', 2.7) + b('M17.8 17l-1.2 4 M18.6 17l1.2 4', 1.6) + b('M17.6 13.9l-2.1-1.3 M19 13.9l1.8 2', 1.3),
    GOV: s('M12 2.8c2.3 1.5 4.7 2.3 7.3 2.6v5.8c0 4.8-2.8 8-7.3 10-4.5-2-7.3-5.2-7.3-10V5.4c2.6-.3 5-1.1 7.3-2.6z') + s('m8.8 11.8 2.4 2.5 4-5'),
    WEBEDI: '<path class="t" d="M4.5 6.5A1.5 1.5 0 0 1 6 5h12a1.5 1.5 0 0 1 1.5 1.5v10h-15z"/>' + s('M4.5 6.5A1.5 1.5 0 0 1 6 5h12a1.5 1.5 0 0 1 1.5 1.5v10h-15z') + b('M2.3 18.2h19.4', 1.9),
    NBRD: s('M4.3 4.8h15.4a2 2 0 0 1 2 2v10.4a2 2 0 0 1-2 2H4.3a2 2 0 0 1-2-2V6.8a2 2 0 0 1 2-2z M14.3 9.3h4 M14.3 12h4 M14.3 14.7h4') + dot(8.7, 9.9, 1.9) + f('M5 15.5c.3-2 1.7-3 3.7-3s3.4 1 3.7 3z'),
    DUP_BAG: s('M10 8.5h9.2a2 2 0 0 1 2 2v8.7a2 2 0 0 1-2 2H10a2 2 0 0 1-2-2v-8.7a2 2 0 0 1 2-2z M5.3 15.7h-.5a2 2 0 0 1-2-2V4.8a2 2 0 0 1 2-2h8.9a2 2 0 0 1 2 2v.7'),
    DUP_NAME: s('M8.5 4.6a3.2 3.2 0 1 1 0 6.4 3.2 3.2 0 0 1 0-6.4z M2.3 18.8c0-3.2 2.7-5.2 6.2-5.2s6.2 2 6.2 5.2z M16.6 6a2.6 2.6 0 1 1 0 5.2 2.6 2.6 0 0 1 0-5.2z M17.6 18.8h4.1c0-2.9-2-4.7-5.1-4.7-.6 0-1.1.1-1.6.2'),
    WCH: dot(9.8, 3.6, 1.9) + b('M9.8 8v6.3h5.4l2.5 5.2h2', 2.1) + b('M10 10.4h4.6', 1.8) + s('M7 11.7a5.1 5.1 0 1 0 7.2 6.7'),
    CCL: badge('ccl', 6.5, 17.2, s(doc), s('M6.5 19.3v-4 M4.9 16.7l1.6-1.6 1.6 1.6')),
    CC: s('M5.5 20.8V4.3a1.5 1.5 0 0 1 1.5-1.5h10a1.5 1.5 0 0 1 1.5 1.5v16.5 M3.5 20.9h17') + '<path class="f" fill-rule="evenodd" d="M7.9 5.2h8.2v14.2H7.9z M13.3 11v2.9h1.3V11z"/>',
    INITIAL_FLIGHT: f('M21.8 12c0-1-1.5-1.7-3.2-1.7h-4.3L9.6 3.6c-.2-.3-.4-.4-.8-.4H7.7c-.3 0-.5.3-.4.6l2.2 6.5H5.8L4.2 8.2c-.2-.2-.4-.3-.7-.3h-.8c-.3 0-.5.2-.4.5l1 3.6-1 3.6c-.1.3.1.5.4.5h.8c.3 0 .5-.1.7-.3l1.6-2.1h3.7l-2.2 6.5c-.1.3.1.6.4.6h1.1c.4 0 .6-.1.8-.4l4.7-6.7h4.3c1.7 0 3.2-.7 3.2-1.7z'),
    BDT_CHG: s('M4.9 9.3A8.3 8.3 0 1 1 4.5 13.5 M12.7 7.4v5l3.2 2') + f('M1.7 9h6.5l-3.2 4.4z'),
  };
  const css = document.createElement('style');
  css.textContent = `
.timeline.a1-timeline .node.node .node-icon svg.app-icon{fill:none!important;stroke:#fff!important;stroke-width:1.55!important;stroke-linecap:round;stroke-linejoin:round;filter:drop-shadow(0 0 5px #c1d0ed55)!important}
svg.app-icon .f{fill:#fff!important;stroke:none!important}
svg.app-icon .t{fill:#ffffff59!important;stroke:none!important}
svg.app-icon .on{fill:#fff!important;stroke:none!important}
svg.app-icon .off{fill:#000!important;stroke:none!important}`;
  document.head.append(css);
  // desktop-a1.js draws its own icons, and a card that was "Web Only" gets its first icon back: draw over both.
  for (const node of document.querySelectorAll('.timeline .node[data-key]')) {
    const box = node.querySelector('.node-icon'), icon = ICONS[node.dataset.key];
    if (!box || !icon) continue;
    const draw = () => { if (!node.dataset.webOnly && !box.querySelector('.app-icon')) box.innerHTML = `<svg class="app-icon" ${NS}>${icon}</svg>`; };
    new MutationObserver(draw).observe(box, { childList: true });
    draw();
  }
})();
