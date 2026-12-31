'use strict';
// Core edits for the log folders (3.1.6), which no hotfix can carry: Settings can clear a folder, and a folder
// with more logs than one day can have, such as a whole Google Drive, is refused before anything is read.
const EDITS = {
  'src/main.js': [["    ipcMain.handle('settings:choose', async (event, kind) => {\n", `    const saveSettings = async () => {
      await fs.mkdir(path.dirname(settingsPath), { recursive: true });
      const temporary = settingsPath + '.tmp';
      await fs.writeFile(temporary, JSON.stringify(settings, null, 2));
      await fs.rename(temporary, settingsPath);
    };
    // The files stay where they are; MUFC only forgets the folder.
    ipcMain.handle('settings:clear', async (event, kind) => {
      trusted(event);
      if (!['logFolder', 'historyFolder'].includes(kind)) throw new Error('Unknown folder type.');
      delete settings[kind];
      await saveSettings();
      return settings;
    });
    ipcMain.handle('settings:choose', async (event, kind) => {
`], [`        await fs.mkdir(path.dirname(settingsPath), { recursive: true });
        const temporary = settingsPath + '.tmp';
        await fs.writeFile(temporary, JSON.stringify(settings, null, 2));
        await fs.rename(temporary, settingsPath);
      }
      return settings;`, `        await saveSettings();
      }
      return settings;`]],
  'src/preload.js': [["  chooseFolder: kind => ipcRenderer.invoke('settings:choose', kind),\n", "  chooseFolder: kind => ipcRenderer.invoke('settings:choose', kind),\n  clearFolder: kind => ipcRenderer.invoke('settings:clear', kind),\n"]],
  'src/log-store.js': [
    ['const MAX_LOG_BYTES = 128 * 1024 * 1024;\n', `const MAX_LOG_BYTES = 128 * 1024 * 1024;
// One day's logs are a few MB. A folder far above that is the wrong one: reading it kept MUFC busy without end.
const MAX_TOTAL_BYTES = 64 * 1024 * 1024, TOO_LARGE_TTL_MS = 60 * 1000;
`],
    ['if (cached && Date.now() - cached.at < LIST_TTL_MS)', 'if (cached && Date.now() - cached.at < (cached.tooLarge ? TOO_LARGE_TTL_MS : LIST_TTL_MS))'],
    ['    pending.catch(() => { if (this.listings.get(key)?.pending === pending) this.listings.delete(key); });', "    pending.catch(error => { const entry = this.listings.get(key); if (entry?.pending !== pending) return; if (error?.code === 'TOO_LARGE') entry.tooLarge = true; else this.listings.delete(key); });"],
    ['    if (options.chronological) list.sort(', `    const total = list.reduce((sum, item) => sum + item.size, 0);
    if (total > MAX_TOTAL_BYTES) throw Object.assign(new Error(\`Too many logs in the \${date ? 'History Flight Files' : 'eTerm log'} folder (\${Math.round(total / 1048576)} MB). Choose the right folder in Settings.\`), { code: 'TOO_LARGE' });
    if (options.chronological) list.sort(`],
  ],
  'web/desktop-ui.js': [["      row.append(choose, value); container.append(row);", `      const clear = document.createElement('button');
      clear.type = 'button'; clear.textContent = 'Clear'; clear.hidden = !settings[kind]; clear.style.marginLeft = '8px';
      clear.setAttribute('aria-label', 'Clear ' + label + ' folder');
      clear.onclick = async () => { await window.mufcDesktop.clearFolder(kind); await render(); };
      row.append(choose, clear, value); container.append(row);`],
    // The last read's result says nothing once the folder is cleared.
    ['if(settings.sync) modal', 'if(settings.sync && settings.logFolder) modal']],
};
// The Core files have LF or CRLF; each keeps its own.
function apply(name, text) {
  const crlf = text.includes('\r\n');
  text = text.replaceAll('\r\n', '\n');
  for (const [from, to] of EDITS[name]) {
    if (text.split(from).length !== 2) throw new Error(name + ': text not found once: ' + from.slice(0, 100));
    text = text.replace(from, () => to);
  }
  return crlf ? text.replaceAll('\n', '\r\n') : text;
}
module.exports = { FILES: Object.keys(EDITS), apply };
