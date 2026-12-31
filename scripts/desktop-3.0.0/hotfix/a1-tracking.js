// Flight Control without a readable eTerm log folder: flight tracking (header, Telex Checklist, WARNING and
// timeline) is off and hidden, and the page stops asking for flight data; Boarding and the top bar stay.
// It comes back by itself once a folder is chosen or can be opened again. Loaded before the page's own
// script, which asks mufcTracking.on before every read (see flight-tracking.cjs).
(() => {
  if (!window.mufcDesktop) return;
  const RETRY_MS = 30 * 1000;
  const TEXT = {
    none: ['No eTerm log folder selected', 'Choose folder'],
    unreadable: ['The eTerm log folder cannot be opened', 'Choose another folder'],
    toolarge: ['The eTerm log folder has too many files. Choose only today\u2019s eTerm logs.', 'Choose another folder'],
  };
  const note = document.createElement('section');
  note.className = 'a1-tracking-note';
  note.hidden = true;
  note.innerHTML = '<p role="status"><strong>Flight tracking is off</strong><span></span></p><button type="button"></button>';
  const [reason, choose] = [note.querySelector('span'), note.querySelector('button')];
  let state = '', timer, probing = false, version = 0, large;

  // '' until the settings are known, then 'on', 'none', 'unreadable' or 'toolarge'.
  function set(next) {
    if (state === next) return;
    state = next;
    version++;
    clearInterval(timer);
    const off = next !== 'on';
    document.body.classList.toggle('is-tracking-off', off);
    note.hidden = !off;
    if (off) {
      [reason.textContent, choose.textContent] = TEXT[next];
      stopSyAutoRefresh();
      setLoadingState(false);
      if (next === 'unreadable') timer = setInterval(probe, RETRY_MS);
    } else startSyAutoRefresh(activeSyQuery);
    dispatchEvent(new Event('resize')); // the Boarding rows get the free space
  }
  async function check() {
    const { logFolder } = await window.mufcDesktop.settings();
    if (!logFolder) set('none');
    else if (state === 'unreadable') probe();
    else if (state !== 'toolarge' || logFolder !== large) set('on');
  }
  // One quiet read at a time, without the THINKING screen: a drive that does not answer must not collect reads.
  async function probe() {
    if (probing || document.hidden) return;
    probing = true;
    const from = version;
    try {
      await fetchSearch(activeSyQuery, { realtime: true });
      if (from === version) set('on');
    } catch (error) {
      const next = folderError(error) || 'on';
      if (from === version && next !== 'unreadable') await stop(next);
    } finally { probing = false; }
  }
  // Node's own file errors, such as "ENOENT: no such file or directory, scandir 'G:\\My Drive\\...'".
  // A folder with too many logs, such as a whole drive: the client's own limit, or the longest text JavaScript allows.
  const folderError = (error) => {
    const detail = error?.detail || '';
    return /^(?:Too many logs|Invalid string length|Log exceeds)/.test(detail) ? 'toolarge' : /^(?:E[A-Z]+|UNKNOWN): /.test(detail) ? 'unreadable' : '';
  };
  // Too large is not tried again until another folder is chosen: every try would read all of it.
  async function stop(next) {
    const from = version;
    if (next === 'toolarge') large = (await window.mufcDesktop.settings()).logFolder;
    if (from === version) set(next);
  }

  window.mufcTracking = {
    get on() { return state === 'on'; },
    // A failed read before any flight data is shown. Data already on screen stays.
    failed(error, timedOut) {
      const next = folderError(error) || (timedOut ? 'unreadable' : '');
      if (state === 'on' && next) stop(next);
    },
    start() {
      document.querySelector('.hero > .mission-head').before(note);
      choose.onclick = async () => {
        choose.disabled = true;
        try {
          const before = (await window.mufcDesktop.settings()).logFolder;
          const { logFolder } = await window.mufcDesktop.chooseFolder('logFolder');
          if (logFolder && logFolder !== before) set('on'); else await check();
        } finally { choose.disabled = false; }
      };
      // A folder chosen or cleared in Settings: its window closes. 'close' does not bubble.
      document.addEventListener('close', (event) => { if (event.target.matches?.('.mufc-settings')) check(); }, true);
      window.addEventListener('focus', () => { if (state !== 'on') check(); });
      window.addEventListener('pagehide', () => clearInterval(timer));
      check();
    },
  };
})();
