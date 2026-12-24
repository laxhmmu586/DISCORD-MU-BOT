'use strict';
const { test } = require('node:test'), assert = require('node:assert/strict'), fs = require('node:fs'), vm = require('node:vm');
const server = fs.readFileSync('index.js', 'utf8');
const func = name => { const start = server.indexOf(`function ${name}(`); return server.slice(start, server.indexOf('\n}\n', start) + 2); };

test('sending the unload notice changes the revision of the open Bag Room list only', () => {
  const ctx = vm.createContext({ bagRoomUnloadAlertCompleted: new Set(['2026-12-24']), todayIsoUtc: () => '2026-12-24' });
  vm.runInContext(func('withUnloadNoticeState'), ctx);
  const modules = { 'bag-room:open': '7', 'on-hand:open': '7' };
  const sent = ctx.withUnloadNoticeState('9', modules);
  assert.notEqual(sent.revision, '9'); assert.notEqual(sent.modules['bag-room:open'], '7'); assert.equal(sent.modules['on-hand:open'], '7');
  const next = ctx.withUnloadNoticeState('9', modules, '2026-12-25');
  assert.equal(next.revision, '9'); assert.equal(next.modules, modules);
});

test('a failed Gmail lookup is tried again on the next read', async () => {
  let calls = 0;
  const ctx = vm.createContext({ loadBagRoomUnloadAlertStateOnce: async () => {}, bagRoomUnloadAlertCompleted: new Set(), bagRoomUnloadAlertStatusChecked: new Set(),
    bagRoomUnloadNotice: () => ({ subject: 'x' }), persistBagRoomUnloadAlertState: async () => true, todayIsoUtc: () => '2026-12-24',
    hasSentBagRoomUnloadAlertEmail: async () => { if (++calls === 1) throw Error('quota'); return true; } });
  vm.runInContext('async ' + func('bagRoomUnloadNoticeWasSent'), ctx);
  await assert.rejects(ctx.bagRoomUnloadNoticeWasSent(), /quota/);
  assert.equal(await ctx.bagRoomUnloadNoticeWasSent(), true); assert.equal(calls, 2);
});
