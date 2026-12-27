const test=require('node:test'),assert=require('node:assert/strict'),Database=require('better-sqlite3'),fs=require('node:fs'),{DashboardSySnapshot}=require('../dashboardSySnapshot');
test('dashboard snapshots preload from shared SY, persist by flight/date and never store response permissions',()=>{
 const db=new Database(':memory:');try{const log=fs.readFileSync(require.resolve('./fixtures/flight-selection-supplied.log'),'utf8'),now=()=>Date.parse('2026-10-08T20:00:00Z'),store=new DashboardSySnapshot({db,now});store.updateFromLog(log);let sy=store.get('MU586','08OCT26');assert.equal(sy.flightNo,'MU586');assert.equal(store.get('MU9586','08OCT26'),null);assert.equal(store.get('MU586','09OCT26'),null);store.put({...sy,permissions:{sensitive:true},bagSheet:{found:true}});const reopened=new DashboardSySnapshot({db,now});assert.equal(reopened.get('MU586','08OCT26').permissions,undefined);assert.deepEqual(reopened.get('MU586','08OCT26').bagSheet,{found:true});reopened.updateFromLog(log+'\nUnrelated event');assert.deepEqual(reopened.get('MU586','08OCT26').bagSheet,{found:true});}finally{db.close();}
});
test('the shorter SY/BND copy does not replace one from the complete log',t=>{
 const db=new Database(':memory:');t.after(()=>db.close());const saved=new DashboardSySnapshot({db}),flight={flightNo:'MU586',flightDate:'27DEC26'};
 saved.put({...flight,logSource:'sy-bnd',passengers:1});saved.put({...flight,logSource:'eterm',passengers:300});saved.put({...flight,logSource:'sy-bnd',passengers:2});
 assert.equal(saved.get('MU586','27DEC26').passengers,300);
 saved.put({...flight,logSource:'eterm',passengers:301});assert.equal(saved.get('MU586','27DEC26').passengers,301);
});
