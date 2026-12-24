const test=require('node:test'),assert=require('node:assert/strict'),fs=require('node:fs'),path=require('node:path');
const {describeSy}=require('../latestSy');
const SY=['2026 December 23, Wednesday, 05:35:13','>sy',' SY: MU586/23DEC26 LAX/0  OP/NAM','CWT200000 UWT191498 CAW063233 UAW054731 WTN4 KG TCI','777/773L/B7883      GTD/???? POS/GATE BN100 AK00000 CD00000','BDT1045   SD1130   ED1130','CNF/F6J52Y258  CAP/F2J48Y237   AV/F2J24Y163','\ufffdCAT/002/052/250 *** SPML 3CH 1VG 1VO 1VL 1DB *** CREW 32C 61J 74C ***\ufffd','*LAXPVG R001/051/247   C000/024/074  B0051/000936 WCH001','        SB000/000/000  B0000','        SA000/000/001                EXST00/00/00 XCR00/00/00 ZCR00/00/00','        RET001/051/245               CET000/024/074'].join('\n');
test('the owner\'s SY example gives every value on the app\'s SY sheet',()=>{
 assert.deepEqual(describeSy(SY),{flightNo:'MU586',flightDate:'23DEC26',updated:'23DEC26 05:35:13',status:'OP',rk:'CAT/002/052/250 *** SPML 3CH 1VG 1VO 1VL 1DB *** CREW 32C 61J 74C ***',reservation:'R001/051/247',reservationTicketed:'RET001/051/245',checkedIn:'C000/024/074',checkedInTicketed:'CET000/024/074',bags:'B0051/000936',bagPieces:51,bagWeightKg:936,aircraftType:'777-773L',aircraftRegistration:'B7883',gate:'',bdt:'1045',sd:'1130',ed:'1130',wch:'001',inf:'',chd:'',um:''});
});
test('a wrapped RK message is joined and "> " prefixes do not hide the aircraft',()=>{
 const wrapped=SY.replace('CREW 32C 61J 74C ***\ufffd','CREW 32C 61J\n74C**BROKEN61F**').replace('\n777/','\n> 777/').replace('GTD/????','GTD/156').replace('WCH001','UM002 WCH015 I06');
 const sy=describeSy(wrapped);
 assert.equal(sy.rk,'CAT/002/052/250 *** SPML 3CH 1VG 1VO 1VL 1DB *** CREW 32C 61J 74C**BROKEN61F**');
 assert.deepEqual([sy.aircraftRegistration,sy.gate,sy.um,sy.wch,sy.inf],['B7883','156','002','015','06']);
 assert.equal(describeSy(''),null);
});
test('the day store hands over the newest SY of the flight, not BND or an older SY',()=>{
 const Database=require('better-sqlite3'),{FlightDayStore}=require('../flightDayStore'),db=new Database(':memory:');
 try{
  const store=new FlightDayStore({db,now:()=>Date.parse('2026-10-19T23:00:00Z')}),log=fs.readFileSync(path.join(__dirname,'fixtures/boarding-box-bnd-ranges.log'),'utf8');
  store.ingest(log);store.ingest(log.replace(/15:36/g,'15:35').replace('GTD/156','GTD/999'));
  const sy=describeSy(store.sy('MU586'));
  assert.equal(sy.gate,'156');assert.match(sy.updated,/^19OCT26 15:36/);assert.equal(store.sy('MU578'),'');
 }finally{db.close();}
});
