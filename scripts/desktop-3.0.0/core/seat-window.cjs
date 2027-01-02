'use strict';
// The Seat Request window: its own window beside the main one (LAKE), one at a time, closed with the main
// window and on sign-out. It stays in front of every other window, eTerm included (LAKE, 3.1.8). It loads only /seat-requests.html and can ask the Core for three things: a sign-in
// token of the main window, the size for its three views, and the flight.
const SIZES = { requests: [1000, 700], control: [1480, 965], records: [1280, 800] };
const FLIGHT = /^[A-Z0-9]{2}\d{1,4}$/, DATE = /^\d{2}[A-Z]{3}\d{2}$/;
function install({ ipcMain, BrowserWindow, screen, session, trusted, main, origin, icon, preload }) {
  let child, view, flight;
  const sizes = {};
  const own = event => {
    if (!child || child.isDestroyed() || event.sender !== child.webContents || event.senderFrame !== child.webContents.mainFrame || new URL(event.senderFrame.url).origin !== origin) throw Error('Untrusted seat window request.');
  };
  // Inside the screen the window is on, also on a small laptop.
  const fit = ([width, height], [x, y]) => {
    const area = screen.getDisplayMatching({ x, y, width: 1, height: 1 }).workArea;
    width = Math.min(width, area.width); height = Math.min(height, area.height);
    return { width, height, x: Math.max(area.x, Math.min(x, area.x + area.width - width)), y: Math.max(area.y, Math.min(y, area.y + area.height - height)) };
  };
  ipcMain.handle('seats:open', async (event, request) => {
    trusted(event);
    if (!FLIGHT.test(request?.flightNo) || !DATE.test(request?.flightDate)) throw Error('Select a flight first.');
    const wanted = Object.hasOwn(SIZES, request.view) ? request.view : 'requests';
    flight = { flightNo: request.flightNo, flightDate: request.flightDate, view: wanted };
    if (child && !child.isDestroyed()) {
      child.webContents.send('seats:flight', flight);
      if (child.isMinimized()) child.restore();
      child.focus();
      return;
    }
    view = wanted;
    const [x, y] = main.getPosition();
    child = new BrowserWindow({
      ...fit(SIZES[view], [x + 60, y + 60]), minWidth: 860, minHeight: 620, title: 'MUFC · Seat Request', icon, show: false, alwaysOnTop: true, backgroundColor: '#041733',
      titleBarStyle: 'hidden', titleBarOverlay: { color: '#04122a', symbolColor: '#b9cbe6', height: 32 },
      webPreferences: { spellcheck: false, session, preload, nodeIntegration: false, contextIsolation: true, sandbox: true },
    });
    const opened = child;
    opened.setMenuBarVisibility(false);
    opened.once('ready-to-show', () => opened.show());
    opened.webContents.setWindowOpenHandler(() => ({ action: 'deny' }));
    opened.webContents.on('will-navigate', event => event.preventDefault());
    opened.webContents.on('will-attach-webview', event => event.preventDefault());
    opened.on('closed', () => { if (child === opened) child = undefined; });
    await opened.loadURL(origin + '/seat-requests.html');
  });
  ipcMain.handle('seats:flight', event => { own(event); return flight; });
  // The main window holds the sign-in. While it loads a page the answer is empty, and the local server then
  // uses the sign-in it has stored.
  ipcMain.handle('seats:token', async event => {
    own(event);
    const token = main.webContents.executeJavaScript("Promise.resolve(window.firebase?.apps?.length&&firebase.auth().currentUser?.getIdToken()).then(t=>t||'')").catch(() => '');
    return Promise.race([token, new Promise(resolve => setTimeout(() => resolve(''), 3000))]);
  });
  // The full cabin needs more room than a request. A size the person chose comes back with its view.
  ipcMain.handle('seats:view', (event, next) => {
    own(event);
    if (!Object.hasOwn(SIZES, next)) throw Error('Unknown view.');
    if (next === view) return;
    if (!child.isMaximized() && !child.isFullScreen()) {
      sizes[view] = child.getSize();
      child.setBounds(fit(sizes[next] || SIZES[next], child.getPosition()));
    }
    view = next;
  });
  const close = () => { if (child && !child.isDestroyed()) child.close(); };
  main.webContents.on('did-navigate', (_event, url) => { if (new URL(url).pathname === '/login.html') close(); });
  return { close };
}
module.exports = { install };
