'use strict';
// The complete log takes most of a second to parse; doing it here keeps boarding scans quick.
const { parentPort, workerData } = require('node:worker_threads');
console.log = () => {};
const { log, date, now } = workerData;
parentPort.postMessage(JSON.stringify({ flights: require('./etermLogParse').parseEtermLog(workerData),
  sections: require('./flightDayStore').latestSections(log, date, now) }));
