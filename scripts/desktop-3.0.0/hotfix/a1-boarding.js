// Flight Control, Boarding panel: the boarding numbers of m-board's Boarding tab, live, without infants.
// Ten in a row in the order they were scanned: a new number only ever goes to the end, so a row that was
// already copied never changes. A click works on its row only: the number and those before it turn green, those
// after it red. A click on the last green number turns the whole row red. Green is m-board's own "entered"
// mark, so both show the same.
(() => {
  const head = document.querySelector('.hero > .mission-head');
  if (!head || !window.setMufcFlight) return;
  const PER_ROW = 10;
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
  // Every number is on screen, nothing scrolls: when the rows no longer fit above the timeline they get lower,
  // and when they would get too small to read they go on in a second (third, fourth) column.
  function fit() {
    const rail = document.querySelector('.a1-rail'), count = list.children.length;
    if (!rail || !count || !panel.offsetWidth) return;
    for (const name of ['--a1-b-fit', '--a1-b-font']) panel.style.removeProperty(name);
    const height = rail.getBoundingClientRect().top - 12 - list.getBoundingClientRect().top;
    const full = list.firstChild.offsetHeight, largest = Math.min(26, Math.max(16, innerWidth * .016));
    let best;
    for (let columns = 1; columns <= Math.min(4, count); columns++) {
      panel.classList.toggle('is-wide', columns > 1);
      const lines = Math.ceil(count / columns), pitch = height / lines, gap = pitch < 24 ? 2 : 4;
      const row = Math.min(full, pitch - gap), width = (panel.clientWidth - (columns - 1) * 10) / columns;
      const font = Math.min(largest, row * (row < 24 ? .74 : .62), width / 30);
      if (!best || font > best.font) best = { columns, lines, gap, row, font };
      if (font >= 15) break;
    }
    panel.classList.toggle('is-wide', best.columns > 1);
    panel.style.setProperty('--a1-b-fit', best.row + 'px');
    panel.style.setProperty('--a1-b-font', best.font + 'px');
    list.style.gridTemplateRows = `repeat(${best.lines}, auto)`;
    list.style.rowGap = best.gap + 'px';
  }
  function show(data) {
    rows = (data.rows || []).filter((row) => row.bn).map((row) => ({ ...row, bn: String(row.bn).padStart(3, '0') }));
    render();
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
        const response = await fetch(`${api}/cbs-scan/records/entered?${from}`, { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify({ rowNumbers, entered }) });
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
  for (const part of [document.documentElement, panel, head]) room.observe(part);
  addEventListener('resize', fit);
  window.addEventListener('pagehide', () => { clearTimeout(retry); stream?.close(); });
  window.addEventListener('pageshow', (event) => { if (event.persisted) connect(); });
  follow();
})();
