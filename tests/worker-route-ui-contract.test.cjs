// Run with: node --test tests/worker-route-ui-contract.test.cjs
// Frontend syntax and static contract checks; no browser or database is used.
const {test}=require('node:test');
const assert=require('node:assert/strict');
const fs=require('node:fs');
const path=require('node:path');
const vm=require('node:vm');
const root=path.join(__dirname,'..');
const owner=fs.readFileSync(path.join(root,'index.html'),'utf8');
const employee=fs.readFileSync(path.join(root,'employee.html'),'utf8');
function inlineScripts(html){
 return [...html.matchAll(/<script(?:\s[^>]*)?>([\s\S]*?)<\/script>/gi)].map(m=>m[1]);
}
test('both pages have parsable inline JavaScript',()=>{
 for(const [page,html] of [['owner',owner],['employee',employee]]){
  const scripts=inlineScripts(html);
  assert.ok(scripts.length,page+' inline script exists');
  for(const script of scripts)assert.doesNotThrow(()=>new vm.Script(script,{filename:page+'.html'}));
 }
});
test('owner requires a valid preview and owner access before RPC',()=>{
 assert.match(owner,/async function dispatchSaveWorkerRoute\(workerId\)/);
 assert.match(owner,/dispatchWorkerDraftStatus\(workerId\)!==\x27valid\x27/);
 assert.match(owner,/from\(\x27owner_accounts\x27\)/);
 assert.match(owner,/rpc\(\x27green_team_save_worker_route\x27/);
 assert.match(owner,/p_contractor_id:workerId,p_day:day,p_stops:payload/);
});
test('owner confirms saved route against reloaded assignment order',()=>{
 assert.match(owner,/const reloaded=await reload\(\)/);
 assert.match(owner,/expected\.get\(a\.id\)!==a\.route_stop_order/);
});
test('employee route respects worker order with shared fallback',()=>{
 assert.match(employee,/job_assignments\x27\)\.select\(\x27job_id,status,route_stop_order\x27\)/);
 assert.match(employee,/assignmentByJob\.get\(j\.id\)\?\.route_stop_order/);
 assert.match(employee,/My saved stop order:/);
 assert.match(employee,/Shared stop order:/);
});
test('worker exports distinguish unsaved previews and omit financial fields',()=>{
 assert.match(owner,/UNSAVED-PREVIEW/);
 assert.match(owner,/UNSAVED planning preview/);
 const start=owner.indexOf('function dispatchExportWorkerCsv(workerId)');
 const end=owner.indexOf('\nfunction ',start+10);
 assert.ok(start>=0&&end>start);
 const csv=owner.slice(start,end);
 assert.doesNotMatch(csv,/agreed_pay|pay_approved|customer_price|invoice_total/i);
});
