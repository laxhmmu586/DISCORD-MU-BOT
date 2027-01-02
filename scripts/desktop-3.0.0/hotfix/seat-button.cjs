'use strict';
// index.html: loads the Seat Request button (a1-seats.js) after the tracking edits of flight-tracking.cjs.
const FROM = '<script defer src="/a1-boarding.js"></script>', TO = FROM + '<script defer src="/a1-seats.js"></script>';
function apply(html) {
  if (html.includes('/a1-seats.js')) throw new Error('index.html already has the Seat Request button');
  if (html.split(FROM).length !== 2) throw new Error('index.html: Boarding script not found once');
  return html.replace(FROM, () => TO);
}
module.exports = { apply };
