'use strict';
// Flight Control: flight tracking is off while no eTerm log folder is chosen or it cannot be opened
// (a1-tracking.js, a1-tracking.css). Edits for the index.html of 3.1.4.
// Usage: node flight-tracking.cjs <3.1.4 web folder> <output folder>  writes <output>/index.html
const EDITS = [
  ['<link rel="stylesheet" href="/a1-boarding.css">', '<link rel="stylesheet" href="/a1-boarding.css"><link rel="stylesheet" href="/a1-tracking.css"><script src="/a1-tracking.js"></script>'],
  // The server's reason, to tell a folder that cannot be opened from a flight that is not in the logs.
  ['if (!res.ok) throw new Error(`HTTP ${res.status} ${res.statusText}`);\n        if (!type.includes("application/json")) throw new Error(`Search API',
    'if (!res.ok) throw Object.assign(new Error(`HTTP ${res.status} ${res.statusText}`), { detail: (await res.json().catch(() => ({}))).error });\n        if (!type.includes("application/json")) throw new Error(`Search API'],
  ['async function refreshSy({ silent = true, background = false } = {}) {\n        if (document.hidden) return;',
    'async function refreshSy({ silent = true, background = false } = {}) {\n        if (document.hidden || (window.mufcTracking && !window.mufcTracking.on)) return;'],
  ['const refreshTimeout = window.setTimeout(() => refreshAbortController.abort(), SY_REFRESH_TIMEOUT_MS);',
    'let timedOut = false;\n        const refreshTimeout = window.setTimeout(() => { timedOut = true; refreshAbortController.abort(); }, SY_REFRESH_TIMEOUT_MS);'],
  ['        } catch (error) {\n          if (error?.name === "AbortError") return;\n          if (!silent) console.warn("Unable to load today\'s SY data."',
    '        } catch (error) {\n          if (!currentSy) window.mufcTracking?.failed(error, timedOut);\n          if (error?.name === "AbortError") return;\n          if (!silent) console.warn("Unable to load today\'s SY data."'],
  ['stopSyAutoRefresh();\n        if (!isTodaySyQuery(activeSyQuery)) return;\n        if (immediate)',
    'stopSyAutoRefresh();\n        if (!isTodaySyQuery(activeSyQuery) || (window.mufcTracking && !window.mufcTracking.on)) return;\n        if (immediate)'],
  ['if (window.mufcFlight && !isMuReportPage) startSyAutoRefresh(activeSyQuery);', 'if (window.mufcFlight && !isMuReportPage) window.mufcTracking.start();'],
];
function apply(html) {
  html = html.replace(/\r\n/g, '\n');
  for (const [from, to] of EDITS) {
    if (html.split(from).length !== 2) throw new Error('Not found exactly once: ' + from);
    html = html.replace(from, () => to);
  }
  return html;
}
module.exports = { apply };
if (require.main === module) {
  const fs = require('node:fs'), path = require('node:path'), [web, output] = process.argv.slice(2);
  fs.mkdirSync(output, { recursive: true });
  fs.writeFileSync(path.join(output, 'index.html'), apply(fs.readFileSync(path.join(web, 'index.html'), 'utf8')));
}
