const test = require('node:test');
const assert = require('node:assert/strict');
const { bagTagSectionHasSerial, extractPnrRecordsForBagTag, splitPnrAndTicketRecord } = require('../cbsRecordParser');

const records = `2026 September 17, Thursday, 09:05:39
>fb3
PR: MU586/17SEP26*LAX,BN3          PNR RL  QCYXPH
CRS RL  JQHKLC
1. LI/GUOJIE        EA2 BN003  63A    V PVG EDI ASR BAG2/32/0 RN M1/0
   CTC-13651757240-SYSTEM
BAGTAG/5006708023/HRB /5006684563/HRB
I/DL3502/17SEP      BN999         V TUS
ACC TUS100218 EDI-DL/16SEP0703 R63A/T

2026 September 18, Friday, 10:43:43
> FB 77
> PR: MU586/18SEP26*LAX,BN77         PNR RL  PD8MDW
> CRS RL  KV947Y
1. YANG/LINYUE          BN077  40G    S PVG EDI
   CTC-13651757240-SYSTEM
BAGTAG/ LA 183946/PVG / LA 183947/PVG /3781590511/PVG /3781499796/PVG
I/LA602/17SEP       BN999         G SCL
ACC SCL100322 EDI-LA/17SEP1512/T`;

test('extracts only the PNR record containing the numeric interline bag tag', () => {
  const found = extractPnrRecordsForBagTag(records, '684563');
  assert.equal(found.length, 1);
  assert.match(found[0], /LI\/GUOJIE/);
  assert.doesNotMatch(found[0], /YANG\/LINYUE/);
});

test('matches spaced airline tags and MU 781 numeric tags by their last six digits', () => {
  assert.match(extractPnrRecordsForBagTag(records, '183947')[0], /LA 183947/);
  assert.match(extractPnrRecordsForBagTag(records, '590511')[0], /3781590511/);
});

test('does not treat a matching phone or ticket number outside BAGTAG as a bag tag', () => {
  assert.equal(bagTagSectionHasSerial('PR: TEST\nCTC-123684563\nBAGTAG/5006708023/HRB', '684563'), false);
});

test('moves ETKD to TKT and removes PD, PU, and SY command output from PNR', () => {
  const source = `2026 September 18, Friday, 13:01:23
PR: MU583/18SEP26*LAX,BN131 PNR RL QHGVYK
1. LIU/XIAOFENG BN131
BAGTAG/3781764663/LAX /3781426503/LAX
I/MU5442/18SEP BN119 J TFU
2026 September 18, Friday, 13:01:55
>etkd 1
ET PROCESSING IN PROGRESS
ETKD:1
ISSUED BY: CHINA EASTERN AIRLINES
PASSENGER: LIU/XIAOFENG
2026 September 18, Friday, 13:02:00
>pn1
FARE: CNY19300.00
2026 September 18, Friday, 13:02:09
>PD*,EDI,NAPI
PD: MU583
2026 September 18, Friday, 13:02:20
>PU1,PSMEXBG0PCQTQK EDI
PU: MU583
2026 September 18, Friday, 13:02:30
>SY
SY: MU583`;
  const result = splitPnrAndTicketRecord(source);
  assert.match(result.pnr, /BAGTAG\/3781764663/);
  assert.doesNotMatch(result.pnr, />etkd|>PD|>PU1|>SY/i);
  assert.match(result.ticket, />etkd 1[\s\S]*ISSUED BY:[\s\S]*PASSENGER:/i);
  assert.doesNotMatch(result.ticket, />pn1|>PD|>PU1|>SY/i);
});

test('arrival PR headers must match exact flight and operational date', () => {
  const { pnrRecordMatchesFlight } = require('../cbsRecordParser');
  assert.equal(pnrRecordMatchesFlight('PR: MU583/12OCT26*PVG\nBAGTAG/MU000001', ['MU583', 'MU577'], '2026-10-12'), true);
  assert.equal(pnrRecordMatchesFlight('PR: MU577/12OCT26*SHA', ['MU583', 'MU577'], '2026-10-12'), true);
  for (const record of ['PR: MU586/12OCT26*LAX', 'PR: MU578/12OCT26*LAX', 'PR: MU9583/12OCT26*PVG', 'PR: MU583/11OCT26*PVG', 'BAGTAG/MU000001\nI/MU583/12OCT']) {
    assert.equal(pnrRecordMatchesFlight(record, ['MU583', 'MU577'], '2026-10-12'), false);
  }
});

test('pr1pd arrival headers with IPVG suffix match the numeric bag tag and flight date', () => {
  const { pnrRecordMatchesFlight } = require('../cbsRecordParser');
  // Preserve the supplied command/header and BAGTAG structure; omit passenger details.
  const log = `2026 October 12, Monday, 15:19:19
>pr1pd
 PR: MU583/12OCT26IPVG,1PD          PNR RL  SAMPLE
                                    CRS RL  SAMPLE
  1. TEST/PASSENGER       BN088  9H     I LAX ASR BAG2/47/0
CKIN GTWL GYDJ/I/MU5326/12OCT26/J/CAN/SAMPLE
     BAGTAG/3781820272/LAX /3781111492/LAX
      I/MU5326/12OCT      BN163  6L     J CAN
     RES AUTO 11OCT1310                                                        +`;
  const records = extractPnrRecordsForBagTag(log, '111492');
  assert.equal(records.length, 1);
  assert.equal(pnrRecordMatchesFlight(records[0], ['MU583', 'MU577'], '2026-10-12'), true);
  assert.equal(pnrRecordMatchesFlight(records[0], ['MU583', 'MU577'], '2026-10-11'), false);
  assert.equal(pnrRecordMatchesFlight(records[0], ['MU577'], '2026-10-12'), false);
  assert.equal(splitPnrAndTicketRecord(records[0]).ticket, '');
  assert.equal(pnrRecordMatchesFlight('PR: MU577/12OCT26ISHA,1PD', ['MU577'], '2026-10-12'), true);
  for (const letter of 'STVOBR') assert.equal(pnrRecordMatchesFlight(`PR: MU583/12OCT26${letter}PVG,1PD`, ['MU583'], '2026-10-12'), true);
  assert.equal(pnrRecordMatchesFlight('PR: MU583/12OCT26SPVGX,1PD', ['MU583'], '2026-10-12'), false);
  assert.equal(pnrRecordMatchesFlight('PR: MU583/12OCT260IPVG,1PD', ['MU583'], '2026-10-12'), false);
});
