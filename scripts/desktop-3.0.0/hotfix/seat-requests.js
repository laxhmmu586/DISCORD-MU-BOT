// The Seat Request window of MUFC (since 3.1.7): agents ask in the iPhone app, Flight Control decides here (Requests),
// also by offering another seat that the agent accepts or declines in the app (3.1.9),
// and sets which seats can be asked for (Seat Control), with the newest eTerm seat map (SE) of the local logs on top. Records keeps them all, like Report > S-REQ. Server: seatRequests.js, /seat-control.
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
  const ARROW = '<svg width="124" height="40" viewBox="0 0 124 40" fill="none" stroke="#62e6ff" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M44 20h34M64 6l14 14-14 14" stroke-width="5"/><path d="M4 20h26M94 20h26" stroke-width="1.500" opacity=".55"/></svg>';
  // Dragged onto the seats in Seat Control. The broken seat is LAKE's icon; the dark line is the gap beside the red one.
  const MARKS = {
    crew: ['Crew seat', 'CREW'],
    lock: ['Locked', '<svg width="22" height="22" viewBox="0 0 24 24" aria-hidden="true"><path d="M7.500 11V7.500a4.500 4.500 0 0 1 9 0V11" fill="none" stroke="#ffcf33" stroke-width="2.600"/><rect x="4.500" y="10.500" width="15" height="11" rx="2.600" fill="#ffcf33"/><path d="M12 15v3" stroke="#5b4300" stroke-width="2.600" stroke-linecap="round"/></svg>'],
    broken: ['Broken', '<svg width="31" height="27" viewBox="58 20 158 148" aria-hidden="true"><g fill="none" stroke="#e3edff" stroke-linecap="round" stroke-linejoin="round"><path d="M171 38L153 108Q149 125 132 125H98L88 156" stroke-width="20"/><path d="M71 124L76 104Q78 95 88 95H134" stroke-width="14"/><path d="M68 159H161" stroke-width="13"/></g><path d="M104 142L206 27" stroke="#0c2140" stroke-width="27"/><path d="M108 137L201 36" stroke="#ff6464" stroke-width="14"/></svg>'],
    blocked: ['No request', '<svg width="22" height="22" viewBox="0 0 24 24" aria-hidden="true"><path d="M5 5l14 14M19 5L5 19" stroke="#ff4d5e" stroke-width="4.600" stroke-linecap="round"/></svg>'],
  };
  // The state of a seat in eTerm (Core: src/seat-map.js). Only a seat that can be requested is bright (LAKE).
  const PERSON = '<svg class="person" width="22" height="22" viewBox="0 0 24 24" fill="currentColor" aria-hidden="true"><circle cx="12" cy="7.500" r="4.500"/><path d="M3.500 21.500c0-5 3.800-8 8.500-8s8.500 3 8.500 8z"/></svg>';
  const TERMINAL = { checked: ['Already checked in', PERSON], assigned: ['Pre-assigned', 'V'], locked: ['Locked', MARKS.lock[1]], free: ['Open', ''] };
  const photos = {}, drafts = new Map();
  let flight, rows = [], map, terminal, terminalNote = '', view = 'requests', selected = '', busy = false, reading, generation = 0, listShown = '', detailShown = '', mapShown = '';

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
  // Flight Control offered another seat and waits for the agent. An answered offer leaves the list; Records has it.
  const offered = row => row.offerState === 'open';
  const seatName = text => text.trim().toUpperCase().replace(/\s/g, '').replace(/^0+(?=\d)/, '').replace(/[A-Z]+$/, letters => [...new Set(letters)].sort().join(''));
  // "31DFGH" is four seats in one request (LAKE); the letters are sorted like on the server.
  const GROUP = /^(\d{1,3})([A-Z]{1,12})$/, inGroup = (group, name) => { const [, row, letters] = GROUP.exec(group || '') || []; return Boolean(row) && name.slice(0, -1) === row && letters.includes(name.slice(-1)); };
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
      if (started === generation && asked === flight) { rows = data.rows; map = data.map; problem(''); render(); }
    } catch (error) { problem(error.message + ' The list may be out of date.'); } finally { reading = false; if (started !== generation) void load(); }
  }

  let terminalRead = false;
  async function loadTerminal() {
    if (terminalRead || !flight) return;
    const asked = flight;
    terminalRead = true;
    try {
      const data = await call('/desktop-seat-map?' + new URLSearchParams({ flightNo: asked.flightNo, flightDate: asked.flightDate }));
      if (asked === flight) { terminal = data.map; terminalNote = data.map ? '' : 'No SE seat map of this flight in the log yet.'; }
    } catch (error) { if (asked === flight) { terminal = undefined; terminalNote = error.message; } } finally { terminalRead = false; }
    if (asked !== flight) void loadTerminal(); else if (view === 'control') renderMap();
  }

  function render() {
    $('flight').textContent = flight.flightNo + ' / ' + flight.flightDate;
    $('count').textContent = rows.length; $('count').hidden = !rows.length;
    if (!rows.some(row => row.id === selected)) selected = rows[0]?.id || '';
    for (const id of drafts.keys()) if (!rows.some(row => row.id === id)) drafts.delete(id);
    renderList(); renderDetail(); if (view === 'control') renderMap();
  }
  function renderList() {
    const shown = JSON.stringify([rows, selected, flight]);
    if (shown === listShown) return;
    listShown = shown;
    const focused = document.activeElement?.dataset?.id;
    $('list').replaceChildren(...rows.map(row => el('button', { type: 'button', 'data-id': row.id, 'aria-current': String(row.id === selected), onclick: () => select(row.id) },
      el('span', {}, el('strong', {}, 'BN ' + row.bn),
        el('span', { class: 'seats', title: row.wish || undefined }, row.from + ' ', el('s', {}, '→'), ' ', offered(row) ? el('span', { class: 'given' }, row.offer) : row.to || row.wish),
        el('small', {}, 'Submitted ' + clock(row.requestedAt) + (here(row) ? '' : ' · ' + flightText(row)))),
      el('span', { class: 'pills' }, offered(row) ? el('span', { class: 'state offered' }, 'Offered') : '', tag(row)))));
    if (focused) $('list').querySelector(`[data-id="${CSS.escape(focused)}"]`)?.focus();
  }
  function select(id) { selected = id; listShown = ''; renderList(); renderDetail(); }
  // Built once for a request and its offer, so that a read in the background never touches a seat someone is typing.
  function renderDetail() {
    const row = rows.find(item => item.id === selected), shown = row ? [row.id, Boolean(photos[row.requestedUid]), offered(row), row.offerId].join() : 'empty';
    if (shown === detailShown) return;
    detailShown = shown;
    if (!row) { $('detail').replaceChildren(el('p', { class: 'empty' }, el('b', {}, 'No requests waiting'), 'New requests from the app appear here by themselves.')); return; }
    const arrow = el('span'); arrow.innerHTML = ARROW;
    const wanted = row.to || row.wish, open = !offered(row);
    const top = el('div', { class: 'top' }, el('div', {}, el('h2', {}, 'BN ' + row.bn, tag(row)), el('small', {}, flightText(row))),
      el('div', { class: 'by', title: 'Requested by ' + row.requestedBy }, face(row), el('b', {}, row.requestedBy)));
    const move = el('div', { class: 'move' }, el('div', { class: 'box' }, el('small', {}, 'Current seat'), el('b', {}, row.from)), arrow.firstChild, open
      ? el('div', { class: 'box' }, el('small', {}, row.to ? 'Requested seat' + (row.to.length > 3 ? 's' : '') : 'Request'), el('b', { class: !row.to ? 'long' : row.to.length > 4 ? 'group' : undefined }, wanted))
      : el('div', { class: 'box offered' }, el('small', {}, 'Offered seat' + (row.offer.length > 3 ? 's' : '')), el('b', { class: row.offer.length > 4 ? 'group' : undefined }, row.offer), el('small', { class: 'asked-for' }, 'Requested ' + wanted)));
    const note = el('p', { class: 'note', id: 'note', role: 'alert' }), button = (kind, label, action) => el('button', { type: 'button', class: kind, onclick: () => void decide(row, action) }, label);
    if (!open) {
      $('detail').replaceChildren(top, move, el('p', { class: 'answer' }, row.offer + ' offered at ' + clock(row.offeredAt) + '. Waiting for ' + row.requestedBy + ' to answer.'), note,
        el('div', { class: 'act' }, button('no', 'Not Available', 'reject'), button('offer', 'Withdraw Offer', 'withdraw')));
      return;
    }
    const input = el('input', { id: 'seat', maxlength: '15', autocomplete: 'off', placeholder: 'Enter the seat to give', 'aria-describedby': 'note' });
    input.value = drafts.get(row.id) ?? row.to;
    // Approve gives the seat that was asked for; any other seat is offered first (LAKE). A request in words allows both.
    const offer = button('offer', 'Offer', 'offer'), yes = button('yes', 'Approve', 'approve');
    const fitButtons = () => {
      const seat = seatName(input.value), other = Boolean(seat) && seat !== row.to;
      offer.textContent = other && GROUP.test(seat) ? 'Offer ' + seat : 'Offer';
      offer.disabled = busy || !other; yes.disabled = busy || (Boolean(row.to) && other);
    };
    input.addEventListener('input', () => { drafts.set(row.id, input.value); note.textContent = ''; fitButtons(); });
    input.addEventListener('keydown', event => { if (event.key === 'Enter' && !event.isComposing) (yes.disabled ? offer : yes).click(); });
    fitButtons(); $('detail').fitButtons = fitButtons;
    $('detail').replaceChildren(top, move, el('div', { class: 'give' }, el('label', { for: 'seat' }, 'Approved seat'), input), note,
      el('div', { class: 'act' }, button('no', 'Not Available', 'reject'), offer, yes));
  }
  async function decide(row, action) {
    if (busy) return;
    const giving = action === 'approve' || action === 'offer', seat = giving ? seatName($('seat').value) : '';
    if (giving && !GROUP.test(seat)) { $('note').textContent = 'Enter the seat to give, such as 61F or 31DFGH.'; $('seat').focus(); return; }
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
    const shown = JSON.stringify([map, terminal, terminalNote, flight, map?.requested.map(item => Boolean(photos[item.uid]))]);
    if (shown === mapShown) return;
    mapShown = shown;
    for (const button of document.querySelectorAll('[data-all]')) button.disabled = !map;
    $('open-count').textContent = '';
    if (!map) { $('map').replaceChildren(el('p', { class: 'empty' }, 'Seat change is not set up for this flight.')); renderTerminal(); return; }
    const open = new Set(map.open), asked = new Map(map.requested.map(item => [item.seat, item]));
    const taken = name => ['checked', 'assigned'].includes(terminal?.seats[name]); // the app refuses it
    $('open-count').textContent = map.open.filter(seat => !asked.has(seat) && !taken(seat)).length + ' requestable';
    // A seat given to a passenger is a person, like one that is checked in (LAKE), unless it was opened again.
    const gone = name => map.given[name] && !open.has(name);
    const marks = Object.fromEntries(Object.entries(map.marks || {}).filter(([name]) => !gone(name))), unlocked = new Set(map.unlocked);
    const look = name => { // every seat that can be requested is a yellow lock, like the X of eTerm (LAKE)
      const now = terminal?.seats[name];
      if (gone(name)) return 'checked';
      return open.has(name) && !taken(name) ? 'locked' : now === 'locked' && unlocked.has(name) ? undefined : now;
    };
    const seat = name => {
      const item = asked.get(name), row = item && rows.find(entry => entry.id === item.id), bn = map.given[name];
      const state = item ? (row && offered(row) && inGroup(row.offer, name) ? 'Offered' : 'Requested') + (row ? ' for BN ' + row.bn + ' by ' + row.requestedBy : '') : bn ? 'Given to BN ' + bn : marks[name] && marks[name] !== 'lock' ? MARKS[marks[name]][0] : taken(name) ? 'Cannot be requested' : (marks[name] ? 'Locked, ' : '') + (open.has(name) ? (marks[name] ? '' : 'Locked, ') + 'can be requested' : terminal?.seats[name] === 'free' ? 'open, no request' : 'closed');
      const now = look(name), real = terminal?.seats[name], inTerminal = real && 'eTerm: ' + (TERMINAL[real]?.[0] || 'symbol ' + real), words = [state, inTerminal].filter(Boolean);
      const button = el('button', { type: 'button', 'data-seat': name, 'data-shut': !item && (marks[name] === 'lock' || !marks[name] && now === 'locked') && !open.has(name) ? '' : undefined, 'data-eterm': !item && !marks[name] && now || undefined, class: item ? 'asked' : marks[name] || 'closed', title: [name, ...words].join(' · '), 'aria-label': [name, ...words].join(', '),
        onclick: () => item ? (show('requests'), select(item.id)) : marks[name] && marks[name] !== 'lock' || taken(name) || void change([name], !open.has(name)) }, item && photo(item.uid) || name);
      if (button.dataset.eterm) TERMINAL[now] ? button.innerHTML = TERMINAL[now][1] || name : (button.classList.add('symbol'), button.append(el('em', {}, now)));
      if (button.dataset.eterm === 'locked') button.addEventListener('pointerdown', event => startDrag(event, 'lock', name)); // taken off like a lock of one's own
      if (!item && marks[name]) { button.innerHTML = MARKS[marks[name]][1]; button.addEventListener('pointerdown', event => startDrag(event, marks[name], name)); }
      return button;
    };
    const rowButton = ([number, letters]) => {
      // Requested seats wait for a decision, given and marked seats stay closed: a row click leaves them alone.
      const seats = [...letters].map(letter => number + letter).filter(name => !asked.has(name) && !map.given[name] && (!marks[name] || marks[name] === 'lock') && !taken(name));
      return el('button', { type: 'button', 'data-row': number, title: 'Requests on or off for row ' + number, onclick: () => !dragged && seats.length && void change(seats, seats.some(name => !open.has(name))) }, String(number));
    };
    const table = (cabin, lines) => {
      const walled = cabin.rows.flatMap((row, index) => index && row[0] - cabin.rows[index - 1][0] > 10 ? [null, row] : [row]);
      return el('div', {}, el('h3', {}, cabin.name), el('table', {}, el('tr', {}, el('th'), ...walled.map(row => row ? el('th', {}, rowButton(row)) : el('th', { class: 'wall' }))),
        ...[...lines].map(letter => letter === ' ' ? el('tr', { class: 'aisle' }, el('td')) : el('tr', {}, el('th', {}, letter), ...walled.map(row => el('td', { class: row ? undefined : 'wall' }, row && row[1].includes(letter) ? seat(row[0] + letter) : ''))))));
    };
    const focused = document.activeElement?.dataset || {}, [first, business, economy] = map.cabins;
    $('map').replaceChildren(el('div', { class: 'front' }, table(first, 'L HD A'), table(business, 'L HD A')), table(economy, 'LKJ HGFD CBA'));
    renderTerminal(); // counts the locks of the map
    // The crew seats of this flight for every flight; off while they are the default already.
    const crew = names => [...names].sort().join(', '), now = crew(Object.keys(marks).filter(name => marks[name] === 'crew')), saved = crew(map.crewDefault || []), button = document.querySelector('[data-all="crew-default"]');
    button.disabled = !map.crewDefault || now === saved;
    button.title = 'Use the crew seats of this flight on every flight: ' + (now || 'none') + '. Default now: ' + (saved || 'none');
    button.textContent = now && now === saved ? 'Crew default ✓' : 'Set crew default';
    const again = focused.seat ? `[data-seat="${focused.seat}"]` : focused.row ? `[data-row="${focused.row}"]` : '';
    if (again) $('map').querySelector(again)?.focus();
    fit();
  }
  // What the eTerm colours mean, how many seats of each there are, and when SE was shown.
  function renderTerminal() {
    const box = $('eterm'), day = terminal?.at.slice(0, 10), time = terminal?.at.slice(11, 16);
    if (!terminal) { box.replaceChildren(el('b', {}, 'eTerm'), terminalNote); return; }
    const all = Object.values(terminal.seats), others = [...new Set(all.filter(value => !TERMINAL[value]))].sort();
    box.replaceChildren(el('b', {}, 'eTerm SE ' + (day === toISO(flight.flightDate) ? '' : toDay(day) + ' ') + time), ...Object.entries(TERMINAL).map(([kind, [label, picture]]) => {
      const sample = el('i', { 'data-eterm': kind }); sample.innerHTML = picture;
      return el('span', {}, sample, label + ' ', el('strong', {}, String(kind === 'locked' && $('map').querySelector('[data-seat]') ? $('map').querySelectorAll('.lock:not([data-shut]),[data-eterm=locked]:not([data-shut])').length : Object.entries(terminal.seats).filter(([seat, value]) => value === kind && !(kind === 'free' && map?.open.includes(seat))).length)));
    }), ...others.map(symbol => el('span', { title: 'Symbol ' + symbol + ' in eTerm' }, el('i', { class: 'symbol' }, symbol), el('strong', {}, String(all.filter(value => value === symbol).length)))));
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
    if (from && !seats.includes(from) && map) { void setMark([from], ''); if (kind === 'lock') void change([from], false); } // without its lock a seat cannot be requested
    if (seats.length) void setMark(seats, kind);
  });
  addEventListener('pointercancel', endDrag);
  addEventListener('blur', endDrag);
  addEventListener('keydown', event => { if (event.key === 'Escape') endDrag(); });
  $('marks').append('Drag', ...Object.entries(MARKS).map(([kind, [label, picture]]) => {
    const sample = el('b', { class: 'mark ' + kind }); sample.innerHTML = picture;
    const chip = el('div', { 'data-mark': kind, title: 'Drag onto a seat or a row number' }, sample, label);
    chip.addEventListener('pointerdown', event => startDrag(event, kind));
    return chip;
  }));
  function setMark(seats, kind) {
    const marks = { ...map.marks }, unlocked = new Set(map.unlocked);
    for (const seat of seats) if (kind) { marks[seat] = kind; unlocked.delete(seat); } else { delete marks[seat]; unlocked.add(seat); }
    map = { ...map, marks, unlocked: [...unlocked], open: kind === 'lock' ? [...new Set([...map.open, ...seats])] : kind ? map.open.filter(seat => !seats.includes(seat)) : map.open }; renderMap();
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
  const choose = next => { if (!next) return; if (next.flightDate !== flight?.flightDate) $('from').value = $('to').value = toISO(next.flightDate); flight = next; map = terminal = undefined; terminalNote = ''; generation++; render(); void load(); void loadTerminal(); if (next.view === view) { if (view === 'records') void loadRecords(); } else show(next.view || 'requests'); };
  bridge.onFlight(choose);
  void bridge.flight().then(choose).catch(error => problem(error.message));
  const refresh = () => { void load(); void loadTerminal(); if (view === 'records') void loadRecords(); };
  setInterval(refresh, 5000);
  addEventListener('focus', refresh);
})();
