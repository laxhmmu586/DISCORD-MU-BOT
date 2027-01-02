const { contextBridge, ipcRenderer } = require('electron');
if (process.isMainFrame) contextBridge.exposeInMainWorld('mufcSeats', {
  flight: () => ipcRenderer.invoke('seats:flight'),
  onFlight: callback => { ipcRenderer.on('seats:flight', (_event, data) => callback(data)); },
  token: () => ipcRenderer.invoke('seats:token'),
  view: name => ipcRenderer.invoke('seats:view', name),
});
