// The Seat Request window of MUFC (since 3.1.7): agents ask in the iPhone app, Flight Control decides here (Requests),
// also by offering another seat that the agent accepts or declines in the app (3.1.9),
// and sets which seats can be asked for (Seat Control). Records keeps them all, like Report > S-REQ. Server: seatRequests.js, /seat-control.
(() => {
  const $ = id => document.getElementById(id), bridge = window.mufcSeats;
  const MONTHS = ['JAN', 'FEB', 'MAR', 'APR', 'MAY', 'JUN', 'JUL', 'AUG', 'SEP', 'OCT', 'NOV', 'DEC'];
  const toISO = text => `20${text.slice(5)}-${String(MONTHS.indexOf(text.slice(2, 5)) + 1).padStart(2, '0')}-${text.slice(0, 2)}`;
  const toDay = iso => iso.slice(8) + MONTHS[iso.slice(5, 7) - 1] + iso.slice(2, 4);
  const clock = iso => new Intl.DateTimeFormat('en-GB', { timeZone: 'America/Los_Angeles', hour: '2-digit', minute: '2-digit' }).format(new Date(iso));
  const TAGS = {
    PAY: ['PAY', '<rect x="2.500" y="5" width="19" height="14" rx="3"/><path d="M2.500 10h19M6.500 15h4"/>'],
    PLATINUM: ['Platinum', '<path d="M7 4h10l4.500 6L12 20.500 2.500 10zM2.500 10h19M12 20.500L8.500 10 12 4l3.500 6z"/>'],
  };
  const ARROW = '<svg width="168" height="58" viewBox="-95 0 290 100" aria-hidden="true"><defs><radialGradient id="ball" cx="32%" cy="22%" r="85%"><stop stop-color="#d7efff"/><stop offset=".21" stop-color="#80c7f9"/><stop offset=".52" stop-color="#3f95ea"/><stop offset="1" stop-color="#1557b4"/></radialGradient><linearGradient id="in"><stop stop-color="#59c8ff" stop-opacity="0"/><stop offset="1" stop-color="#59c8ff"/></linearGradient><linearGradient id="out"><stop stop-color="#59c8ff"/><stop offset="1" stop-color="#59c8ff" stop-opacity="0"/></linearGradient><linearGradient id="shine" x2="0" y2="1"><stop stop-color="#fff" stop-opacity=".55"/><stop offset="1" stop-color="#fff" stop-opacity="0"/></linearGradient></defs><rect x="-95" y="47.500" width="92" height="5" rx="2.500" fill="url(#in)"/><rect x="103" y="47.500" width="92" height="5" rx="2.500" fill="url(#out)"/><circle cx="50" cy="50" r="46" fill="url(#ball)" stroke="#a9e2ff" stroke-width="4"/><path d="M12 44a38 38 0 0 1 76 0c-22-9-54-9-76 0z" fill="url(#shine)"/><path d="M28 50h42M53 32l18 18-18 18" fill="none" stroke="#fff" stroke-width="9" stroke-linecap="round" stroke-linejoin="round"/></svg>';
  // Dragged onto the seats in Seat Control. The broken seat is LAKE's icon; the dark line is the gap beside the red one.
  const MARKS = {
    crew: ['Crew seat', 'CREW'],
    lock: ['Locked', '<svg width="22" height="22" viewBox="0 0 24 24" aria-hidden="true"><path d="M7.500 11V7.500a4.500 4.500 0 0 1 9 0V11" fill="none" stroke="#ffcf33" stroke-width="2.600"/><rect x="4.500" y="10.500" width="15" height="11" rx="2.600" fill="#ffcf33"/><path d="M12 15v3" stroke="#5b4300" stroke-width="2.600" stroke-linecap="round"/></svg>'],
    broken: ['Broken', '<svg width="31" height="27" viewBox="58 20 158 148" aria-hidden="true"><g fill="none" stroke="#e3edff" stroke-linecap="round" stroke-linejoin="round"><path d="M171 38L153 108Q149 125 132 125H98L88 156" stroke-width="20"/><path d="M71 124L76 104Q78 95 88 95H134" stroke-width="14"/><path d="M68 159H161" stroke-width="13"/></g><path d="M104 142L206 27" stroke="#0c2140" stroke-width="27"/><path d="M108 137L201 36" stroke="#ff6464" stroke-width="14"/></svg>'],
  };
  const photos = {}, drafts = new Map();
  let flight, rows = [], map, view = 'requests', selected = '', busy = false, reading, generation = 0, listShown = '', detailShown = '', mapShown = '';

  // Text from the server only ever goes in as text, never as HTML.
  function el(tag, attributes = {}, ...children) {
    const node = document.createElement(tag);
    for (const [name, value] of Object.entries(attributes)) {
      if (name === 'onclick') node.addEventListener('click', value);
      else if (value === true) node.setAttribute(name, '');
      else if (value !== undefined && value !== false) node.setAttribute(name, value);
    }
    node.append(...children.filter(child => child !== undefined && child !== ''));
    return node;
  }
  const photo = uid => /^data:image\/(?:png|jpeg|webp|gif);base64,/.test(photos[uid] || '') ? el('img', { src: photos[uid], alt: '' }) : undefined;
  const portrait = (uid, name) => el('span', { class: 'face', 'aria-hidden': 'true' }, photo(uid) || (name.trim()[0] || '?').toUpperCase());
  const face = row => portrait(row.requestedUid, row.requestedBy);
  const tag = row => {
    if (!TAGS[row.tag]) return '';
    const node = el('span', { class: 'tag ' + row.tag }), [label, path] = TAGS[row.tag];
    node.innerHTML = '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.200" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">' + path + '</svg>' + label;
    return node;
  };
  // pending, offered (waiting for the agent), or an answer that Flight Control has not ticked off yet.
  const stage = row => row.status !== 'pending' ? (row.status === 'approved' ? 'accepted' : 'declined') : row.offerState === 'open' ? 'offered' : 'pending';
  const STAGES = { pending: 'Pending', offered: 'Offered', accepted: 'Accepted', declined: 'Declined' };
  const state = (row, big) => el('span', { class: 'state ' + stage(row) }, big ? STAGES[stage(row)].toUpperCase() : STAGES[stage(row)]);
  const seatName = text => text.trim().toUpperCase().replace(/\s/g, '').replace(/^0+(?=\d)/, '');
  const here = row => flight && row.flight === flight.flightNo && row.date === toISO(flight.flightDate);
  const flightText = row => here(row) ? row.flight : row.flight + ' / ' + toDay(row.date);
  const problem = text => { $('problem').textContent = text || ''; $('problem').hidden = !text; };

  async function call(path, body) {
    const token = await bridge.token().catch(() => ''), headers = { Accept: 'application/json' };
    if (token) headers.Authorization = 'Bearer ' + token;
    if (body) headers['Content-Type'] = 'application/json';
    let response;
    try { response = await fetch(path, { method: body ? 'POST' : 'GET', headers, body: body && JSON.stringify(body), cache: 'no-store', signal: AbortSignal.timeout(20000) }); } catch { throw Error('No connection to the server.'); }
    const data = await response.json().catch(() => ({}));
    if (!response.ok) throw Error(data.error || 'The server did not answer (' + response.status + ').');
    return data;
  }
  // One read at a time. A read that started before a decision or a seat click is thrown away.
  async function load() {
    if (reading || !flight) return;
    const started = generation, asked = flight, mapped = /^MU9?(?:586|578)$/.test(asked.flightNo);
    reading = true;
    try {
      const query = new URLSearchParams({ ...(mapped ? { flight: asked.flightNo, date: toISO(asked.flightDate) } : {}), known: Object.keys(photos).join(',') });
      const data = await call('/seat-control?' + query);
      Object.assign(photos, data.photos);
      if (started === generation && asked === flight) { rows = [...(data.answered || []), ...data.rows]; map = data.map; problem(''); render(); }
    } catch (error) { problem(error.message + ' The list may be out of date.'); } finally { reading = false; if (started !== generation) void load(); }
  }

  function render() {
    $('flight').textContent = flight.flightNo + ' / ' + flight.flightDate;
    $('count').textContent = rows.length; $('count').hidden = !rows.length;
    if (!rows.some(row => row.id === selected)) selected = rows[0]?.id || '';
    for (const id of drafts.keys()) if (!rows.some(row => row.id === id)) drafts.delete(id);
    renderList(); renderDetail(); if (view === 'control') renderMap();
  }
  function renderList() {
    const shown = JSON.stringify([rows, selected, flight, rows.map(row => Boolean(photos[row.requestedUid]))]);
    if (shown === listShown) return;
    listShown = shown;
    const focused = document.activeElement?.dataset?.id;
    $('list').replaceChildren(...rows.map(row => el('button', { type: 'button', 'data-id': row.id, 'aria-current': String(row.id === selected), onclick: () => select(row.id) },
      face(row),
      el('span', {}, el('strong', {}, 'BN ' + row.bn),
        el('span', { class: 'seats', title: row.wish || undefined }, row.from + ' ', el('s', {}, '→'), ' ', stage(row) === 'pending' ? row.to || row.wish : el('span', { class: 'given' }, row.offer)),
        el('small', {}, 'Req ' + clock(row.requestedAt) + (here(row) ? '' : ' · ' + flightText(row)), tag(row))),
      state(row))));
    if (focused) $('list').querySelector(`[data-id="${CSS.escape(focused)}"]`)?.focus();
  }
  function select(id) { selected = id; listShown = ''; renderList(); renderDetail(); }
  // Built once for a request and its offer, so that a read in the background never touches a seat someone is typing.
  function renderDetail() {
    const row = rows.find(item => item.id === selected), shown = row ? [row.id, Boolean(photos[row.requestedUid]), stage(row), row.offerId].join() : 'empty';
    if (shown === detailShown) return;
    detailShown = shown;
    if (!row) { $('detail').replaceChildren(el('p', { class: 'empty' }, el('b', {}, 'No requests waiting'), 'New requests from the app appear here by themselves.')); return; }
    const now = stage(row), arrow = el('span'); arrow.innerHTML = ARROW;
    const wanted = row.to || row.wish, open = now === 'pending';
    const top = el('div', { class: 'top' }, face(row), el('div', {}, el('h2', {}, 'BN ' + row.bn, tag(row)), el('small', {}, flightText(row) + '  |  Requested by ' + row.requestedBy)), state(row, true));
    const move = el('div', { class: 'move' }, el('div', {}, el('small', {}, 'Current seat'), el('b', {}, row.from)), arrow.firstChild, open
      ? el('div', {}, el('small', {}, row.to ? 'Requested seat' : 'Request'), el('b', { class: row.to ? undefined : 'long' }, wanted))
      : el('div', { class: now }, el('small', {}, now === 'accepted' ? 'Approved seat' : 'Offered seat'), el('b', {}, row.offer), el('small', { class: 'asked-for' }, 'Requested ' + wanted)));
    const note = el('p', { class: 'note', id: 'note', role: 'alert' }), button = (kind, label, action) => el('button', { type: 'button', class: kind, onclick: () => void decide(row, action) }, label);
    if (!open) {
      const words = now === 'offered' ? row.offer + ' offered at ' + clock(row.offeredAt) + '. Waiting for ' + row.requestedBy + ' to answer.'
        : row.requestedBy + ' ' + now + ' ' + row.offer + ' at ' + clock(row.answeredAt) + '.' + (now === 'accepted' ? ' Change the seat in eTerm.' : '');
      $('detail').replaceChildren(top, move, el('p', { class: 'answer ' + now }, words), note, el('div', { class: 'act' }, ...(now === 'offered' ? [button('no', '✕  Reject', 'reject'), button('offer', 'Withdraw Offer', 'withdraw')] : [button('seen', 'Done', 'seen')])));
      return;
    }
    const input = el('input', { id: 'seat', maxlength: '4', autocomplete: 'off', placeholder: 'Enter the seat to give', 'aria-describedby': 'note' });
    input.value = drafts.get(row.id) ?? row.to;
    // Approve gives the seat that was asked for; any other seat is offered first (LAKE). A request in words allows both.
    const offer = button('offer', 'Offer', 'offer'), yes = button('yes', '✓  Approve', 'approve');
    const fitButtons = () => {
      const seat = seatName(input.value), other = Boolean(seat) && seat !== row.to;
      offer.textContent = other && /^\d{1,3}[A-Z]$/.test(seat) ? 'Offer ' + seat : 'Offer';
      offer.disabled = busy || !other; yes.disabled = busy || (Boolean(row.to) && other);
    };
    input.addEventListener('input', () => { drafts.set(row.id, input.value); note.textContent = ''; fitButtons(); });
    input.addEventListener('keydown', event => { if (event.key === 'Enter' && !event.isComposing) (yes.disabled ? offer : yes).click(); });
    fitButtons(); $('detail').fitButtons = fitButtons;
    $('detail').replaceChildren(top, move, el('div', { class: 'give' }, el('label', { for: 'seat' }, 'Seat to give'), input), note,
      el('div', { class: 'act' }, button('no', '✕  Reject', 'reject'), offer, yes));
  }
  async function decide(row, action) {
    if (busy) return;
    const giving = action === 'approve' || action === 'offer', seat = giving ? seatName($('seat').value) : '';
    if (giving && !/^\d{1,3}[A-Z]$/.test(seat)) { $('note').textContent = 'Enter the seat to give, such as 61F.'; $('seat').focus(); return; }
    busy = true; generation++;
    for (const button of document.querySelectorAll('.act button')) button.disabled = true;
    try {
      const saved = await call('/seat-control/decide', { id: row.id, action, ...(giving ? { seat } : {}) });
      const at = rows.findIndex(item => item.id === row.id), stays = action === 'offer' || action === 'withdraw';
      if (action === 'offer') drafts.delete(row.id);
      rows = stays ? rows.map(item => item.id === row.id ? saved : item) : rows.filter(item => item.id !== row.id);
      if (!stays && selected === row.id) selected = (rows[at] || rows[at - 1])?.id || '';
      render();
    } catch (error) { if (selected === row.id && $('note')) $('note').textContent = error.message; } finally {
      busy = false; generation++;
      for (const button of document.querySelectorAll('.act button')) button.disabled = false;
      if ($('seat')) $('detail').fitButtons();
      void load();
    }
  }

  function renderMap() {
    const shown = JSON.stringify([map, flight, map?.requested.map(item => Boolean(photos[item.uid]))]);
    if (shown === mapShown) return;
    mapShown = shown;
    for (const button of document.querySelectorAll('[data-all]')) button.disabled = !map;
    $('open-count').textContent = '';
    if (!map) { $('map').replaceChildren(el('p', { class: 'empty' }, 'Seat change is not set up for this flight.')); return; }
    const open = new Set(map.open), asked = new Map(map.requested.map(item => [item.seat, item]));
    $('open-count').textContent = map.open.filter(seat => !asked.has(seat)).length + ' open';
    const marks = map.marks || {};
    const seat = name => {
      const item = asked.get(name), row = item && rows.find(entry => entry.id === item.id), bn = map.given[name];
      const state = item ? (row && stage(row) === 'offered' && row.offer === name ? 'Offered' : 'Requested') + (row ? ' for BN ' + row.bn + ' by ' + row.requestedBy : '') : bn ? 'Given to BN ' + bn : marks[name] ? MARKS[marks[name]][0] : open.has(name) ? 'Open' : 'Closed';
      const button = el('button', { type: 'button', 'data-seat': name, class: item ? 'asked' : marks[name] || (open.has(name) ? 'open' : 'closed'), title: name + ' · ' + state, 'aria-label': name + ', ' + state,
        onclick: () => item ? (show('requests'), select(item.id)) : marks[name] || void change([name], !open.has(name)) }, item && photo(item.uid) || name);
      if (!item && marks[name]) { button.innerHTML = MARKS[marks[name]][1]; button.addEventListener('pointerdown', event => startDrag(event, marks[name], name)); }
      return button;
    };
    const rowButton = ([number, letters]) => {
      // Requested seats wait for a decision, given and marked seats stay closed: a row click leaves them alone.
      const seats = [...letters].map(letter => number + letter).filter(name => !asked.has(name) && !map.given[name] && !marks[name]);
      return el('button', { type: 'button', 'data-row': number, title: 'Open or close row ' + number, onclick: () => !dragged && seats.length && void change(seats, seats.some(name => !open.has(name))) }, String(number));
    };
    const table = (cabin, lines) => {
      const walled = cabin.rows.flatMap((row, index) => index && row[0] - cabin.rows[index - 1][0] > 10 ? [null, row] : [row]);
      return el('div', {}, el('h3', {}, cabin.name), el('table', {}, el('tr', {}, el('th'), ...walled.map(row => row ? el('th', {}, rowButton(row)) : el('th', { class: 'wall' }))),
        ...[...lines].map(letter => letter === ' ' ? el('tr', { class: 'aisle' }, el('td')) : el('tr', {}, el('th', {}, letter), ...walled.map(row => el('td', { class: row ? undefined : 'wall' }, row && row[1].includes(letter) ? seat(row[0] + letter) : ''))))));
    };
    const focused = document.activeElement?.dataset || {}, [first, business, economy] = map.cabins;
    $('map').replaceChildren(el('div', { class: 'front' }, table(first, 'L HD A'), table(business, 'L HD A')), table(economy, 'LKJ HGFD CBA'));
    const again = focused.seat ? `[data-seat="${focused.seat}"]` : focused.row ? `[data-row="${focused.row}"]` : '';
    if (again) $('map').querySelector(again)?.focus();
    fit();
  }
  // The whole cabin in the window: smaller down to 60 %, then it scrolls.
  function fit() {
    const stage = $('stage'), plan = $('map');
    if (view !== 'control' || !plan.firstChild) return;
    plan.style.zoom = 1;
    plan.style.zoom = Math.max(.6, Math.min(1.5, (stage.clientWidth - 2) / plan.offsetWidth, (stage.clientHeight - 2) / plan.offsetHeight));
  }
  // A mark follows the pointer from the bar, or from the seat it is on, and lands on a seat or a row number.
  let drag, dragged = false;
  function startDrag(event, kind, from) {
    if (event.button || drag) return;
    event.preventDefault();
    drag = { kind, from, x: event.clientX, y: event.clientY };
  }
  const dropAt = event => {
    const button = document.elementFromPoint(event.clientX, event.clientY)?.closest?.('#map [data-seat],#map [data-row]');
    if (!button || !map) return [];
    const names = button.dataset.seat ? [button.dataset.seat] : map.cabins.flatMap(cabin => cabin.rows).filter(([number]) => String(number) === button.dataset.row).flatMap(([number, letters]) => [...letters].map(letter => number + letter));
    return names.filter(name => !map.given[name] && !map.requested.some(item => item.seat === name));
  };
  function endDrag() {
    drag?.ghost?.remove(); drag = undefined;
    document.body.classList.remove('dragging');
    for (const node of document.querySelectorAll('.drop')) node.classList.remove('drop');
  }
  addEventListener('pointermove', event => {
    if (!drag) return;
    if (!drag.ghost) {
      if (Math.hypot(event.clientX - drag.x, event.clientY - drag.y) < 5) return;
      drag.ghost = el('b', { class: 'mark drag ' + drag.kind }); drag.ghost.innerHTML = MARKS[drag.kind][1];
      document.body.append(drag.ghost); document.body.classList.add('dragging');
    }
    drag.ghost.style.left = event.clientX + 'px'; drag.ghost.style.top = event.clientY + 'px';
    for (const node of document.querySelectorAll('.drop')) node.classList.remove('drop');
    for (const name of dropAt(event)) $('map').querySelector(`[data-seat="${name}"]`).classList.add('drop');
  });
  addEventListener('pointerup', event => {
    if (!drag) return;
    const { kind, from, ghost } = drag, seats = ghost ? dropAt(event) : [];
    endDrag();
    if (!ghost || from && seats.includes(from) && seats.length === 1) return;
    dragged = true; setTimeout(() => { dragged = false; }); // no click on what lies under the pointer
    if (from && !seats.includes(from) && map?.marks?.[from]) void setMark([from], '');
    if (seats.length) void setMark(seats, kind);
  });
  addEventListener('pointercancel', endDrag);
  addEventListener('blur', endDrag);
  addEventListener('keydown', event => { if (event.key === 'Escape') endDrag(); });
  $('marks').append('Drag to a seat', ...Object.entries(MARKS).map(([kind, [label, picture]]) => {
    const sample = el('b', { class: 'mark ' + kind }); sample.innerHTML = picture;
    const chip = el('div', { 'data-mark': kind, title: 'Drag onto a seat or a row number' }, sample, label);
    chip.addEventListener('pointerdown', event => startDrag(event, kind));
    return chip;
  }));
  function setMark(seats, kind) {
    const marks = { ...map.marks };
    for (const seat of seats) if (kind) marks[seat] = kind; else delete marks[seat];
    map = { ...map, marks, open: map.open.filter(seat => !seats.includes(seat)) }; renderMap();
    return save({ seats, mark: kind }, flight);
  }
  let queue = Promise.resolve();
  // Clicks show at once and are saved one after the other.
  function change(seats, open) {
    const target = flight, set = new Set(map.open);
    for (const seat of seats) open ? set.add(seat) : set.delete(seat);
    map = { ...map, open: [...set] }; renderMap();
    return save({ seats, open }, target);
  }
  function save(body, target) {
    const mine = ++generation;
    queue = queue.then(async () => {
      try {
        const answer = await call('/seat-control/seats', { flight: target.flightNo, date: toISO(target.flightDate), ...body });
        if (mine === generation && target === flight) { map = answer; renderMap(); }
      } catch (error) { if (mine === generation) { await load(); } problem('Not saved: ' + error.message); }
    });
    return queue;
  }

  // Records: every request of the chosen days, newest first.
  const KINDS = [['all', 'All'], ['approved', 'Approved'], ['rejected', 'Rejected'], ['pending', 'Pending'], ['cancelled', 'Cancelled']];
  const kindOf = row => ['changed', 'declined'].includes(row.status) ? 'cancelled' : row.status; // the agent closed it: another seat, or no to an offer
  const moment = iso => new Intl.DateTimeFormat('en-US', { timeZone: 'America/Los_Angeles', month: 'short', day: 'numeric' }).format(new Date(iso)) + ', ' + clock(iso);
  let records, kind = 'all', recordsShown = '', recordsRead = 0;
  async function loadRecords() {
    const from = $('from').value, to = $('to').value, mine = ++recordsRead;
    if (!from || !to) return;
    if (from > to) { records = []; recordsShown = ''; renderRecords('The first day is after the last day.'); return; }
    try {
      const data = await call('/seat-request-report?' + new URLSearchParams({ from, to, known: Object.keys(photos).join(',') }));
      Object.assign(photos, data.photos);
      if (mine === recordsRead) { records = data.rows; problem(''); renderRecords(); }
    } catch (error) { if (mine === recordsRead) problem(error.message + ' The records may be out of date.'); }
  }
  function renderRecords(message) {
    if (!records) return;
    const shown = JSON.stringify([records, kind, $('find').value, message]);
    if (shown === recordsShown) return;
    recordsShown = shown;
    const words = $('find').value.trim().toLowerCase(), found = records.filter(row => !words || [row.bn, 'bn ' + row.bn, row.from, row.to, row.wish, row.seat, row.offer || '', row.requestedBy, row.offeredBy || '', row.closedBy].some(value => value.toLowerCase().includes(words)));
    const focused = document.activeElement?.dataset?.kind;
    $('kinds').replaceChildren(...KINDS.map(([key, label]) => el('button', { type: 'button', 'data-kind': key, 'aria-pressed': String(key === kind), onclick: () => { kind = key; renderRecords(); } }, label + ' ', el('b', {}, String(found.filter(row => key === 'all' || kindOf(row) === key).length)))));
    if (focused) $('kinds').querySelector(`[data-kind="${focused}"]`)?.focus();
    const lines = found.filter(row => kind === 'all' || kindOf(row) === kind);
    if (!lines.length) { $('sheet').replaceChildren(el('p', { class: 'empty' }, message || 'No seat requests found for these days.')); return; }
    const who = (uid, name, time) => el('td', {}, name ? el('span', { class: 'who' }, portrait(uid, name), el('span', { title: name }, name, el('small', {}, moment(time)))) : '–');
    $('sheet').replaceChildren(el('table', {}, el('thead', {}, el('tr', {}, ...['Flight', 'BN', 'Current', 'Requested', 'Offered', 'Approved', 'Status', 'Requested by', 'Decided by'].map(name => el('th', { scope: 'col' }, name)))),
      el('tbody', {}, ...lines.map(row => el('tr', { 'data-record': row.id }, el('td', {}, row.flight + ' / ' + toDay(row.date)), el('td', {}, el('strong', {}, row.bn), tag(row)), el('td', {}, row.from), el('td', { class: 'wish' }, row.to || row.wish), el('td', {}, row.offer ? el('span', { class: 'offered', title: 'Offered by ' + row.offeredBy }, el('strong', {}, row.offer), ' ' + (row.offerState === 'open' ? 'waiting' : row.offerState), el('small', {}, row.offeredBy + ', ' + moment(row.offeredAt))) : '–'), el('td', {}, el('strong', {}, row.seat || '–')),
        el('td', {}, el('span', { class: 'kind ' + row.status }, row.status[0].toUpperCase() + row.status.slice(1))), who(row.requestedUid, row.requestedBy, row.requestedAt), who(row.closedUid, row.closedBy, row.closedAt || row.requestedAt))))));
  }
  for (const id of ['from', 'to']) $(id).addEventListener('change', () => void loadRecords());
  $('find').addEventListener('input', () => renderRecords());

  function show(next) {
    if (next === view) return;
    view = next;
    for (const button of document.querySelectorAll('[data-view]')) button.setAttribute('aria-selected', String(button.dataset.view === next));
    $('requests').hidden = next !== 'requests'; $('control').hidden = next !== 'control';
    if (next === 'control') { renderMap(); fit(); }
    $('records').hidden = next !== 'records';
    if (next === 'records') void loadRecords();
    void bridge.view(next).catch(() => {});
  }
  for (const button of document.querySelectorAll('[data-view]')) button.addEventListener('click', () => show(button.dataset.view));
  for (const button of document.querySelectorAll('[data-all]')) button.addEventListener('click', () => void save({ action: button.dataset.all }, flight));
  addEventListener('resize', fit);
  const choose = next => { if (!next) return; if (next.flightDate !== flight?.flightDate) $('from').value = $('to').value = toISO(next.flightDate); flight = next; map = undefined; generation++; render(); void load(); if (next.view === view) { if (view === 'records') void loadRecords(); } else show(next.view || 'requests'); };
  bridge.onFlight(choose);
  void bridge.flight().then(choose).catch(error => problem(error.message));
  const refresh = () => { void load(); if (view === 'records') void loadRecords(); };
  setInterval(refresh, 5000);
  addEventListener('focus', refresh);
})();
