'use strict';
const test = require('node:test'), assert = require('node:assert/strict'), fs = require('node:fs'), path = require('node:path'), vm = require('node:vm');
const source = fs.readFileSync(path.join(__dirname, '../public/public/flights.js'), 'utf8');
const settle = () => new Promise(resolve => setImmediate(resolve));

function page(answers) {
  const element = () => ({ style: {}, dataset: {}, classList: { add() {}, remove() {}, toggle() {} }, setAttribute() {}, addEventListener() {},
    dispatchEvent() {}, querySelector: element, querySelectorAll: () => [], append(card) { this.cards.push(card); }, replaceChildren() { this.cards = []; }, cards: [] });
  const cards = element(), status = element(), reload = element(), loader = element(), saved = new Map(), timers = [];
  let tick, signedIn, requests = 0;
  const context = vm.createContext({ Intl, Date, JSON, Event: class {}, AbortController, encodeURIComponent, location: { replace() {} },
    document: { hidden: false, body: element(), createElement: element,
      querySelector: name => ({ '.flight-cards': cards, '#flight-status': status, '#flight-reload': reload, '.flight-loading': loader })[name] },
    localStorage: { getItem: key => saved.get(key) ?? null, setItem: (key, value) => saved.set(key, value) },
    setInterval: run => { tick = run; }, setTimeout: run => timers.push(run), clearTimeout() {},
    fetch: (_url, { signal }) => { requests++; const answer = answers.shift();
      return answer ? Promise.resolve({ ok: true, json: async () => ({ flights: answer }) })
        : new Promise((_, reject) => signal.addEventListener('abort', () => reject(signal.reason))); },
    firebase: { apps: [1], auth: () => ({ currentUser: { getIdToken: async () => 'token' }, onAuthStateChanged: done => { signedIn = done; } }) } });
  context.window = context; vm.runInContext(source, context); signedIn({ uid: 'staff' });
  return { cards, status, timers, tick: () => tick(), requests: () => requests };
}
const flight = { flightNo: 'MU586', flightDate: '27DEC26' };

test('an empty answer does not replace flights already shown today', async () => {
  const view = page([[flight], []]);
  await settle(); assert.equal(view.cards.cards.length, 1);
  view.tick(); await settle();
  assert.equal(view.requests(), 2); assert.equal(view.cards.cards.length, 1); assert.match(view.status.textContent, /^1 flight /);
});
test('a day without flights still says so', async () => {
  const view = page([[]]); await settle();
  assert.match(view.status.textContent, /No LAX departure SY record/);
});
test('a request without an answer ends and the next refresh runs', async () => {
  const view = page([null, [flight]]);
  await settle(); view.tick(); await settle(); assert.equal(view.requests(), 1);
  view.timers[0](); await settle(); assert.match(view.status.textContent, /slow to answer/);
  view.tick(); await settle(); assert.equal(view.requests(), 2); assert.equal(view.cards.cards.length, 1);
});
