const {test}=require('node:test'),assert=require('node:assert/strict'),vm=require('node:module');
const sample=require('./seatMapSample'),{SEATS}=require('../seatRequests'),BOUNDARY='\n\u241eMUFC_FILE_BOUNDARY\u241e\n';
// The Core file stands beside flight-context.js only in the installed app; only the file boundary is needed here.
const load=vm._load;vm._load=(name,...rest)=>name==='./flight-context'?{FILE_BOUNDARY:BOUNDARY}:load(name,...rest);
const {findSeatMap,createSeatMap}=require('../scripts/desktop-3.0.0/core/seat-map');vm._load=load;

test('every seat of the 777-300ER is read by its column, with LAKE\'s meaning',()=>{
 const {at,seats}=findSeatMap(sample('02JAN27'),'MU586','02JAN27');
 assert.equal(at,'2027-01-02 06:06:39');assert.deepEqual(Object.keys(seats).sort(),[...SEATS].sort());
 assert.deepEqual(['1A','2A','6A','7A','20L','31D','44B','32A','37A','74A','63B'].map(seat=>seats[seat]),['free','locked','occupied','assigned','free','locked','assigned','locked','free','free','assigned']);
 assert.equal(findSeatMap(sample('02JAN27','06:00:00',{2:'R'}),'MU586','02JAN27').seats['2A'],'R','an unexplained symbol is not guessed');
});
test('the newest map of the flight and day counts, from whatever terminal',()=>{
 const log=[sample('02JAN27','09:00:00',{6:'X'}),sample('02JAN27','08:00:00',{6:'*'})+sample('02JAN27','10:00:00',{6:'V'},'MU578')+sample('03JAN27','11:00:00',{6:'V'})].join(BOUNDARY);
 assert.deepEqual([findSeatMap(log,'MU586','02JAN27').seats['6A'],findSeatMap(log,'MU586','02JAN27').at],['locked','2027-01-02 09:00:00']);
 assert.equal(findSeatMap(log,'MU9586','02JAN27'),null);assert.equal(findSeatMap('','MU586','02JAN27'),null);
 const later=sample('02JAN27','09:30:00',{6:'*'}),after=text=>{const map=findSeatMap(log+BOUNDARY+text,'MU586','02JAN27');return [map.at.slice(11),map.seats['6L'],map.seats['6A'],map.seats['61F']];},old=['09:00:00','locked','locked','occupied'];
 assert.deepEqual(after(later),['09:30:00','free','free','occupied']);
 assert.deepEqual(after(later.split('\n').slice(0,9).join('\n')),old,'a screen that was cut off');
 assert.deepEqual(after(later.replace('X.V*.$VVV.V..','2 0 1 3SIGNED')),old,'other output over the map');
 assert.deepEqual(after(later.replace('F6J52Y258','J28W28Y305')),old,'another aircraft');
 // SED: business class alone, moved to the left, with the seat letters in the same column.
 const lines=later.split('\n'),business=[...lines.slice(0,2),lines[2].replace('/*','/D'),...lines.slice(3).map((line,at)=>at>1&&!/^[LR]/.test(line)?line:(at>1?line[0]:' ')+line.slice(9,29))].join('\n');
 assert.deepEqual(after(business),['09:30:00','free','free','occupied']);assert.equal(Object.keys(findSeatMap(business,'MU586','02JAN27').seats).length,52);
 assert.ok(findSeatMap(sample('02JAN27').replace('/02JAN27/','/02JAN/'),'MU586','02JAN27'),'a header without the year');
});
test('the logs are read again only after a change, and an archive is used for an older day',async()=>{
 let reads=0,signature='1';const store={signature:async day=>{if(day)throw Error('No history folder');return signature;},read:async()=>{reads++;return sample('02JAN27');}},seatMap=createSeatMap(store);
 await seatMap('MU586','02JAN27');await seatMap('MU586','02JAN27');assert.equal(reads,1);signature='2';await seatMap('MU586','02JAN27');assert.equal(reads,2);
 assert.deepEqual(await seatMap('MU586','03JAN27'),{map:null});await assert.rejects(seatMap('<b>','02JAN27'),/Select a flight/);
 const old=createSeatMap({signature:async day=>day||'',read:async day=>day?sample('01JAN27'):''});assert.equal((await old('MU586','01JAN27')).map.at,'2027-01-01 06:06:39');
});
