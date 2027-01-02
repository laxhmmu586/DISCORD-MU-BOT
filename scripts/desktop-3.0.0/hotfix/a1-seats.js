// Flight Control: the Seat Request button, left of Settings, with the number of requests waiting, and S-REQ left
// of FORM, which stays last, for the records (LAKE). Both open a window of their own, which needs the Core of 3.1.7: an older MUFC gets neither.
(() => {
  const settings = document.querySelector('header #mufc-settings-button');
  if (!settings || !window.mufcDesktop?.openSeatRequests) return;
  const style = document.createElement('style');
  style.textContent = `
    #mufc-seat-button{display:inline-flex;align-items:center;gap:8px;flex:none;height:38px;padding:0 13px;margin-right:0;border:1px solid #7fb2f2;border-radius:10px;background:linear-gradient(#2b4f8d,#152a5c);color:#fff;font:600 14px/1 'Segoe UI',system-ui,sans-serif;white-space:nowrap;cursor:pointer}
    #mufc-seat-button:hover{filter:brightness(1.15)}
    #mufc-seat-button:focus-visible{outline:2px solid #9cc8ee;outline-offset:2px}
    #mufc-seat-button svg{width:19px;height:19px;flex:none}
    #mufc-seat-button b{min-width:20px;padding:3px 6px;border-radius:10px;background:#ff4d5e;font-size:12px;line-height:14px;text-align:center}
    #mufc-seat-button b[hidden]{display:none}`;
  const button = document.createElement('button');
  button.type = 'button';
  button.id = 'mufc-seat-button';
  button.innerHTML = '<svg viewBox="0 0 26 26" aria-hidden="true"><path d="M8 4.500h5.500a2 2 0 0 1 2 1.700l1.200 8.300H9.500zM6.500 8l1.800 9.500a2 2 0 0 0 2 1.600H19M10 19v3.500M18 19v3.500" fill="none" stroke="currentColor" stroke-width="2.200" stroke-linecap="round" stroke-linejoin="round"/></svg><span>Seat Request</span><b hidden></b>';
  document.head.append(style);
  settings.before(button);
  const badge = button.querySelector('b');
  const open = view => void window.mufcDesktop.openSeatRequests({ flightNo: window.mufcFlight?.flightNo, flightDate: window.mufcFlight?.flightDate, view }).catch(error => console.error('Seat Request window:', error.message));
  button.addEventListener('click', () => open('requests'));
  // desktop-navigation.js fills the navigation when the page is ready; S-REQ goes in after that.
  const addRecords = () => {
    const nav = document.querySelector('body > header .desktop-primary-nav');
    if (!nav) return;
    const records = document.createElement('button');
    records.type = 'button';
    records.id = 'mufc-seat-records';
    records.textContent = 'S-REQ';
    records.title = 'Seat change records';
    records.addEventListener('click', () => open('records'));
    nav.insertBefore(records, nav.querySelector('[data-open-flight-forms]'));
  };
  if (document.readyState === 'complete') addRecords(); else document.addEventListener('DOMContentLoaded', addRecords, { once: true });
  let reading = false;
  async function count() {
    const user = window.firebase?.apps?.length && firebase.auth().currentUser;
    if (reading || !user || sessionStorage.getItem('mufc-desktop-mode') === 'local') return;
    reading = true;
    try {
      // Its own sign-in: the client's stored one runs out after 55 minutes.
      const response = await fetch('/seat-control/count', { headers: { Authorization: 'Bearer ' + await user.getIdToken() }, cache: 'no-store', signal: AbortSignal.timeout(15000) });
      if (!response.ok) return;
      const waiting = Number((await response.json()).count) || 0;
      badge.textContent = waiting > 99 ? '99+' : waiting;
      badge.hidden = !waiting;
      button.setAttribute('aria-label', 'Seat Request' + (waiting ? ', ' + waiting + ' waiting' : ''));
    } catch { /* the last number stays; the next read follows */ } finally { reading = false; }
  }
  // The newest eTerm seat map (SE) of this computer's logs goes to the server: the app refuses seats that are checked in
  // or pre-assigned and allows the locked ones (LAKE). Here and not in the Seat Request window, which is not always open.
  let sent = '', sending = false;
  async function sendTaken() {
    const user = window.firebase?.apps?.length && firebase.auth().currentUser, { flightNo, flightDate } = window.mufcFlight || {};
    if (sending || !user || !/^MU9?(?:586|578)$/.test(flightNo) || !/^\d{2}[A-Z]{3}\d{2}$/.test(flightDate) || sessionStorage.getItem('mufc-desktop-mode') === 'local') return;
    sending = true;
    try {
      const headers = { Authorization: 'Bearer ' + await user.getIdToken(), 'Content-Type': 'application/json' }, signal = AbortSignal.timeout(15000);
      const response = await fetch('/desktop-seat-map?' + new URLSearchParams({ flightNo, flightDate }), { headers, cache: 'no-store', signal }), map = response.ok && (await response.json()).map;
      if (!map) return;
      const of = (...kinds) => Object.keys(map.seats).filter(seat => kinds.includes(map.seats[seat]));
      const month = 'JANFEBMARAPRMAYJUNJULAUGSEPOCTNOVDEC'.indexOf(flightDate.slice(2, 5)) / 3 + 1;
      const body = JSON.stringify({ flight: flightNo, date: `20${flightDate.slice(5)}-${String(month).padStart(2, '0')}-${flightDate.slice(0, 2)}`, at: map.at, taken: of('checked', 'assigned'), locked: of('locked') });
      if (body !== sent && (await fetch('/seat-control/terminal', { method: 'POST', headers, body, signal })).ok) sent = body;
    } catch { /* tried again with the next read */ } finally { sending = false; }
  }
  window.firebase?.apps?.length && firebase.auth().onAuthStateChanged(() => void count());
  const timer = setInterval(() => { void count(); void sendTaken(); }, 10000);
  window.addEventListener('focus', count); // back from the Seat Request window
  window.addEventListener('pagehide', () => clearInterval(timer));
})();
