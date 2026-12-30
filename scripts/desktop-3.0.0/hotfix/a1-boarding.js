// Flight Control, Boarding panel: the boarding numbers of m-board's Boarding tab, live, without infants.
// Ten in a row in the order they were scanned: a new number only ever goes to the end, so a row that was
// already copied never changes. A click marks how far its row has come: that number and those before it turn
// green, those after it red. The same click again turns the whole row red. Other rows stay. Green is m-board's own "entered" mark, so both show the same.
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
  let rows = [], shown = false, flight = '', stream, retry;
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
    // Opened in the middle of boarding: start at the first number that is not green yet.
    if (!shown && rows.length) {
      shown = true;
      const next = list.querySelector('[aria-pressed="false"]')?.parentElement || list.lastChild;
      list.scrollTop = next.offsetTop - list.offsetTop;
    }
  }
  function show(data) {
    rows = (data.rows || []).filter((row) => row.bn).map((row) => ({ ...row, bn: String(row.bn).padStart(3, '0') }));
    render();
  }

  // Saves one state for some numbers; returns the numbers that were not saved.
  async function save(changed, entered) {
    if (!changed.length) return [];
    const rowNumbers = changed.map((item) => item.rowNumber);
    try {
      const response = await fetch(`${api}/cbs-scan/records/entered?${flight}`, { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify({ rowNumbers, entered }) });
      if (!response.ok) throw new Error('Not saved');
      for (const item of rows) if (rowNumbers.includes(item.rowNumber)) item.entered = entered;
      return [];
    } catch {
      return changed;
    }
  }
  async function mark(row) {
    const from = flight, index = rows.indexOf(row), at = index % PER_ROW;
    const line = rows.slice(index - at, index - at + PER_ROW);
    if (line.some((item) => saving.has(item.rowNumber))) return;
    const again = line.every((item, place) => Boolean(item.entered) === (place <= at));
    const green = [], red = [];
    line.forEach((item, place) => {
      const entered = !again && place <= at;
      if (Boolean(item.entered) !== entered) (entered ? green : red).push(item);
    });
    for (const item of green) saving.set(item.rowNumber, true);
    for (const item of red) saving.set(item.rowNumber, false);
    status.textContent = '';
    render();
    const failed = (await Promise.all([save(green, true), save(red, false)])).flat();
    if (from !== flight) return; // another day is shown now, with its own rows
    for (const item of [...green, ...red]) saving.delete(item.rowNumber);
    if (failed.length) status.textContent = `BN ${failed.map((item) => item.bn).join(', ')} not saved. Please try again.`;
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
    shown = false;
    saving.clear();
    status.textContent = '';
    render();
    connect();
  }
  const setFlight = window.setMufcFlight;
  window.setMufcFlight = (value) => { setFlight(value); follow(); };
  window.addEventListener('pagehide', () => { clearTimeout(retry); stream?.close(); });
  window.addEventListener('pageshow', (event) => { if (event.persisted) connect(); });
  follow();
})();
