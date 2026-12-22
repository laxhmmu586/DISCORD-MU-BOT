'use strict';
// The complete log takes most of a second to parse; doing it here keeps boarding scans quick.
const { parentPort, workerData } = require('node:worker_threads');
console.log = () => {};
parentPort.postMessage(JSON.stringify(require('./etermLogParse').parseEtermLog(workerData)));
