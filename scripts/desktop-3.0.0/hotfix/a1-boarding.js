// Flight Control, Boarding panel: the boarding numbers of m-board's Boarding tab, live, without infants.
// Fifteen in a row in the order they were scanned: a new number only ever goes to the end, so a row that was
// already copied never changes. A click works on its row only: the number and those before it turn green, those
// after it red. A click on the last green number turns the whole row red. Green is m-board's own "entered"
// mark, so both show the same.
(() => {
  const head = document.querySelector('.hero > .mission-head');
  if (!head || !window.setMufcFlight) return;
  const PER_ROW = 15;
  const icon = (d) => `<svg viewBox="0 0 24 24" aria-hidden="true"><path d="${d}"/></svg>`;
  const COPY = icon('M9 5H7a2 2 0 0 0-2 2v12a2 2 0 0 0 2 2h10a2 2 0 0 0 2-2V7a2 2 0 0 0-2-2h-2 M9 3h6v4H9z');
  const DONE = icon('m5 12.5 4.5 4.5L19 7');
  const panel = document.createElement('section');
  panel.className = 'a1-boarding';
  panel.hidden = true; // until the first number is there
  panel.setAttribute('aria-labelledby', 'a1-boarding-title');
  panel.innerHTML = '<h2 id="a1-boarding-title"><i class="a1-boarding-light" aria-hidden="true"></i>Boarding<span role="status"></span></h2><div class="a1-boarding-rows"></div>';
  head.after(panel);
  const status = panel.querySelector('[role="status"]'), list = panel.querySelector('.a1-boarding-rows');
  const api = String(window.MU_API_BASE || '').replace(/\/$/, '');
  const saving = new Map(); // rowNumber -> the state just clicked, until the server has answered
  let rows = [], flight = '', stream, retry;
  const isGreen = (row) => saving.has(row.rowNumber) ? saving.get(row.rowNumber) : Boolean(row.entered);
  const copyText = (group) => 'bab:' + group.map((row) => row.bn).join(',');

  function addLine() {
    const line = document.createElement('div'), copy = document.createElement('button');
    line.className = 'a1-boarding-row';
    copy.type = 'button';
    copy.className = 'a1-boarding-copy';
    copy.title = 'Copy';
    copy.innerHTML = COPY;
    line.append(copy);
    list.append(line);
    return line;
  }
  function render() {
    panel.hidden = !rows.length;
    const lines = Math.ceil(rows.length / PER_ROW);
    while (list.children.length > lines) list.lastChild.remove();
    for (let index = 0; index < lines; index++) {
      const line = list.children[index] || addLine(), copy = line.lastChild;
      const group = rows.slice(index * PER_ROW, (index + 1) * PER_ROW);
      while (line.children.length - 1 > group.length) copy.previousSibling.remove();
      while (line.children.length - 1 < group.length) {
        const cell = document.createElement('button');
        cell.type = 'button';
        cell.className = 'a1-boarding-bn';
        copy.before(cell);
      }
      copy.setAttribute('aria-label', 'Copy ' + copyText(group));
      group.forEach((row, at) => {
        const cell = line.children[at];
        if (cell.textContent !== row.bn) cell.textContent = row.bn;
        cell.dataset.row = row.rowNumber;
        cell.setAttribute('aria-label', 'BN ' + row.bn);
        cell.setAttribute('aria-pressed', String(isGreen(row)));
      });
    }
    fit();
  }
  // WARNING stands to the right of the Boarding rows, halfway between the Telex card and the rail (owner's wish), also while
  // there are no numbers; a long Telex list never pushes it onto the rail.
  function placeWarning() {
    const hero = head.parentElement, rail = document.querySelector('.a1-rail')?.getBoundingClientRect(), telex = document.querySelector('#flight-telex');
    if (!rail?.width) return;
    const above = (telex?.offsetHeight ? telex : head).getBoundingClientRect().bottom;
    const middle = Math.min((above + rail.top) / 2, rail.top - (innerHeight <= 800 ? 97 : 108));
    hero.style.setProperty('--a1-warning-middle', middle - hero.getBoundingClientRect().top - hero.clientTop + 'px');
  }
  // Every number is on screen in one column, nothing scrolls (owner's wish): the more rows there are, the
  // lower they get and the smaller the numbers, so that the last one still ends above the timeline.
  function fit() {
    placeWarning();
    const rail = document.querySelector('.a1-rail'), count = list.children.length;
    if (!rail || !count || !panel.offsetWidth) return;
    for (const name of ['--a1-b-fit', '--a1-b-font']) panel.style.removeProperty(name);
    // Without the timeline (flight tracking off, a1-tracking.js) the rows may reach down to the window's edge.
    const floor = rail.offsetWidth ? rail.getBoundingClientRect().top - 12 : innerHeight - 24;
    const pitch = (floor - list.getBoundingClientRect().top) / count;
    const gap = pitch < 14 ? 1 : pitch < 24 ? 2 : 4, row = Math.min(list.firstChild.offsetHeight, pitch - gap);
    const largest = Math.min(26, Math.max(16, innerWidth * .016));
    const font = Math.min(largest, row * (row < 16 ? .86 : row < 24 ? .74 : .62), panel.clientWidth / 44);
    panel.style.setProperty('--a1-b-fit', row + 'px');
    panel.style.setProperty('--a1-b-font', font + 'px');
    list.style.gap = gap + 'px';
  }
  function show(data) {
    rows = (data.rows || []).filter((row) => row.bn).map((row) => ({ ...row, bn: String(row.bn).padStart(3, '0') }));
    render();
  }

  // The client's own server keeps a sign-in for 55 minutes, but it is renewed only after about 60: in between
  // it refused every save. So each save brings the current sign-in itself.
  async function signIn() {
    const user = window.firebase?.apps?.length ? firebase.auth().currentUser : null;
    return user ? { Authorization: 'Bearer ' + await user.getIdToken() } : {};
  }
  async function mark(row) {
    const from = flight, start = rows.indexOf(row) - rows.indexOf(row) % PER_ROW;
    const line = rows.slice(start, start + PER_ROW), at = line.indexOf(row);
    if (line.some((item) => saving.has(item.rowNumber))) return;
    const isDone = line.every((item, index) => Boolean(item.entered) === index <= at);
    const changes = [true, false].map((entered) => ({
      entered,
      items: line.filter((item, index) => (!isDone && index <= at) === entered && Boolean(item.entered) !== entered),
    })).filter(({ items }) => items.length);
    for (const { entered, items } of changes) for (const item of items) saving.set(item.rowNumber, entered);
    status.textContent = '';
    render();
    const failed = [];
    for (const { entered, items } of changes) {
      const rowNumbers = items.map((item) => item.rowNumber);
      try {
        const headers = { 'Content-Type': 'application/json', ...await signIn() };
        const response = await fetch(`${api}/cbs-scan/records/entered?${from}`, { method: 'POST', headers, body: JSON.stringify({ rowNumbers, entered }) });
        if (!response.ok) throw new Error('Not saved');
        if (from === flight) for (const item of rows) if (rowNumbers.includes(item.rowNumber)) item.entered = entered;
      } catch {
        failed.push(...items.map((item) => item.bn));
      }
    }
    if (from !== flight) return;
    for (const { items } of changes) for (const item of items) saving.delete(item.rowNumber);
    if (failed.length) status.textContent = `BN ${failed.join(', ')} not saved. Please try again.`;
    render();
  }
  async function copyRow(button) {
    const index = [...list.children].indexOf(button.parentElement);
    try {
      await navigator.clipboard.writeText(copyText(rows.slice(index * PER_ROW, (index + 1) * PER_ROW)));
      status.textContent = '';
      button.innerHTML = DONE;
      button.classList.add('is-copied');
      clearTimeout(button.timer);
      button.timer = setTimeout(() => { button.innerHTML = COPY; button.classList.remove('is-copied'); }, 1500);
    } catch {
      status.textContent = 'Unable to copy. Please try again.';
    }
  }
  list.addEventListener('click', (event) => {
    const button = event.target.closest('button');
    if (!button) return;
    if (button.classList.contains('a1-boarding-copy')) { copyRow(button); return; }
    const row = rows.find((item) => String(item.rowNumber) === button.dataset.row);
    if (row) mark(row);
  });

  // The light breathes green while the numbers are live and is grey while the connection is lost.
  function connect() {
    clearTimeout(retry);
    stream?.close();
    panel.classList.remove('is-live');
    const source = stream = new EventSource(`${api}/cbs-scan/live-stream?${flight}`);
    source.addEventListener('board', (event) => {
      if (source !== stream) return;
      show(JSON.parse(event.data));
      panel.classList.add('is-live');
    });
    source.onerror = () => {
      if (source !== stream) return;
      panel.classList.remove('is-live');
      if (source.readyState === EventSource.CLOSED) retry = setTimeout(connect, 5000);
    };
  }
  // The client does not add the flight to /cbs-scan calls, so every call here names it. The page changes
  // the flight's date when it shows another day (setMufcFlight): the panel follows.
  function follow() {
    const { flightNo, flightDate } = window.mufcFlight || {};
    const next = flightNo && flightDate ? String(new URLSearchParams({ flightNo, flightDate })) : '';
    if (!next || next === flight) return;
    flight = next;
    rows = [];
    saving.clear();
    status.textContent = '';
    render();
    connect();
  }
  const setFlight = window.setMufcFlight;
  window.setMufcFlight = (value) => { setFlight(value); follow(); };
  // The window, WARNING (it makes the panel narrower) and the header decide how much room there is.
  const room = new ResizeObserver(() => requestAnimationFrame(fit));
  for (const part of [document.documentElement, panel, head, document.querySelector('#flight-telex')]) if (part) room.observe(part);
  addEventListener('resize', fit);
  window.addEventListener('pagehide', () => { clearTimeout(retry); stream?.close(); });
  window.addEventListener('pageshow', (event) => { if (event.persisted) connect(); });
  follow();
})();

// The client's own server drops its stored sign-in after 55 minutes, but Firebase renews it only after about 60.
// For those minutes the email checks, the flight sync and every other call without its own sign-in were refused.
// So renew once it is 45 minutes old: desktop-session.js then hands the new one to the server.
(() => {
  const RENEW_AFTER = 45 * 60000, RETRY_AFTER = 3 * 60000;
  let tried = 0;
  setInterval(async () => {
    const user = window.firebase?.apps?.length ? firebase.auth().currentUser : null;
    if (!window.mufcDesktop || !user || !navigator.onLine || Date.now() - tried < RETRY_AFTER) return;
    try {
      const { issuedAtTime } = await user.getIdTokenResult();
      if (Date.now() - Date.parse(issuedAtTime) < RENEW_AFTER) return;
      tried = Date.now();
      await user.getIdToken(true);
    } catch { /* again in three minutes */ }
  }, 60000);
})();
