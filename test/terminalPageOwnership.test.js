// Several check-in terminals write their own Eterm log at the same time. A page (>pn) belongs to
// the query of its own terminal, even when another terminal ran a query in between. All data here is made up.
const test = require('node:test');
const assert = require('node:assert/strict');
const { findSYInfo } = require('../syParser');
const { scopedLog, FILE_BOUNDARY } = require('../flightContext');

const at = (time) => `2026 October 16, Friday, ${time}\n`;
const sy = `${at('08:00:00')}>sy
SY: MU586/16OCT26 LAX/0 CI0700/NAM
777/773L/B0000 GTD/134 POS/GATE BN299 AK00000 CD00000
BDT1145 SD1230 ED1230 CI0700
`;
const fb = (time, bn, name, seat, ticket) => `${at(time)}>fb${bn}
 PR: MU586/16OCT26*LAX,BN${bn}      PNR RL  TEST01
  1. ${name}    BN${bn}  ${seat}    S PVG ASR FBA/2PC
                                     ET TKNE/${ticket}/1
 PAXLST   :${name}/                                                    +
`;
const page = (time) => `${at(time)}>pn
CKIN GE
     BAGTAG/3000000001/PVG
     API LAX00000 AGT00000/16OCT0700/P1
`;
// A PD list shortens names ("+") and shows no ticket numbers.
const pd = (time, line) => `${at(time)}>pd*,ckin/nbrd
 PD: MU586/16OCT26*LAX,CKIN/NBRD                                         OP/NAM
  1. 1${line}
      CKIN NBRD VISA                                                      +
`;
const byBn = (log) => {
  const sy = findSYInfo(log, '16OCT26', { preferredFlightNo: 'MU586', strictPreferredFlight: true });
  return Object.fromEntries(sy.bnAudit.map((row) => [row.bn, row]));
};
const scoped = (...files) => byBn(scopedLog(files.join(FILE_BOUNDARY), 'MU586', '16OCT26'));
const desk1 = sy + fb('09:00:00', '107', 'SAMPLE/ALPHA', '38B', '7810000000001') + page('09:00:10');

for (const [label, line] of [
  ['with a boarding number', 'EXAMPLE/BRA+        BN214  1A    A PVG FBA/2PC ET'],
  ['without a boarding number', 'EXAMPLE/BRA+        R61A    S PVG FBA/2PC ET'],
]) {
  test(`a page keeps its passenger when another terminal lists someone ${label}`, () => {
    const { 107: row } = scoped(desk1, pd('09:00:05', line));
    assert.equal(row.passengerRecord.name, 'SAMPLE/ALPHA');
    assert.equal(row.passengerRecord.seat, '38B');
    assert.equal(row.passengerRecord.ticketNo, '7810000000001');
    assert.equal(row.tkStatus, 'pass');
    assert.deepEqual(row.passengerRecord.bagtags, ['3000000001/PVG']);
    assert.deepEqual(row.passengerRecord.gateComments, []);
  });
}

test('a page of another terminal adds nothing to the passenger shown before it', () => {
  const list = pd('08:59:00', 'EXAMPLE/BRA+        BN214  1A    A PVG FBA/2PC ET')
    + `${at('09:00:05')}>pn\n PD: MU586/16OCT26*LAX,CKIN/NBRD      OP/NAM-\n  2. 1EXAMPLE/CHA+   BN215  2A   A PVG WCHC\n      CKIN NBRD DOCS\n      BAGTAG/3000000009/PVG\n`;
  const { 107: row } = scoped(desk1, list);
  assert.deepEqual(row.passengerRecord.gateComments, []);
  assert.deepEqual(row.passengerRecord.specialServices, []);
  assert.deepEqual(row.passengerRecord.bagtags, ['3000000001/PVG']);
});

test('two passengers opened on two terminals keep their own pages', () => {
  const desk2 = fb('09:00:05', '214', 'EXAMPLE/BRAVO', '1A', '7810000000002')
    + `${at('09:00:15')}>pn\n     BAGTAG/3000000002/PVG\n`;
  const rows = scoped(desk1, desk2);
  assert.deepEqual(rows[107].passengerRecord.bagtags, ['3000000001/PVG']);
  assert.deepEqual(rows[214].passengerRecord.bagtags, ['3000000002/PVG']);
  assert.equal(rows[214].passengerRecord.name, 'EXAMPLE/BRAVO');
});

test('a page without its query is not added to another terminal\'s passenger', () => {
  const orphan = `${at('09:00:05')}>pn\n PD: MU586/16OCT26*LAX,CKIN/NBRD      OP/NAM-\n      CKIN NBRD DOCS\n`;
  assert.deepEqual(scoped(desk1, orphan)[107].passengerRecord.gateComments, []);
});

test('a passenger page after a list is not read as the first person of that list', () => {
  // One log without terminal boundaries: the header of the page itself tells who it is about.
  const log = sy + fb('09:00:00', '107', 'SAMPLE/ALPHA', '38B', '7810000000001')
    + pd('09:00:05', 'EXAMPLE/BRA+        BN214  1A    A PVG FBA/2PC ET')
    + page('09:00:10').replace('>pn\n', '>pn\n PR: MU586/16OCT26*LAX,BN107      PNR RL  TEST01\n');
  const row = byBn(log)[107];
  assert.equal(row.passengerRecord.name, 'SAMPLE/ALPHA');
  assert.equal(row.passengerRecord.ticketNo, '7810000000001');
});
