'use strict';
// Core edits for the Seat Request window (3.1.7, always in front since 3.1.8), which no hotfix can carry: MUFC opens its own pages only in
// the main window, and LAKE wants the requests in a window of their own.
const fs = require('node:fs'), path = require('node:path');
const NEW = { 'src/seat-window.cjs': path.join(__dirname, 'core/seat-window.cjs'), 'src/seat-preload.js': path.join(__dirname, 'core/seat-preload.js') };
const EDITS = {
  'src/main.js': [
    ["    require('./window-fullscreen').installFullscreen(window);\n    window.on('closed',()=>windowHasCleanup());\n", `    require('./window-fullscreen').installFullscreen(window);
    const seatWindow=require('./seat-window.cjs').install({ipcMain,BrowserWindow,screen:require('electron').screen,session:desktopSession,trusted,main:window,origin,icon:path.join(__dirname,'../assets/MUFC.png'),preload:path.join(__dirname,'seat-preload.js')});
    window.on('closed',()=>{windowHasCleanup();seatWindow.close();});
`],
  ],
  'src/preload.js': [["  closeHasWorkspaces: () => ipcRenderer.invoke('has:close'),\n", "  closeHasWorkspaces: () => ipcRenderer.invoke('has:close'),\n  openSeatRequests: flight => ipcRenderer.invoke('seats:open',flight),\n"]],
};
function apply(name, text) {
  const crlf = text.includes('\r\n');
  text = text.replaceAll('\r\n', '\n');
  for (const [from, to] of EDITS[name]) {
    if (text.split(from).length !== 2) throw new Error(name + ': text not found once: ' + from.slice(0, 100));
    text = text.replace(from, () => to);
  }
  return crlf ? text.replaceAll('\n', '\r\n') : text;
}
module.exports = { FILES: Object.keys(EDITS), NEW, apply };
