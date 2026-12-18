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
function inlineVisitPhotos(html){
 return html.replace('<script src="visit-photo.js"></script>',()=>'<script>'+fs.readFileSync(path.join(root,'visit-photo.js'),'utf8')+'</script>');
}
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
 assert.match(owner,/a\.route_stop_order!==target\.order/);
 assert.match(owner,/\.in\('id',assignmentIds\)/);
});
test('employee route respects worker order with shared fallback',()=>{
 assert.ok(employee.includes("readWorkerAssignments('id,job_id,status,route_stop_order')"));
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

test('employee route sorting isolates two workers on the same jobs',()=>{
 const begin=employee.indexOf(' const rank=j=>');
 const end=employee.indexOf(' const byId=new Map(props.map',begin);
 assert.ok(begin>=0&&end>begin,'route ranking code located');
 const source=employee.slice(begin,end);
 const sort=new Function('assignmentByJob','jobs',source+'; return orderedJobs.map(j=>j.id);');
 const jobs=[
  {id:'A',route_stop_order:1},
  {id:'B',route_stop_order:2},
  {id:'C',route_stop_order:null}
 ];
 const workerOne=new Map([
  ['A',{route_stop_order:2}],['B',{route_stop_order:1}],['C',{route_stop_order:3}]
 ]);
 const workerTwo=new Map([
  ['A',{route_stop_order:1}],['B',{route_stop_order:3}],['C',{route_stop_order:2}]
 ]);
 assert.deepEqual(sort(workerOne,jobs),['B','A','C']);
 assert.deepEqual(sort(workerTwo,jobs),['A','C','B']);
 assert.deepEqual(sort(new Map(),jobs),['A','B','C']);
});
test('worker-specific saved order precedes shared fallback and missing orders',()=>{
 const begin=employee.indexOf(' const rank=j=>');
 const end=employee.indexOf(' const byId=new Map(props.map',begin);
 assert.ok(begin>=0&&end>begin);
 const sort=new Function('assignmentByJob','jobs',employee.slice(begin,end)+'; return orderedJobs.map(j=>j.id);');
 const jobs=[{id:'missing',route_stop_order:null},{id:'shared',route_stop_order:1},{id:'own',route_stop_order:50}];
 const assignments=new Map([['own',{route_stop_order:1}]]);
 assert.deepEqual(sort(assignments,jobs),['own','shared','missing']);
});

test('unsaved route drafts reject assignment and order changes',()=>{
 const begin=owner.indexOf('function dispatchWorkerDraftStatus(workerId)');
 const end=owner.indexOf('\nfunction dispatchWorkerRouteJobs(workerId)',begin);
 assert.ok(begin>=0&&end>begin);
 const check=new Function('workerId','dispatchWorkerDrafts','dispatchWorkerDraftSnapshots','dispatchWorkerDraftKey','dispatchWorkerSavedJobs','dbAssignments','jobs',owner.slice(begin,end)+';return dispatchWorkerDraftStatus(workerId);');
 const assignments=[{id:'assignment-1',job_id:'job-1',contractor_id:'worker-1',status:'offered',route_stop_order:null}];
 const jobs=[{id:'job-1',scheduled_date:'2026-12-13',route_stop_order:1}];
 const snapshot=[{job_id:'job-1',assignment_id:'assignment-1',status:'offered',route_stop_order:null,shared_order:1,scheduled_date:'2026-12-13'}];
 const run=()=>check('worker-1',{'day|worker-1':['job-1']},{'day|worker-1':snapshot},()=> 'day|worker-1',()=>jobs,assignments,jobs);
 assert.equal(run(),'valid');
 assignments[0].status='accepted';
 assert.equal(run(),'stale');
 assignments[0].status='offered';
 assignments[0].route_stop_order=2;
 assert.equal(run(),'stale');
 assignments[0].route_stop_order=null;
 jobs[0].route_stop_order=2;
 assert.equal(run(),'stale');
 jobs[0].route_stop_order=1;
 assignments[0].id='replacement-assignment';
 assert.equal(run(),'stale');
});

test('route save checks all day jobs without truncating worker history',()=>{
 const begin=owner.indexOf('async function dispatchSaveWorkerRoute(workerId)');
 const end=owner.indexOf('\nasync function dispatchCopyWorkerRoute(workerId)',begin);
 assert.ok(begin>=0&&end>begin);
 const save=owner.slice(begin,end);
 assert.match(save,/\.range\(offset,offset\+499\)/);
 assert.match(save,/\.order\('id',\{ascending:true\}\)/);
 assert.match(save,/\.in\('job_id',batch\)/);
 assert.match(save,/offset\+=200/);
 assert.doesNotMatch(save,/\.eq\('contractor_id',workerId\);/);
});

test('worker route save rejects fresh assignment status or worker changes',()=>{
 const begin=owner.indexOf('async function dispatchSaveWorkerRoute(workerId)');
 const end=owner.indexOf('async function dispatchCopyWorkerRoute(workerId)',begin);
 assert.ok(begin>=0&&end>begin);
 const save=owner.slice(begin,end);
 assert.match(save,/select\('id,job_id,contractor_id,status,route_stop_order'\)/);
 assert.match(save,/now\.status!==a\.status/);
 assert.match(save,/now\.contractor_id!==a\.contractor_id/);
 assert.match(save,/dispatchWorkerDraftStatus\(workerId\)!=='valid'\)throw Error/);
 assert.ok(save.indexOf('now.status!==a.status')<save.indexOf("client.rpc('green_team_save_worker_route'"),'fresh status verified before RPC');
});

test('atomic route request includes current assignment status',()=>{
 const begin=owner.indexOf('async function dispatchSaveWorkerRoute(workerId)');
 const end=owner.indexOf('async function dispatchCopyWorkerRoute(workerId)',begin);
 const save=owner.slice(begin,end);
 assert.match(save,/expected_status:a\.status/);
 assert.match(save,/now\.status!==a\.status/);
});

test('route save aborts when selected day or owner session changes during network checks',()=>{
 const begin=owner.indexOf('async function dispatchSaveWorkerRoute(workerId)');
 const end=owner.indexOf('async function dispatchCopyWorkerRoute(workerId)',begin);
 assert.ok(begin>=0&&end>begin);
 const save=owner.slice(begin,end);
 assert.match(save,/assignmentDate!==day\|\|session\?\.user\?\.id!==owner\.data\.user_id/);
 assert.ok(save.indexOf('assignmentDate!==day')<save.indexOf("client.rpc('green_team_save_worker_route'"));
});

test('route save rejects reordered draft during asynchronous verification',()=>{
 const begin=owner.indexOf('async function dispatchSaveWorkerRoute(workerId)');
 const end=owner.indexOf('async function dispatchCopyWorkerRoute(workerId)',begin);
 assert.ok(begin>=0&&end>begin);
 const save=owner.slice(begin,end);
 assert.match(save,/const latestRouteIds=dispatchWorkerRouteJobs\(workerId\)\.map\(j=>j\.id\)/);
 assert.match(save,/route\.some\(\(j,i\)=>j\.id!==latestRouteIds\[i\]\)/);
 assert.ok(save.indexOf('const latestRouteIds=')<save.indexOf("client.rpc('green_team_save_worker_route'"));
});

test('post-save verification does not depend on capped dashboard assignment cache',()=>{
 const begin=owner.indexOf('async function dispatchSaveWorkerRoute(workerId)');
 const end=owner.indexOf('async function dispatchCopyWorkerRoute(workerId)',begin);
 const save=owner.slice(begin,end);
 assert.match(save,/for\(let offset=0;offset<snapshot\.length;offset\+=200\)/);
 assert.match(save,/\.in\('id',assignmentIds\)/);
 assert.match(save,/a\.contractor_id!==workerId/);
 assert.match(save,/a\.route_stop_order!==target\.order/);
 assert.doesNotMatch(save,/const confirmed=dbAssignments\.filter/);
});

test('verified route save reconciles cache and warns when reload omits assignments',()=>{
 const begin=owner.indexOf('async function dispatchSaveWorkerRoute(workerId)');
 const end=owner.indexOf('async function dispatchCopyWorkerRoute(workerId)',begin);
 assert.ok(begin>=0&&end>begin);
 const save=owner.slice(begin,end);
 assert.match(save,/const verifiedById=new Map\(confirmed\.map\(a=>\[a\.id,a\]\)\)/);
 assert.match(save,/route_stop_order:verified\.route_stop_order/);
 assert.match(save,/visibleCount!==confirmed\.length/);
 assert.match(save,/Refresh the date view before further editing/);
});

test('route verification precedes refresh and distinguishes refresh failure from save failure',()=>{
 const begin=owner.indexOf('async function dispatchSaveWorkerRoute(workerId)');
 const end=owner.indexOf('async function dispatchCopyWorkerRoute(workerId)',begin);
 assert.ok(begin>=0&&end>begin);
 const save=owner.slice(begin,end);
 assert.ok(save.indexOf("select('id,job_id,contractor_id,route_stop_order').in('id',assignmentIds)")<save.indexOf('const reloaded=await reload()'));
 assert.match(save,/Saved and independently verified/);
 assert.match(save,/dashboard refresh failed/);
 assert.match(save,/Reload the page before editing routes again/);
});

test('interrupted verification after successful RPC blocks blind route retry',()=>{
 const begin=owner.indexOf('async function dispatchSaveWorkerRoute(workerId)');
 const end=owner.indexOf('async function dispatchCopyWorkerRoute(workerId)',begin);
 const save=owner.slice(begin,end);
 assert.match(save,/let rpcSaved=false/);
 assert.match(save,/rpcSaved=true/);
 assert.match(save,/if\(rpcSaved\)/);
 assert.match(save,/assignmentReady=false/);
 assert.match(save,/Do not retry the save blindly/);
 assert.ok(save.indexOf('rpcSaved=true')<save.indexOf('const confirmed=[]'));
});

test('uncertain RPC outcome disables route edits until assignments refresh',()=>{
 const begin=owner.indexOf('async function dispatchSaveWorkerRoute(workerId)');
 const end=owner.indexOf('async function dispatchCopyWorkerRoute(workerId)',begin);
 const save=owner.slice(begin,end);
 assert.match(save,/let rpcAttempted=false/);
 assert.match(save,/rpcAttempted=true/);
 assert.match(save,/else if\(rpcAttempted\)/);
 assert.match(save,/Route save outcome is uncertain/);
 assert.match(save,/Do not retry blindly/);
 assert.ok(save.indexOf('rpcAttempted=true')<save.indexOf("client.rpc('green_team_save_worker_route'"));
});

test('owner loads every assignment page and retains missing-column fallback',()=>{
 const begin=owner.indexOf('async function loadRealAssignments()');
 const end=owner.indexOf('\nasync function ',begin+10);
 const load=owner.slice(begin,end<0?undefined:end);
 assert.match(load,/for\(let offset=0;;offset\+=500\)/);
 assert.match(load,/\.order\('id',\{ascending:true\}\)\.range\(offset,offset\+499\)/);
 assert.match(load,/if\(\(page\.data\|\|\[\]\)\.length<500\)break/);
 assert.match(load,/readAssignmentPages\('id,job_id,contractor_id,status,accepted_at'\)/);
 assert.match(load,/if\(a\.error\)/);
});

test('owner reload paginates every core collection with stable sort and fails closed',()=>{
 const begin=owner.indexOf('async function reload(){');
 const end=owner.indexOf('\nfunction nameFor(',begin);
 const reload=owner.slice(begin,end);
 assert.match(reload,/async function readAllRows\(table,columns,sortColumn,sortOptions\)/);
 assert.match(reload,/for\(let offset=0;;offset\+=500\)/);
 assert.match(reload,/\.order\(sortColumn,sortOptions\)\.order\('id',\{ascending:true\}\)\.range\(offset,offset\+499\)/);
 assert.match(reload,/if\(page\.error\)return \{error:page\.error,data:\[\]\}/);
 for(const table of ['customers','properties','jobs','recurring_services']){
  assert.ok(reload.includes("readAllRows('"+table+"'"),table+' must be paginated');
 }
 assert.doesNotMatch(reload,/\.limit\(1000\)/);
});

test('dashboard pagination actually combines pages and propagates page errors',async()=>{
 const begin=owner.indexOf('async function readAllRows(');
 const end=owner.indexOf('\n const queries=await Promise.all',begin);
 assert.ok(begin>=0&&end>begin);
 const source=owner.slice(begin,end);
 async function run(pages){
  const calls=[];
  const client={from(table){
   const query={
    select(columns){calls.push({table,columns});return this},
    order(column,options){calls.push({order:column,options});return this},
    async range(start,end){calls.push({start,end});return pages.shift()||{data:[]}}
   };
   return query;
  }};
  const readAllRows=vm.runInNewContext('('+source.replace(/^async function readAllRows/,'async function')+')',{client});
  const result=await readAllRows('jobs','id','scheduled_date',{ascending:true});
  return {result,calls};
 }
 const first=Array.from({length:500},(_,i)=>({id:String(i)}));
 const second=[{id:'500'},{id:'501'}];
 const good=await run([{data:first},{data:second}]);
 assert.equal(good.result.data.length,502);
 assert.deepEqual(good.calls.filter(c=>c.start!==undefined).map(c=>[c.start,c.end]),[[0,499],[500,999]]);
 const bad=await run([{data:first},{error:{message:'Page two failed'}}]);
 assert.equal(bad.result.error.message,'Page two failed');
 assert.equal(bad.result.data.length,0,'partial data must never be treated as complete');
});

test('owner pay metadata is paginated and incomplete joins block assignment readiness',()=>{
 const begin=owner.indexOf('async function loadRealAssignments()');
 const end=owner.indexOf('\nasync function ',begin+10);
 const load=owner.slice(begin,end<0?undefined:end);
 assert.match(load,/client\.rpc\('green_team_owner_assignment_pay'\)\.order\('id',\{ascending:true\}\)\.range\(offset,offset\+499\)/);
 assert.match(load,/payRows\.push\(\.\.\.\(page\.data\|\|\[\]\)\)/);
 assert.match(load,/a\.data\.some\(row=>!payById\.has\(row\.id\)\)/);
 assert.match(load,/Owner assignment pay is incomplete/);
});

test('employee portal paginates worker assignments without dropping older routes',()=>{
 const begin=employee.indexOf('async function readWorkerAssignments(');
 const end=employee.indexOf('\n let assignmentResult=',begin);
 const code=employee.slice(begin,end);
 assert.ok(begin>=0&&end>begin);
 assert.match(code,/for\(let offset=0;;offset\+=500\)/);
 assert.match(code,/\.eq\('contractor_id',workerId\)\.order\('id',\{ascending:true\}\)\.range\(offset,offset\+499\)/);
 assert.match(code,/if\(page\.error\)return \{data:\[\],error:page\.error\}/);
 assert.match(employee,/readWorkerAssignments\('id,job_id,status,route_stop_order'\)/);
 assert.match(employee,/readWorkerAssignments\('id,job_id,status'\)/);
});

test('employee route batches historical job IDs and property addresses safely',()=>{
 assert.match(employee,/for\(let i=0;i<ids\.length;i\+=100\)/);
 assert.match(employee,/\.in\('id',ids\.slice\(i,i\+100\)\)/);
 assert.match(employee,/for\(let i=0;i<propIds\.length;i\+=100\)/);
 assert.match(employee,/\.in\('id',propIds\.slice\(i,i\+100\)\)/);
 assert.match(employee,/if\(result\.error\)return status\('Could not load jobs:/);
 assert.match(employee,/if\(result\.error\)return status\('Could not load job addresses:/);
});

test('employee status history loads all pages and keeps newest event per job',()=>{
 const begin=employee.indexOf(' // Read complete activity history in bounded pages.');
 const end=employee.indexOf(' const counts=',begin);
 const code=employee.slice(begin,end);
 assert.ok(begin>=0&&end>begin);
 assert.match(code,/for\(let i=0;i<jobs\.length;i\+=100\)/);
 assert.match(code,/for\(let offset=0;;offset\+=500\)/);
 assert.match(code,/\.order\('created_at',\{ascending:false\}\)\.order\('id',\{ascending:false\}\)\.range\(offset,offset\+499\)/);
 assert.match(code,/if\(!latest\.has\(a\.job_id\)\)latest\.set\(a\.job_id,a\.event_type\)/);
 assert.match(code,/if\(page\.error\)return status\('Could not load job activity:/);
});

test('employee cancels stale assignment pagination after date or identity change',()=>{
 const begin=employee.indexOf('async function readWorkerAssignments(');
 const end=employee.indexOf('\n let assignmentResult=',begin);
 const code=employee.slice(begin,end);
 assert.ok(begin>=0&&end>begin);
 assert.match(code,/if\(request!==routeRequest\|\|employee\?\.id!==workerId\|\|\$\('date'\)\.value!==date\)return \{data:\[\],stale:true,error:null\}/);
 assert.ok(employee.includes('if(assignmentResult.stale)return;'));
});

test('employee ignores malformed assignment rows before building job ID queries',()=>{
 assert.match(employee,/visibleAssignments=\(assignments\|\|\[\]\)\.filter\(a=>a\.job_id&&/);
 assert.match(employee,/const ids=\[\.\.\.new Set\(visibleAssignments\.map\(a=>a\.job_id\)\)\]/);
});

test('owner crew roster pagination retains all active workers',()=>{
 const begin=owner.indexOf('async function loadRealAssignments()');
 const end=owner.indexOf('\nasync function ',begin+10);
 const load=owner.slice(begin,end<0?undefined:end);
 assert.match(load,/client\.from\('contractors'\)\.select\('id,name,active,user_id'\)\.eq\('active',true\)\.order\('id',\{ascending:true\}\)\.range\(offset,offset\+499\)/);
 assert.match(load,/contractorRows\.push\(\.\.\.\(page\.data\|\|\[\]\)\)/);
 assert.match(load,/dbContractors=contractorRows/);
});

test('employee pagination executes across 500-row boundary and rejects stale requests',async()=>{
 const begin=employee.indexOf('async function readWorkerAssignments(');
 const end=employee.indexOf('\n let assignmentResult=',begin);
 assert.ok(begin>=0&&end>begin);
 const source=employee.slice(begin,end);
 async function execute(pages,staleAfterFirst=false,changeDate=false){
  const workerId='worker-1',employee={id:workerId},request=1,calls=[];
  const date='2026-12-13',field={value:date};
  const context={workerId,employee,request,routeRequest:1,date,$:()=>field};
  const db={from(table){
   assert.equal(table,'job_assignments');
   return {select(){return this},eq(field,value){assert.equal(field,'contractor_id');assert.equal(value,workerId);return this},order(){return this},
    async range(start,end){calls.push([start,end]);const page=pages.shift();if(staleAfterFirst)context.routeRequest=2;if(changeDate)field.value='2026-12-14';return page;}
   };
  }};
  context.db=db;
  const read=vm.runInNewContext('('+source.replace(/^async function readWorkerAssignments/,'async function')+')',context);
  return {result:await read('job_id,status'),calls};
 }
 const first=Array.from({length:500},(_,i)=>({job_id:String(i),status:'assigned'}));
 const good=await execute([{data:first},{data:[{job_id:'500',status:'accepted'}]}]);
 assert.equal(good.result.data.length,501);
 assert.deepEqual(good.calls,[[0,499],[500,999]]);
 const bad=await execute([{data:first},{error:{message:'Second page unavailable'}}]);
 assert.equal(bad.result.error.message,'Second page unavailable');
 assert.equal(bad.result.data.length,0);
 const stale=await execute([{data:first}],true);
 assert.equal(stale.result.stale,true);
 assert.equal(stale.calls.length,1);
 const changedDate=await execute([{data:first}],false,true);
 assert.equal(changedDate.result.stale,true);
 assert.equal(changedDate.calls.length,1);
});

test('employee activity preflight rejects stale date and route before insert',()=>{
 const begin=employee.indexOf("$('stops').addEventListener('click',async e=>");
 const end=employee.indexOf("\n$('printRoute').addEventListener",begin);
 assert.ok(begin>=0&&end>begin);
 const code=employee.slice(begin,end);
 assert.match(code,/selectedDate=\$\('date'\)\.value,request=routeRequest/);
 const guard="if(employee?.id!==workerId||$('date').value!==selectedDate||routeRequest!==request)return;";
 assert.ok(code.includes(guard));
 assert.ok(code.indexOf(guard)<code.indexOf("db.rpc('green_team_record_worker_activity',"));
});

test('employee activity save ignores late responses after route switch',()=>{
 const begin=employee.indexOf("$('stops').addEventListener('click',async e=>");
 const end=employee.indexOf("\n$('printRoute').addEventListener",begin);
 const code=employee.slice(begin,end);
 const insert=code.indexOf("db.rpc('green_team_record_worker_activity',");
 const guard="if(employee?.id!==workerId||$('date').value!==selectedDate||routeRequest!==request)return;";
 assert.ok(insert>=0);
 assert.ok(code.indexOf(guard,insert)>insert);
 assert.match(code,/catch\(err\)\{if\(employee\?\.id===workerId&&\$\('date'\)\.value===selectedDate&&routeRequest===request\)status/);
});

test('employee activity confirmations verify route identity after refresh',()=>{
 const begin=employee.indexOf("$('stops').addEventListener('click',async e=>");
 const end=employee.indexOf("\n$('printRoute').addEventListener",begin);
 const code=employee.slice(begin,end);
 const guard="await loadRoute();if(employee?.id!==workerId||$('date').value!==selectedDate)return;";
 assert.equal(code.split(guard).length-1,3);
 assert.match(code,/status\('Saved '\+eventType\+' activity for your job\.'\)/);
});

test('employee cannot record work from a route loaded for another date',()=>{
 const begin=employee.indexOf("$('stops').addEventListener('click',async e=>");
 const end=employee.indexOf("\n$('printRoute').addEventListener",begin);
 const code=employee.slice(begin,end);
 const guard="loadedRouteDate!==selectedDate";
 assert.ok(code.includes(guard));
 assert.ok(code.indexOf(guard)<code.indexOf("confirm('Record "));
 assert.ok(code.indexOf(guard)<code.indexOf("db.rpc('green_team_record_worker_activity',"));
});

test('employee rechecks active assignment before recording job activity',()=>{
 const begin=employee.indexOf("$('stops').addEventListener('click',async e=>");
 const end=employee.indexOf("\n$('printRoute').addEventListener",begin);
 const code=employee.slice(begin,end);
 const verify=code.indexOf("db.from('job_assignments').select('status').eq('contractor_id',workerId).eq('job_id',jobId)");
 const insert=code.indexOf("db.rpc('green_team_record_worker_activity',");
 assert.ok(verify>=0&&insert>verify);
 const guard=code.indexOf("if(!currentAssignment?.some(row=>['assigned','accepted'].includes(String(row.status||'').trim().toLowerCase())))",verify);
 assert.ok(guard>verify&&guard<insert);
 assert.ok(code.indexOf('if(assignmentError)',verify)>verify&&code.indexOf('if(assignmentError)',verify)<insert);
});

test('employee verifies job still belongs to selected date before logging work',()=>{
 const begin=employee.indexOf("$('stops').addEventListener('click',async e=>");
 const end=employee.indexOf("\n$('printRoute').addEventListener",begin);
 const code=employee.slice(begin,end);
 const assignment=code.indexOf("db.from('job_assignments').select('status')");
 const scheduled=code.indexOf("db.from('jobs').select('id,status').eq('id',jobId).eq('scheduled_date',selectedDate).limit(1)");
 const insert=code.indexOf("db.rpc('green_team_record_worker_activity',");
 assert.ok(assignment>=0&&scheduled>assignment&&insert>scheduled);
 assert.ok(code.indexOf('if(jobError)',scheduled)<insert);
 assert.ok(code.indexOf('if(!scheduledJob?.length)',scheduled)<insert);
});

test('invalid route date clears stale stops and disables print before returning',()=>{
 const begin=employee.indexOf('async function loadRoute(){');
 const end=employee.indexOf('async function readWorkerAssignments(',begin);
 const code=employee.slice(begin,end);
 assert.ok(begin>=0&&end>begin);
 const clear=code.indexOf("$('stops').textContent=''");
 const validation=code.indexOf("return status('Choose a valid date.',true)");
 assert.ok(clear>=0&&validation>clear);
 assert.ok(code.indexOf("$('printRoute').disabled=true")<validation);
 assert.ok(code.indexOf('loadedRouteDate=null')<validation);
});

test('empty employee route records selected date but keeps printing disabled',()=>{
 const begin=employee.indexOf('if(!ids.length){');
 const end=employee.indexOf('\n // Split large historical',begin);
 const code=employee.slice(begin,end);
 assert.ok(begin>=0&&end>begin);
 assert.match(code,/loadedRouteDate=date/);
 assert.match(code,/\$\('printedDate'\)\.textContent='· '\+date/);
 const routeStart=employee.indexOf('async function loadRoute(){');
 assert.ok(employee.slice(routeStart,begin).includes("$('printRoute').disabled=true"));
 assert.ok(!code.includes("$('printRoute').disabled=false"));
});

test('employee date validation rejects nonexistent calendar dates',()=>{
 const begin=employee.indexOf('async function loadRoute(){');
 const end=employee.indexOf('async function readWorkerAssignments(',begin);
 const code=employee.slice(begin,end);
 assert.match(code,/Date\.parse\(date\)/);
 assert.match(code,/new Date\(date\)\.toISOString\(\)\.slice\(0,10\)!==date/);
 const valid=date=>/^\d{4}-\d{2}-\d{2}$/.test(date)&&Number.isFinite(Date.parse(date))&&new Date(date).toISOString().slice(0,10)===date;
 assert.equal(valid('2028-02-29'),true);
 assert.equal(valid('2027-02-29'),false);
 assert.equal(valid('2026-13-01'),false);
 assert.equal(valid('2026-12-13'),true);
});

test('employee route summary separates actionable, completed and offered stops',()=>{
 const begin=employee.indexOf('const assignedCount=orderedJobs.filter(');
 const end=employee.indexOf("status('Route loaded · '+orderedJobs.length",begin);
 const code=employee.slice(begin,end);
 assert.ok(begin>=0&&end>begin);
 assert.match(code,/actionable\.has\(j\.id\)/);
 assert.match(code,/latest\.get\(j\.id\)==='completed'/);
 assert.match(code,/canceledCount=orderedJobs\.filter/);
 assert.match(code,/offeredCount=orderedJobs\.length-assignedCount-canceledCount/);
 assert.match(code,/\$\('routeSummary'\)\.textContent=/);
});

test('employee activity insert requires the stop to remain visible on the route',()=>{
 const begin=employee.indexOf("$('stops').addEventListener('click',async e=>");
 const code=employee.slice(begin);
 const guard=code.indexOf("querySelectorAll('button[data-job]')].some(x=>x.dataset.job===jobId)");
 const insert=code.indexOf("db.rpc('green_team_record_worker_activity',");
 assert.ok(guard>=0&&insert>guard);
 assert.ok(code.slice(guard,insert).includes("await loadRoute()"));
});

test('canceled jobs cannot be acted on and are clearly labeled',()=>{
 const removal=employee.indexOf("for(const j of jobs)if(['cancelled','canceled'].includes");
 const rendering=employee.indexOf("$('stops').innerHTML=orderedJobs.map");
 assert.ok(removal>=0&&rendering>removal);
 assert.ok(employee.slice(removal,rendering).includes('actionable.delete(j.id)'));
 assert.match(employee,/Canceled · Work activity is disabled for this stop/);
 const activity=employee.slice(employee.indexOf("$('stops').addEventListener('click',async e=>"));
 const check=activity.indexOf("['cancelled','canceled'].includes(String(scheduledJob[0].status");
 const insert=activity.indexOf("db.rpc('green_team_record_worker_activity',");
 assert.ok(check>=0&&insert>check);
 assert.ok(activity.includes("select('id,status').eq('id',jobId).eq('scheduled_date',selectedDate)"));
});

test('canceled stops are excluded from offered route totals',()=>{
 const begin=employee.indexOf('const assignedCount=orderedJobs.filter(');
 const end=employee.indexOf("loadedRouteDate=date;",begin);
 const code=employee.slice(begin,end);
 assert.ok(code.includes("(canceledCount?' · '+canceledCount+' canceled':'')"));
 const jobs=[{id:'assigned',status:'scheduled'},{id:'offer',status:'scheduled'},{id:'canceled',status:'canceled'}];
 const actionable=new Set(['assigned']);
 const canceled=jobs.filter(j=>['cancelled','canceled'].includes(j.status)).length;
 assert.equal(jobs.length-actionable.size-canceled,1);
});

test('employee portal explains pending offers are not actionable',()=>{
 assert.match(employee,/Your assigned jobs and pending offers appear here/);
 assert.match(employee,/Offers cannot be marked started or completed until assigned/);
 assert.match(employee,/No billing or pay details/);
});

test('employee progress counts remaining assigned work without including offers or canceled jobs',()=>{
 const begin=employee.indexOf('const assignedCount=orderedJobs.filter(');
 const end=employee.indexOf("loadedRouteDate=date;",begin);
 const code=employee.slice(begin,end);
 assert.ok(begin>=0&&end>begin);
 assert.match(code,/remainingCount=Math\.max\(0,assignedCount-completedCount\)/);
 assert.match(code,/remainingCount\+' remaining'/);
 const route=[{id:'a',status:'scheduled'},{id:'b',status:'scheduled'},{id:'offer',status:'scheduled'},{id:'canceled',status:'canceled'}];
 const actionable=new Set(['a','b']);
 const latest=new Map([['a','completed']]);
 const assigned=route.filter(j=>actionable.has(j.id)).length;
 const completed=route.filter(j=>actionable.has(j.id)&&latest.get(j.id)==='completed').length;
 assert.equal(Math.max(0,assigned-completed),1);
});

test('employee route refresh time is shown only after successful load and cleared on change',()=>{
 assert.match(employee,/id="routeUpdated"/);
 const identity=employee.slice(employee.indexOf('async function loadIdentity(){'),employee.indexOf('async function loadRoute(){'));
 assert.ok(identity.includes("$('routeUpdated').textContent=''"));
 const route=employee.slice(employee.indexOf('async function loadRoute(){'),employee.indexOf("$('loginForm').addEventListener"));
 assert.ok(route.includes("$('routeUpdated').textContent=''"));
 assert.equal((route.match(/Last refreshed:/g)||[]).length,2,'empty and populated route success paths');
 assert.ok(route.indexOf("Last refreshed:")>route.indexOf("if(!ids.length)"));
 assert.ok(route.lastIndexOf("Last refreshed:")>route.indexOf("$('stops').innerHTML="));
});

test('returning to employee route refreshes assignments without interrupting activity',()=>{
 const start=employee.indexOf("document.addEventListener('visibilitychange'");
 const end=employee.indexOf("$('refresh').addEventListener",start);
 assert.ok(start>=0&&end>start);
 const code=employee.slice(start,end);
 assert.match(code,/document\.visibilityState!=='visible'/);
 assert.match(code,/!employee\|\|!loadedRouteDate/);
 assert.match(code,/\$\('date'\)\.value!==loadedRouteDate/);
 assert.match(code,/if\(activityPending\.size\)\{refreshAfterActivity=true;return\}/);
 assert.match(code,/loadRoute\(\)/);
});

test('employee is warned on connection loss and route reloads after reconnect',()=>{
 const start=employee.indexOf("window.addEventListener('offline'");
 const end=employee.indexOf("$('refresh').addEventListener",start);
 assert.ok(start>=0&&end>start);
 const code=employee.slice(start,end);
 assert.match(code,/Connection lost\. Your route may be outdated/);
 assert.match(code,/window\.addEventListener\('online'/);
 assert.match(code,/if\(activityPending\.size\)\{refreshAfterActivity=true;return\}/);
 assert.match(code,/loadRoute\(\)/);
});


test('deferred refresh runs after pending activity completes',()=>{
 assert.match(employee,/let refreshAfterActivity=false/);
 assert.match(employee,/if\(activityPending\.size\)\{refreshAfterActivity=true;return\}/);
 assert.match(employee,/if\(refreshAfterActivity&&!activityPending\.size\)\{refreshAfterActivity=false;if\(employee&&navigator\.onLine\)loadRoute\(\)\}/);
});


test('employee cannot begin a work activity while offline',()=>{
 const start=employee.indexOf("$('stops').addEventListener('click',async e=>");
 const end=employee.indexOf("$('printRoute').addEventListener",start);
 const activity=employee.slice(start,end);
 const guard=activity.indexOf("if(!navigator.onLine)return status('You are offline. Reconnect and refresh your route before recording work.',true)");
 const confirmation=activity.indexOf("if(!confirm('Record '");
 const insertion=activity.indexOf("db.rpc('green_team_record_worker_activity',");
 assert.ok(guard>=0&&confirmation>guard&&insertion>confirmation);
});


test('offline event invalidates displayed route and disables work and printing',()=>{
 const start=employee.indexOf("window.addEventListener('offline'");
 const end=employee.indexOf("window.addEventListener('online'",start);
 const offline=employee.slice(start,end);
 assert.match(offline,/loadedRouteDate=null/);
 assert.match(offline,/\$\('printRoute'\)\.disabled=true/);
 assert.match(offline,/querySelectorAll\('button\[data-job\],button\[data-accept\]'\)/);
 assert.match(offline,/button\.disabled=true/);
 assert.match(offline,/Connection lost\. Your route may be outdated/);
});


test('employee route loader fails closed while offline',()=>{
 const begin=employee.indexOf('async function loadRoute(){');
 const end=employee.indexOf('async function readWorkerAssignments(',begin);
 const loader=employee.slice(begin,end);
 assert.match(loader,/if\(!navigator\.onLine\)return status\('You are offline\. Reconnect to load and verify your route\.',true\)/);
 assert.ok(loader.indexOf('loadedRouteDate=null')<loader.indexOf('if(!navigator.onLine)'));
 assert.ok(loader.indexOf('if(!navigator.onLine)')>=0&&end>begin+loader.indexOf('if(!navigator.onLine)'));
});


test('connection loss invalidates in-flight activity validation before insert',()=>{
 const offline=employee.slice(employee.indexOf("window.addEventListener('offline'"),employee.indexOf("window.addEventListener('online'"));
 assert.match(offline,/routeRequest\+\+/);
 const activity=employee.slice(employee.indexOf("$('stops').addEventListener('click',async e=>"),employee.indexOf("$('printRoute').addEventListener"));
 const guard=activity.indexOf('if(!navigator.onLine||loadedRouteDate!==selectedDate||routeRequest!==request)');
 const insert=activity.indexOf("db.rpc('green_team_record_worker_activity',");
 assert.ok(guard>=0&&insert>guard,'stale or offline activity blocked before write');
});


test('pending activity cleanup cannot re-enable buttons on an invalidated route',()=>{
 const activity=employee.slice(employee.indexOf("$('stops').addEventListener('click',async e=>"),employee.indexOf("$('printRoute').addEventListener"));
 assert.match(activity,/finally\{activityPending\.delete\(jobId\);buttons\.forEach\(x=>\{if\(x\.isConnected\)x\.disabled=\(!navigator\.onLine\|\|loadedRouteDate!==selectedDate\|\|employee\?\.id!==workerId\)\}\)/);
});


test('owner crew activity history is paged instead of silently capped at 1000 events',()=>{
 const start=owner.indexOf('async function loadCrewActivity(){');
 const end=owner.indexOf('async function crewRefreshActivity()',start);
 const code=owner.slice(start,end);
 assert.match(code,/for\(let offset=0;;offset\+=500\)/);
 assert.match(code,/\.range\(offset,offset\+499\)/);
 assert.match(code,/\.order\('created_at',\{ascending:false\}\)\.order\('id',\{ascending:false\}\)/);
 assert.match(code,/if\(\(data\|\|\[\]\)\.length<500\)break/);
 assert.doesNotMatch(code,/\.limit\(1000\)/);
});


test('owner progress counts exclude reassigned workers while preserving activity history',()=>{
 const start=owner.indexOf('function crewActivitySummary(){');
 const end=owner.indexOf('function crewExportActivityCsv()',start);
 const code=owner.slice(start,end);
 assert.match(code,/const active=new Set\(dbAssignments\.filter/);
 assert.match(code,/\['assigned','accepted'\]/);
 assert.match(code,/for\(const key of active\)/);
 assert.match(code,/const event=latest\.get\(key\)\?\.event_type/);
 assert.match(code,/entries:entries\.slice\(0,20\)/);
 assert.match(owner,/history below and CSV retain earlier workers' activity after reassignment/);
 assert.doesNotMatch(owner,/Only the latest 1,000 activity events are loaded/);
});


test('owner route activity counts are scoped to the selected route jobs',()=>{
 const start=owner.indexOf('function crewActivitySummary(){');
 const end=owner.indexOf('function crewExportActivityCsv()',start);
 const summary=owner.slice(start,end);
 assert.match(summary,/const ids=new Set\(crewOrdered\(\)\.map\(j=>j\.id\)\)/);
 assert.match(summary,/dbAssignments\.filter\(a=>ids\.has\(a\.job_id\)&&\['assigned','accepted'\]/);
 assert.match(summary,/for\(const key of active\)/);
 assert.match(summary,/const event=latest\.get\(key\)\?\.event_type/);
});


test('older overlapping crew activity loads cannot overwrite newer results',()=>{
 assert.match(owner,/let crewActivity=\[\],crewActivityReady=false,crewActivityRequest=0/);
 const start=owner.indexOf('async function loadCrewActivity(){');
 const end=owner.indexOf('async function crewRefreshActivity()',start);
 const code=owner.slice(start,end);
 assert.match(code,/const request=\+\+crewActivityRequest/);
 assert.match(code,/if\(request!==crewActivityRequest\)return/);
 assert.ok(code.indexOf('if(request!==crewActivityRequest)return')<code.indexOf('if(error)'));
 assert.ok(code.lastIndexOf('if(request!==crewActivityRequest)return')<code.indexOf('crewActivity=rows'));
});


test('superseded owner refresh cannot render or announce stale success',()=>{
 const start=owner.indexOf('async function crewRefreshActivity(){');
 const end=owner.indexOf('function crewActivityForJob(',start);
 const code=owner.slice(start,end);
 assert.match(code,/const refresh=crewActivityRequest\+1/);
 assert.match(code,/await loadCrewActivity\(\)/);
 assert.match(code,/if\(refresh!==crewActivityRequest\)return/);
 assert.ok(code.indexOf('if(refresh!==crewActivityRequest)return')<code.indexOf('renderCrew()'));
 assert.ok(code.indexOf('if(refresh!==crewActivityRequest)return')<code.indexOf("show('Crew activity refreshed.')"));
});


test('owner activity loading handles thrown network failures without retaining stale progress',()=>{
 const start=owner.indexOf('async function loadCrewActivity(){');
 const end=owner.indexOf('async function crewRefreshActivity()',start);
 const code=owner.slice(start,end);
 assert.match(code,/try\{/);
 assert.match(code,/catch\(err\)\{/);
 assert.match(code,/if\(request!==crewActivityRequest\)return;\s*crewActivity=\[\];show\('Crew activity could not be loaded:/);
 assert.match(code,/err\?\.message\|\|'Network error'/);
});


test('manual crew refresh reports failure instead of silently showing stale progress',()=>{
 const start=owner.indexOf('async function crewRefreshActivity(){');
 const end=owner.indexOf('function crewActivityForJob(',start);
 const code=owner.slice(start,end);
 assert.match(code,/if\(crewActivityReady\)show\('Crew activity refreshed\.'\);else show\('Crew activity could not be refreshed/);
 assert.ok(code.indexOf('renderCrew()')<code.indexOf('if(crewActivityReady)show('));
});


test('owner crew progress shows last successful load time, never stale timestamp after failure',()=>{
 assert.match(owner,/crewActivityLoadedAt=null/);
 const start=owner.indexOf('async function loadCrewActivity(){');
 const end=owner.indexOf('async function crewRefreshActivity()',start);
 const code=owner.slice(start,end);
 assert.match(code,/crewActivityReady=false;crewActivityLoadedAt=null/);
 assert.match(code,/crewActivity=rows;crewActivityReady=true;crewActivityLoadedAt=new Date\(\)/);
 assert.match(owner,/Last loaded: \$\{safe\(crewActivityLoadedAt\?/);
});


test('owner crew progress includes active assignments with no activity as not started',()=>{
 const start=owner.indexOf('function crewActivitySummary(){');
 const end=owner.indexOf('function crewExportActivityCsv()',start);
 const summary=owner.slice(start,end);
 assert.match(summary,/counts=\{started:0,completed:0,notStarted:0\}/);
 assert.match(summary,/for\(const key of active\)/);
 assert.match(summary,/const event=latest\.get\(key\)\?\.event_type/);
 assert.match(summary,/else counts\.notStarted\+\+/);
 assert.match(owner,/info\.counts\.notStarted\}\<\/b\> not started/);
});


test('owner crew summary applies employee filter to active assignment totals',()=>{
 const start=owner.indexOf('function crewActivitySummary(){');
 const end=owner.indexOf('function crewExportActivityCsv()',start);
 const summary=owner.slice(start,end);
 assert.match(summary,/const active=new Set\(dbAssignments\.filter\(a=>ids\.has\(a\.job_id\)/);
 assert.match(summary,/&&\(!crewFilterName\|\|dbContractors\.find\(c=>c\.id===a\.contractor_id\)\?\.name===crewFilterName\)\)\.map\(a=>a\.job_id\+'\|'\+a\.contractor_id\)/);
});


test('owner per-job crew progress deduplicates active worker assignments',()=>{
 const start=owner.indexOf('function crewJobProgress(id){');
 const end=owner.indexOf('function crewActivitySummary()',start);
 const code=owner.slice(start,end);
 assert.match(code,/const assigned=new Set\(dbAssignments\.filter/);
 assert.match(code,/\.map\(a=>a\.contractor_id\)\)/);
 assert.match(code,/if\(!assigned\.size\)/);
 assert.match(code,/assigned\.size-started-completed/);
});


test('employee activity queries break timestamp ties by descending activity id',()=>{
 assert.match(employee,/select\('id,job_id,event_type,created_at'\).*?order\('created_at',\{ascending:false\}\)\.order\('id',\{ascending:false\}\)/);
 assert.match(employee,/select\('event_type'\).*?order\('created_at',\{ascending:false\}\)\.order\('id',\{ascending:false\}\)\.limit\(1\)/);
});


test('employee duplicate assignments prefer actionable stop order over offered history',()=>{
 const start=employee.indexOf('const assignmentByJob=new Map();');
 const end=employee.indexOf('const rank=j=>',start);
 const code=employee.slice(start,end);
 assert.match(code,/for\(const a of visibleAssignments\)/);
 assert.match(code,/offered:0,assigned:1,accepted:2/);
 assert.match(code,/priority\(a\)>priority\(previous\)/);
 assert.match(code,/priority\(a\)===priority\(previous\)&&hasOrder\(a\)&&!hasOrder\(previous\)/);
 assert.match(code,/assignmentByJob\.set\(a\.job_id,a\)/);
});


test('employee route summary separates cancelled stops from offers and work progress',()=>{
 const start=employee.indexOf('const counts={notStarted:0,started:0,completed:0,offers:0,cancelled:0}');
 const end=employee.indexOf("$('stops').innerHTML=",start);
 const code=employee.slice(start,end);
 assert.match(code,/\['cancelled','canceled'\]\.includes/);
 assert.match(code,/counts\.cancelled\+\+;continue/);
 assert.ok(code.indexOf('counts.cancelled++;continue')<code.indexOf('counts.offers++;continue'));
 assert.match(code,/counts\.cancelled\+' cancelled'/);
});


test('employee route activity history fails closed when network query throws',()=>{
 const start=employee.indexOf('// Read complete activity history in bounded pages.');
 const end=employee.indexOf('const counts={notStarted:',start);
 const code=employee.slice(start,end);
 assert.match(code,/try\{page=await db\.from\('job_activity'\)/);
 assert.match(code,/catch\(err\)\{if\(request!==routeRequest/);
 assert.match(code,/return status\('Could not load job activity: '\+\(err\?\.message\|\|'Network error'\),true\)/);
});


test('employee assignment pagination handles thrown network errors without loading a partial route',()=>{
 const start=employee.indexOf('async function readWorkerAssignments(columns){');
 const end=employee.indexOf('let assignmentResult=await readWorkerAssignments(',start);
 const code=employee.slice(start,end);
 assert.match(code,/try\{page=await db\.from\('job_assignments'\)/);
 assert.match(code,/catch\(err\)\{/);
 assert.match(code,/return \{data:\[\],error:\{message:err\?\.message\|\|'Network error'\}\}/);
 assert.match(employee,/if\(aError\)return status\('Could not load assignments: '\+aError\.message,true\)/);
});


test('employee route job and address fetches handle thrown network errors',()=>{
 const start=employee.indexOf('const jobs=[];');
 const end=employee.indexOf('// Assignment-specific order takes precedence',start);
 const code=employee.slice(start,end);
 assert.match(code,/try\{result=await db\.from\('jobs'\)/);
 assert.match(code,/try\{result=await db\.from\('properties'\)/);
 assert.match(code,/catch\(err\)\{if\(request!==routeRequest/);
 assert.match(code,/Could not load jobs: '\+\(err\?\.message\|\|'Network error'/);
 assert.match(code,/Could not load job addresses: '\+\(err\?\.message\|\|'Network error'/);
});

test('owner launch readiness distinguishes pending offers from accepted jobs',()=>{
 assert.match(owner,/function launchCrewState\(jobId\)/);
 assert.match(owner,/upcomingOffered=upcomingJobs\.filter/);
 assert.match(owner,/Upcoming jobs awaiting worker acceptance/);
 assert.match(owner,/Waiting for worker acceptance/);
 assert.match(owner,/worker sign-in and offer acceptance must be verified before launch/);
});

test('owner startup initializes date and captures recovery URL before creating auth client',()=>{
 assert.ok(owner.indexOf('const today=')>=0 && owner.indexOf('const today=')<owner.indexOf('month=today()'));
 assert.ok(owner.indexOf('const initialRecoveryLink=')>=0 && owner.indexOf('const initialRecoveryLink=')<owner.indexOf('window.supabase?.createClient(URL_SUPA'));
 assert.match(owner,/const recoveryLink=initialRecoveryLink/);
 assert.match(owner,/PASSWORD_RECOVERY/);
 assert.match(owner,/client\.auth\.updateUser\(\{password\}\)/);
});

test('employee captures recovery URL before creating auth client',()=>{
 assert.ok(employee.indexOf('const initialRecoveryLink=')>=0 && employee.indexOf('const initialRecoveryLink=')<employee.indexOf('const db=window.supabase'));
 assert.match(employee,/let recoveryMode=initialRecoveryLink/);
 assert.match(employee,/This reset link is expired or invalid/);
});

test('worker offer acceptance prevents duplicate requests and stale offline actions',()=>{
 assert.match(employee,/offerPending\.has\(assignmentId\)/);
 assert.match(employee,/offerPending\.add\(assignmentId\)/);
 assert.match(employee,/offerPending\.delete\(assignmentId\)/);
 assert.match(employee,/button\[data-job\],button\[data-accept\]/);
 assert.match(employee,/loadedRouteDate!==day/);
});

test('owner may withdraw pending offers with proposed pay but not approved or accepted work',()=>{
 const guard=owner.match(/if\(removed\.some\(x=>([^\n]+)\)\)/)?.[1];
 assert.ok(guard);
 const blocked=vm.runInNewContext('(x)=>'+guard);
 assert.equal(blocked({status:'Offered',agreed_pay:30,pay_approved:false}),false);
 assert.equal(blocked({status:'Pending',agreed_pay:30,pay_approved:true}),true);
 assert.equal(blocked({status:'Accepted',agreed_pay:30}),true);
 assert.equal(Boolean(blocked({status:'Offered',accepted_at:'2026-12-14'})),true);
});

test('owner recovery rejects stale sessions, handles missed events and preserves ordinary login',async()=>{
 const source=owner.slice(owner.indexOf('async function startOwnerAuth('),owner.indexOf('\n(async()=>',owner.indexOf('async function startOwnerAuth(')));
 async function run(initialRecoveryLink,callbackError,incomingRecoveryToken,event){
  const session={access_token:'current'};
  let listener,entered=false,message='';
  const ctx={initialRecoveryLink,callbackError,incomingRecoveryToken,session:null,recoveringPassword:false,
   client:{auth:{onAuthStateChange(fn){listener=fn},async getSession(){
    if(event)listener(event,session);
    return {data:{session}};
   }}},displayAuth(){},show(m){message=m},enter(){entered=true},history:{replaceState(){}},window:{location:{pathname:'/'}}};
  await vm.runInNewContext(source+'\nstartOwnerAuth()',ctx);
  return [entered,ctx.recoveringPassword,message.includes('expired')];
 }
 assert.deepEqual(await run(true,false,'old'),[false,false,true]);
 assert.deepEqual(await run(false,true,null),[false,false,true]);
 assert.deepEqual(await run(true,false,'current'),[false,true,false]);
 assert.deepEqual(await run(false,false,null,'PASSWORD_RECOVERY'),[false,true,false]);
 assert.deepEqual(await run(false,false,null),[true,false,false]);
});
test('Thursday evening stays in the Florida payroll week in winter and summer',()=>{
 const date=vm.runInNewContext('('+owner.match(/function payrollJobDate\(j\)\{[\s\S]*?\n\}/)[0]+')');
 assert.equal(date({finished_at:'2026-12-11T04:59:00Z'}),'2026-12-10');
 assert.equal(date({finished_at:'2026-07-10T03:59:00Z'}),'2026-07-09');
 assert.equal(date({finished_at:'2026-07-10T04:00:00Z'}),'2026-07-10');
 assert.equal(date({scheduled_date:'2026-07-09'}),'2026-07-09');
});
test('billing reconciliation counts only matching customer, pricing and month to the cent',()=>{
 const balance=vm.runInNewContext('('+owner.match(/function billingDraftBalance\([^)]*\)\{[\s\S]*?\n\}/)[0]+')');
 const p={id:'p',customer_id:'c',customer_price:'85.50'};
 const d={pricing_id:'p',customer_id:'c',period:'2026-12',amount:'25.01'};
 const drafts=[d,{...d,customer_id:'other'},{...d,period:'2026-11'},{...d,pricing_id:'other'}];
 assert.equal(balance(p,d.period,drafts).due,60.49);
 assert.equal(balance(p,d.period,[...drafts,{...d,amount:'61'}]).credit,0.51);
});

test('Chrome renders the correct owner form for recovery and rate limits offline',t=>{
 const {execFileSync}=require('node:child_process');
 const chrome=['/usr/bin/google-chrome','/opt/google/chrome/chrome','/usr/lib/chromium/chromium'].find(p=>fs.existsSync(p));
 if(!chrome)return t.skip('Chrome unavailable');
 const dir=fs.mkdtempSync(path.join(require('node:os').tmpdir(),'hq-owner-'));
 t.after(()=>fs.rmSync(dir,{recursive:true,force:true}));
 const file=path.join(dir,'owner.html');
 const fake=`<script>
 const startedWithHash=!!location.hash;
 window.supabase={createClient(){return {auth:{
  onAuthStateChange(){},
  async getSession(){return {data:{session:location.hash?{access_token:'fixture'}:null}}},
  async resetPasswordForEmail(){return {error:{status:429}}}
 }}}};
 window.addEventListener('load',async()=>{
  const el=id=>document.getElementById(id);
  if(!startedWithHash){
   el('email').value='qa@example.invalid';
   await requestPasswordReset();
  }
  const visible=['login','passwordReset','workspace'].filter(id=>el(id).getClientRects().length);
  document.body.textContent='RESULT '+visible.join(',')+' '+el('message').textContent+' disabled='+el('sendReset').disabled;
 });
 </script>`;
 const fixture=inlineVisitPhotos(owner).replace(/<script src="[^"]+"><\/script>/,()=>fake);
 assert.doesNotMatch(fixture,/<script src=/);
 fs.writeFileSync(file,fixture);
 function inspect(hash){
  const output=execFileSync(chrome,['--headless','--disable-background-networking','--disable-gpu','--no-first-run','--user-data-dir='+dir+'/profile','--virtual-time-budget=1200','--dump-dom',require('node:url').pathToFileURL(file).href+hash],{encoding:'utf8',timeout:40000,stdio:['ignore','pipe','pipe']});
  return output.match(/<body[^>]*>(RESULT [^<]*)/)?.[1]||'No result';
 }
 assert.match(inspect('#type=recovery&access_token=fixture'),/^RESULT passwordReset Reset link verified/);
 assert.match(inspect('#error_code=otp_expired'),/^RESULT login This reset link is expired/);
 assert.match(inspect('#type=recovery&access_token=stale'),/^RESULT login This reset link is expired/);
 assert.match(inspect(''),/^RESULT login Too many reset requests.*disabled=true/);
});

test('invoice review loads beyond 1000 records and discards partial results on failure',async()=>{
 const source=owner.slice(owner.indexOf('let invoiceRequest='),owner.indexOf('let billingDayFilter='));
 let fail=false;
 const client={from(table){
  assert.equal(table,'invoices');
  return {select(){return this},order(key){assert.equal(key,'id');return this},async range(start,end){
   if(fail&&start===500)return {error:new Error('page failed')};
   return {data:Array.from({length:Math.min(end+1,1001)-start},(_,i)=>({job_id:start+i}))};
  }};
 }};
 const ctx=vm.createContext({client,billingInvoices:[],billingLoaded:false});
 vm.runInContext(source,ctx);
 await ctx.loadBilling();
 assert.equal(ctx.billingLoaded,true);
 assert.equal(ctx.billingInvoices.length,1001);
 assert.equal(ctx.billingInvoices[1000].job_id,1000);
 fail=true;
 await ctx.loadBilling();
 assert.equal(ctx.billingLoaded,false);
 assert.equal(ctx.billingInvoices.length,0);
 assert.match(owner,/Billing review paused/);
});
test('payroll hides totals on load failure and flags unassigned completed work',()=>{
 const panel={};
 const ctx=vm.createContext({$:()=>panel,assignmentReady:false,crewActivityReady:false,assignmentDemo:{},dbAssignments:[],dbContractors:[],
  payrollPayday:()=> '2026-12-11',payrollPeriodForPayday:()=>({start:'2026-12-04',end:'2026-12-10'}),
  payrollJobDate:j=>j.scheduled_date,payrollDone:()=>true,payrollDateLabel:String,payrollCurrency:String,
  safe:String,propFor:j=>j,nameFor:()=> 'Test yard',jobs:[{id:'a',finished_at:'2026-12-09T18:00:00Z',scheduled_date:'2026-12-09',service_type:'Mow'}]});
 vm.runInContext(owner.slice(owner.indexOf('function renderPayroll(){'),owner.indexOf('</script>',owner.indexOf('function renderPayroll(){'))),ctx);
 ctx.renderPayroll();
 assert.match(panel.innerHTML,/Payroll unavailable/);
 assert.doesNotMatch(panel.innerHTML,/Approved test earnings/);
 ctx.assignmentReady=true;
 ctx.renderPayroll();
 assert.match(panel.innerHTML,/Review before payroll.*Test yard/);
 ctx.assignmentDemo.a={people:{Draft:{pay:999,approved:true}}};
 ctx.dbContractors=[{id:'crew-one',name:'Alex'},{id:'crew-two',name:'Alex'}];
 ctx.dbAssignments=['crew-one','crew-two'].map((id,i)=>({job_id:'a',contractor_id:id,status:'Accepted',agreed_pay:i?15:25,pay_approved:true}));
 ctx.renderPayroll();
 assert.match(panel.innerHTML,/<b>40<\/b>/);
 assert.match(panel.innerHTML,/Alex · crew-one/);
 assert.match(panel.innerHTML,/Alex · crew-two/);
 assert.doesNotMatch(panel.innerHTML,/999|Draft|Review before payroll/);
});

test('billing flags multiple invoices per visit without grouping unrelated unlinked invoices',()=>{
 const notice=vm.runInNewContext('('+owner.slice(owner.indexOf('function invoiceOverlapNotice('),owner.indexOf('function renderBilling(){'))+')',{jobs:[],safe:String,billingMoney:String});
 const records=[{id:'one',job_id:'visit',amount:35},{id:'two',job_id:'other'},{id:'three'},{id:'four'}];
 assert.equal(notice(records),'');
 const warning=notice([...records,{id:'five',job_id:'visit',amount:20,status:'paid'}]);
 assert.match(warning,/one .*35.*five .*paid.*20/);
 assert.doesNotMatch(warning,/three|four/);
});

test('employee route is cleared on sign-out and account switch, and rechecked on browser restore',()=>{
 const elements={},$=id=>elements[id]??={textContent:'old route',classList:{add(){},toggle(){},remove(){}}};
 let auth,restore,reloads=0;
 const ctx=vm.createContext({$,db:{auth:{onAuthStateChange(fn){auth=fn}}},window:{addEventListener(k,fn){restore=fn}},
  status(){},display(){},employee:{id:'worker'},routeRequest:4,identityRequest:2,loadedRouteDate:'2026-12-14',
  recoveryMode:false,loadIdentity(){reloads++}});
 const section=(a,b)=>employee.slice(employee.indexOf(a),employee.indexOf(b,employee.indexOf(a)));
 vm.runInContext(section('let routeUserId=', 'async function loadIdentity')+
  section('if(db)db.auth.onAuthStateChange',"$('signout').addEventListener")+
  section("window.addEventListener('pageshow'","document.addEventListener('visibilitychange'")+
  "routeUserId='original';",ctx);
 restore({persisted:false});assert.equal(reloads,0);
 restore({persisted:true});assert.equal(reloads,1);
 auth('SIGNED_IN',{user:{id:'original'}});assert.equal(ctx.employee.id,'worker');
 auth('SIGNED_IN',{user:{id:'replacement'}});
 assert.equal(ctx.employee,null);assert.equal(ctx.routeRequest,5);assert.equal(ctx.identityRequest,3);
 assert.equal($('printRoute').disabled,true);assert.equal($('stops').textContent,'');
 ctx.employee={id:'replacement'};$('stops').textContent='another route';
 auth('SIGNED_OUT',null);
 assert.equal(ctx.employee,null);assert.equal($('stops').textContent,'');assert.equal(ctx.loadedRouteDate,null);
});
test('employee reset prevents double sends and reports an email rate limit',async()=>{
 let click,release,notice,calls=0;
 const button={addEventListener(k,fn){click=fn}},email={value:'qa@example.invalid',checkValidity:()=>true};
 const ctx={$:id=>id==='email'?email:button,location:{origin:'https://example.invalid',pathname:'/employee.html'},
  db:{auth:{async resetPasswordForEmail(){calls++;return {error:{status:429}}}}},
  setTimeout(fn){release=fn},status(m){notice=m}};
 vm.runInNewContext(employee.slice(employee.indexOf("$('forgot').addEventListener"),employee.indexOf("$('resetForm').addEventListener")),ctx);
 await Promise.all([click(),click()]);
 assert.equal(calls,1);assert.match(notice,/No reset email was sent/);
 assert.equal(button.disabled,true);release();assert.equal(button.disabled,false);
});

test('Thursday closes Friday through Thursday and Friday displays the closed week',()=>{
 const ctx=vm.createContext({payPeriodEnd:'',renderPayroll(){},alert(){}});
 for(const pattern of [/const dateAdd=.*$/m,/function dayOfDate.*$/m,/function payrollPayday.*$/m,/function payrollPeriodForPayday.*$/m,/function payrollChangeClose[^]*?\n}/]){
  vm.runInContext(owner.match(pattern)[0],ctx);
 }
 for(const [date,payday] of [['2026-12-14','2026-12-18'],['2026-12-17','2026-12-18'],['2026-12-18','2026-12-18'],['2026-12-19','2026-12-25']]){
  ctx.payPeriodEnd='';ctx.today=()=>date;assert.equal(ctx.payrollPayday(),payday);
 }
 ctx.payrollChangeClose('2026-12-31');
 assert.equal(ctx.payrollPayday(),'2027-01-01');
 assert.deepEqual({...ctx.payrollPeriodForPayday(ctx.payrollPayday())},{start:'2026-12-25',end:'2026-12-31'});
 ctx.payrollChangeClose('2027-01-01');assert.equal(ctx.payPeriodEnd,'2026-12-31');
});
test('Thursday review separates locked unpaid assignments from editable offers',()=>{
 const ctx=vm.createContext({assignmentReady:true,dbContractors:[],safe:String,payrollCurrency:String,propFor:j=>j,nameFor:()=> 'Yard',
 dbAssignments:[{job_id:1,contractor_id:'lockedWorker',status:'Accepted',agreed_pay:25,pay_approved:false},
 {job_id:1,contractor_id:'pendingWorker',status:'Offered'},
 {job_id:1,contractor_id:'paidWorker',agreed_pay:50,pay_approved:true},
 {job_id:2,contractor_id:'otherWeek'}]});
 vm.runInContext(owner.slice(owner.indexOf('function payReviewNotice('),owner.indexOf('</script>',owner.indexOf('function payReviewNotice('))),ctx);
 const notice=ctx.payReviewNotice([{id:1,service_type:'Mow'}]);
 assert.match(notice,/lockedWorker.*25 awaiting approval.*Locked/);
 assert.match(notice,/pendingWorker.*Amount missing.*Review offer/);
 assert.doesNotMatch(notice,/paidWorker|otherWeek/);
});

test('Thursday close catches open worker reports without counting former crew or newer starts',()=>{
 const ctx=vm.createContext({crewActivityReady:true,safe:String,nameFor:j=>j.id,propFor:j=>j,payrollDone:j=>j.done,
  payrollJobDate:j=>j.finished_at,dbContractors:[],visitTime:String,payrollDateLabel:String,
  finishCloseDay:d=>d==='2026-12-17'?d:'2026-12-24',dateAdd:d=>d==='2026-12-17'?'2026-12-18':'2026-12-25',
  jobs:['open','closed','former','restarted','later'].map(id=>({id,scheduled_date:'2026-12-18',done:id==='closed'})),
  dbAssignments:['open','closed','restarted','later'].map(job_id=>({job_id,contractor_id:'worker',status:'Accepted'})),
  crewActivity:['restarted','open','open','closed','former','restarted','later'].map((job_id,i)=>({job_id,contractor_id:'worker',event_type:i?'completed':'started',created_at:job_id==='later'?'2026-12-18':'2026-12-17'}))});
 vm.runInContext(owner.slice(owner.indexOf('function payrollOpenReports('),owner.indexOf('function payReviewNotice(')),ctx);
 const result=ctx.payrollOpenReports({start:'2026-12-11',end:'2026-12-17'});
 assert.match(result,/1 open job/);
 assert.equal(result.split('reported 2026-12-17').length,2);
 assert.doesNotMatch(result,/former|closed|restarted|later|payroll uses the scheduled date/);
 ctx.dbAssignments.push({job_id:'open',contractor_id:'second',status:'Assigned'});
 ctx.crewActivity.unshift({job_id:'open',contractor_id:'second',event_type:'completed',created_at:'2026-12-18'});
 const split=ctx.payrollOpenReports({start:'2026-12-11',end:'2026-12-17'});
 assert.match(split,/different pay weeks/);
 assert.match(split,/approved · 2026-12-18/);
 assert.match(split,/approved · 2026-12-25/);
});

test('Chrome employee journey from offer to completion handles database status casing and owner closure',t=>{
 const {execFileSync}=require('node:child_process');
 const chrome=['/usr/bin/google-chrome','/opt/google/chrome/chrome','/usr/lib/chromium/chromium'].find(p=>fs.existsSync(p));
 if(!chrome)return t.skip('Chrome unavailable');
 const dir=fs.mkdtempSync(path.join(require('node:os').tmpdir(),'hq-crew-'));
 t.after(()=>fs.rmSync(dir,{recursive:true,force:true}));
 const file=path.join(dir,'employee.html');
 function crewFixture(){
  const byId=id=>document.getElementById(id);
  const rows={
   contractors:[{id:'c',name:'Fixture crew',user_id:'u',active:true}],
   jobs:[{id:'visit',service_type:'Fixture mowing',status:'Available',property_id:'p'}],
   properties:[{id:'p',address:'Test address'}],
   job_assignments:[{id:'a',job_id:'visit',contractor_id:'c',status:'Offered'}],job_activity:[]
  };
  const calls=[];
  const client={
   auth:{onAuthStateChange(){},async getUser(){return {data:{user:{id:'u'}}}}},
   from(table){
    let records=rows[table];
    const q={select(){return q},order(){return q},
     eq(key,value){records=records.filter(r=>r[key]===value);return q},
     in(key,values){records=records.filter(r=>values.includes(r[key]));return q},
     range(start,end){return {data:records.slice(start,end+1)}},
     limit(n){return {data:records.slice(0,n)}},
     maybeSingle(){return {data:records[0]}},then(resolve){resolve({data:records})}};
    return q;
   },
   async rpc(name,args){
    if(name==='green_team_worker_accept_offer'&&args.p_assignment_id==='a'){
     rows.job_assignments[0].status='Accepted';calls.push('accepted');return {data:true};
    }
    if(name==='green_team_record_worker_activity'&&args.p_contractor_id==='c'&&args.p_job_id==='visit'){
     rows.job_activity.unshift({job_id:'visit',contractor_id:'c',event_type:args.p_event_type});
     calls.push(args.p_event_type);return {data:'ok'};
    }
    throw new Error('Unexpected operation');
   }
  };
  window.confirm=()=>true;
  window.supabase={createClient(){return client}};
  document.addEventListener('DOMContentLoaded',async()=>{
   const turn=()=>new Promise(resolve=>setTimeout(resolve,10));
   try{
    rows.jobs[0].scheduled_date=byId('date').value;
    byId('refresh').click();await turn();
    for(const selector of ['[data-accept]','[data-event="started"]','[data-event="completed"]']){
     const button=document.querySelector(selector);
     if(!button||button.disabled)throw new Error('Unavailable '+selector+' '+byId('status').textContent);
     button.click();await turn();
    }
    if(!byId('routeSummary').textContent.includes('0 remaining'))throw new Error('Completion not reflected');
    const photo=document.querySelector('input[data-visit="visit"]');
    if(!photo?.multiple||photo.type!=='file'||!photo.accept.includes('image'))throw Error('Missing camera upload');
    rows.jobs[0].status='Completed';rows.job_activity.length=0;
    byId('refresh').click();await turn();
    if(document.querySelector('[data-accept],[data-job]')||!byId('routeSummary').textContent.includes('1 closed by owner'))throw new Error('Closed work still shown as available');
    document.body.textContent='RESULT '+calls.join(',')+' closed';
   }catch(err){document.body.textContent='RESULT '+err.message}
  });
 }
 const fixture=inlineVisitPhotos(employee).replace(/<script src="[^"]+"><\/script>/,()=>'<script>('+crewFixture.toString()+')()</script>');
 assert.doesNotMatch(fixture,/<script src=/);
 fs.writeFileSync(file,fixture);
 const output=execFileSync(chrome,['--headless','--disable-background-networking','--disable-gpu','--no-first-run','--user-data-dir='+dir+'/profile','--virtual-time-budget=1500','--dump-dom',require('node:url').pathToFileURL(file).href],{encoding:'utf8',timeout:20000,stdio:['ignore','pipe','pipe']});
 assert.equal(output.match(/<body[^>]*>(RESULT [^<]*)/)?.[1],'RESULT accepted,started,completed closed');
});

test('owner verification gates the dashboard and sign-out clears both modal and loaded data',async()=>{
 const nodes={};
 const $=id=>nodes[id]??={value:'',innerHTML:'',textContent:'',classList:{toggle(k,hidden){this.hidden=hidden},add(){},remove(){}}};
 let auth,finish;
 const client={
  auth:{onAuthStateChange(fn){auth=fn},async getSession(){return {data:{session:null}}}},
  from(table){
   assert.equal(table,'owner_accounts');
   return {select(){return this},eq(){return this},maybeSingle(){return new Promise(resolve=>{finish=resolve})}};
  }
 };
 const ctx=vm.createContext({setInterval(){},document:{getElementById:$,addEventListener(){}},URLSearchParams,window:{addEventListener(){},location:{hash:'',search:''},supabase:{createClient:()=>client}}});
 const run=code=>vm.runInContext(code,ctx);
 run(owner.split('<script>')[1].split('</script>')[0]);
 await new Promise(resolve=>setImmediate(resolve));
 run('reload=async()=>true');
 const pending=run("session={user:{id:'a'}};enter()");
 assert.equal($('workspace').classList.hidden,true);
 auth('SIGNED_OUT',null);finish({data:{user_id:'a'}});await pending;
 assert.equal(run('ownerVerified'),false);
 const mismatch=run("session={user:{id:'a'}};enter()");
 finish({data:{user_id:'b'}});await mismatch;
 assert.equal($('workspace').classList.hidden,true);
 const valid=run("session={user:{id:'a'}};enter()");
 finish({data:{user_id:'a'}});await valid;
 assert.equal($('workspace').classList.hidden,false);
 run("customers=[{}];billingInvoices=[{}];billingPaymentDrafts=[{}];dbAssignments=[{}];modal('Test','Owner only')");
 $('content').textContent='Owner only';
 assert.match($('modal').innerHTML,/Owner only/);
 auth('SIGNED_IN',{user:{id:'other'}});
 assert.equal($('workspace').classList.hidden,true);
 assert.equal($('content').textContent,'');assert.equal($('modal').innerHTML,'');
 assert.equal(run('customers.length+billingInvoices.length+billingPaymentDrafts.length+dbAssignments.length'),0);
});

function recurringFixture(){
 const date='2026-12-17';
 const ctx=vm.createContext({assignmentReady:true,rulesReady:true,pricingReady:true,
  dbContractors:[{id:'a'},{id:'b'}],payRules:[{id:'r',customer_id:'customer',active:true,labor_budget:400.01}],
  jobs:Array.from({length:17},(_,i)=>({id:'j'+i,scheduled_date:date,property_id:'p'+i})),
  dbAssignments:Array.from({length:17},(_,i)=>({id:'id'+i,job_id:'j'+i,contractor_id:i<9?'a':'b',status:'Offered'})),
  payrollDone:j=>j.status==='Completed',pricing:[],propFor:j=>({customer_id:'customer'}),payRuleLabel:()=> 'Sample',
  ownerVerified:true,ownerEpoch:1,allocationPending:false,$:()=>({value:date}),confirm:()=>true,show(){},alert(){},reload:async()=>true});
 vm.runInContext(owner.slice(owner.indexOf('function buildAllocation(date)'),owner.indexOf('let invoiceRequest=')),ctx);
 return {ctx,date};
}
test('17-property payroll split preserves the shared budget and handles a spare cent',()=>{
 const {ctx,date}=recurringFixture();
 const batch=ctx.buildAllocation(date).batches[0];
 assert.equal(batch.stops,17);assert.equal(batch.updates.length,17);
 const total=id=>batch.updates.filter(u=>u.contractor_id===id).reduce((c,u)=>c+Math.round(u.agreed_pay*100),0);
 assert.equal(total('a'),20001);assert.equal(total('b'),20000);
 ctx.dbAssignments.reverse();
 assert.deepEqual(ctx.buildAllocation(date).batches[0].updates,batch.updates);
 ctx.payRules[0].id='pricing-source';
 assert.equal(ctx.payBatchPayload(ctx.buildAllocation(date))[0].source_id,'source');
});
test('locked, closed, approved, incomplete and inactive rounds stay out of bulk saves',()=>{
 for(const change of [c=>c.dbAssignments.pop(),c=>c.jobs[0].status='Completed',
  c=>c.dbAssignments[0].accepted_at='2026-12-16',c=>c.dbAssignments[0].status='Assigned',
  c=>c.dbAssignments[0].pay_approved=true,c=>c.dbContractors[0].active=false,c=>c.rulesReady=false,c=>c.pricingReady=false]){
  const {ctx,date}=recurringFixture();change(ctx);
  const preview=ctx.buildAllocation(date);
  assert.equal(preview.batches.length,0);assert.ok(preview.problems.length);
 }
});
test('budget save submits a single request, ignores double click and rejects changed dates',async()=>{
 const {ctx,date}=recurringFixture();const calls=[];
 ctx.client={async rpc(name,args){calls.push({name,args});return {data:17}}};
 ctx.allocationPreview=ctx.buildAllocation(date);
 ctx.$=()=>({value:'2026-12-18'});await ctx.applyPayAllocation();assert.equal(calls.length,0);
 ctx.$=()=>({value:date});
 await Promise.all([ctx.applyPayAllocation(),ctx.applyPayAllocation()]);
 assert.equal(calls.length,1);assert.equal(calls[0].name,'green_team_owner_apply_pay_batch');
 assert.equal(calls[0].args.p_batches[0].updates.length,17);
 assert.equal(ctx.allocationPreview,null);assert.equal(ctx.allocationPending,false);
});
test('pricing and pay-rule pagination never leaves a partial budget list',async()=>{
 const read=owner.slice(owner.indexOf('async function readBudgetRows('),owner.indexOf('async function loadPricing()'));
 const ctx=vm.createContext({client:{from(){return {select(){return this},order(){return this},range(start){return start===1000?{data:[1]}:{data:Array(500).fill(0)}}}}}});
 vm.runInContext(read,ctx);
 assert.equal((await ctx.readBudgetRows('service_pricing','id')).data.length,1001);
 ctx.client.from=()=>({select(){return this},order(){return this},range(start){return start?{error:{message:'unavailable'}}:{data:Array(500).fill(0)}}});
 const failed=await ctx.readBudgetRows('recurring_pay_rules','id');
 assert.equal(failed.data.length,0);assert.equal(failed.error.message,'unavailable');
});

test('Lawn Buddy checks stay with one cycle, customer, property and amount',()=>{
 const row={id:'p',customer_id:'c',price_period:'monthly',customer_price:375};
 const ctx=vm.createContext({pricingReady:true,pricing:[row],billingCycleMonth:'2026-12',billingCycleDay:'1',billingConfirmed:{},renderBilling(){}});
 vm.runInContext(owner.slice(owner.indexOf('function billingSetCycleDay('),owner.indexOf('function billingCopyChecklist(')),ctx);
 const check=()=>ctx.billingToggleConfirmed('p',true);
 check();assert.ok(ctx.billingIsChecked(row));
 ctx.billingSetCycleDay('15');assert.equal(ctx.billingIsChecked(row),false);
 check();ctx.billingSetCycleMonth('2027-01');assert.equal(ctx.billingIsChecked(row),false);
 check();row.customer_price=600;assert.equal(ctx.billingIsChecked(row),false);
 check();row.property_id='other';assert.equal(ctx.billingIsChecked(row),false);
 check();row.active=false;assert.equal(ctx.billingIsChecked(row),false);
});
test('completed visits do not multiply a customer-wide price or silently drop voids and mismatches',()=>{
 const ctx=vm.createContext({billingLoaded:true,pricingReady:true,properties:[{id:'p',customer_id:'c'}],
  jobs:[{id:'one',property_id:'p'},{id:'two',property_id:'p'}],billingInvoices:[],payrollDone:()=>true,
  pricingFor:(id,p)=>p?null:{price_period:'visit',customer_price:150}});
 vm.runInContext(owner.slice(owner.indexOf('function billingVisitReview('),owner.indexOf('function billingVisitReviewPanel(')),ctx);
 const review=()=>ctx.billingVisitReview();
 assert.equal(review().visit.length,0);assert.equal(review().review.length,2);
 ctx.pricingFor=()=>null;assert.equal(review().review[0].reason,'No confirmed price');
 ctx.pricingFor=(id,p)=>p?{price_period:'visit',customer_price:50}:null;
 assert.equal(review().visit.length,2);
 ctx.billingInvoices=[{job_id:'one',customer_id:'wrong',status:'paid'},{job_id:'two',customer_id:'c',status:'Voided'}];
 assert.equal(review().visit.length,0);assert.match(review().review[0].reason,/differ/);assert.match(review().review[1].reason,/voided/);
 ctx.billingInvoices[0].customer_id='c';ctx.billingInvoices[1].status='paid';assert.equal(review().review.length,0);
 ctx.billingInvoices=[];ctx.pricingFor=()=>({price_period:'monthly',customer_price:375});
 assert.equal(review().visit.length,0);assert.equal(review().review.length,0);
 ctx.billingLoaded=false;ctx.pricingFor=()=>null;assert.equal(review().review.length,0);
});

test('Chrome owner pilot verifies sign-in, nine dashboard tabs, Thursday totals and sign-out',t=>{
 const {execFileSync}=require('node:child_process');
 const chrome=['/usr/bin/google-chrome','/opt/google/chrome/chrome','/usr/lib/chromium/chromium'].find(p=>fs.existsSync(p));
 if(!chrome)return t.skip('Chrome unavailable');
 const dir=fs.mkdtempSync(path.join(require('node:os').tmpdir(),'hq-dashboard-'));
 t.after(()=>fs.rmSync(dir,{recursive:true,force:true}));
 const file=path.join(dir,'owner.html');
 function dashboardFixture(){
  const byId=id=>document.getElementById(id);
  const errors=[];
  window.addEventListener('error',e=>errors.push(e.message));
  window.addEventListener('unhandledrejection',e=>errors.push(String(e.reason)));
  const rows={
   customers:[{id:'c',name:'Pilot Customer'}],
   properties:[{id:'p',customer_id:'c',address:'Pilot address',city:'Ocala',state:'FL',zip_code:'34471'}],
   jobs:[{id:'j',property_id:'p',scheduled_date:'2026-12-17',service_type:'Pilot mowing',status:'Completed',finished_at:'2026-12-18T04:30:00Z'}],
   contractors:[{id:'w',name:'Pilot Worker',user_id:'employee',active:true}],
   job_assignments:[{id:'a',job_id:'j',contractor_id:'w',status:'Accepted',route_stop_order:1}],
   green_team_owner_assignment_pay:[{id:'a',agreed_pay:27.50,pay_approved:true}],
   service_pricing:[{id:'price',customer_id:'c',property_id:'p',price_period:'visit',customer_price:67.25,active:true}],
   invoices:[],recurring_pay_rules:[],job_activity:[],recurring_services:[]
  };
  function read(table){
   let inserted;
   const q={insert(data){
    if(table!=='contractors'||Object.keys(data).sort().join(',')!=='active,name')throw new Error('Unexpected profile data');
    inserted={...data,id:'profile',user_id:null};
    return q;
   },single(){rows.contractors.push(inserted);return {data:inserted}},limit(){return {data:[]}},select(){return q},order(){return q},eq(){return q},
    maybeSingle(){return {data:table==='owner_accounts'?{user_id:'owner'}:null}},
    range(start,end){if(!rows[table])throw new Error('Unexpected data source '+table);return {data:rows[table].slice(start,end+1)}}};
   return q;
  }
  let unread=[{id:'response',customer:'Pilot Customer',decision:'Approved',occurred_at:'2026-12-14T09:00:00Z'}];
  const client={from:read,rpc:(key,args)=>{
   if(key==='hq_crew_day_pairs')return {data:{}};
   if(key==='hq_review_employee_login')return {data:{state:'pending'}};
   if(key==='hq_financial_health')return {data:{roster:rows.contractors,entries:args.last_month.startsWith('2024-12')?[{category:'Crew paid',worker_id:'w',worker_name:'Pilot Worker',day:'2024-12-31',cents:12345,memo:'Check 12'}]:[],payments:[],undated:0}};
   if(key!=='hq_estimate_alerts')return read(key);
   if(args.mark_seen==='response')unread=[];
   return {data:unread};
  },auth:{
   onAuthStateChange(fn){this.listener=fn},
   async getSession(){return {data:{session:null}}},
   async signInWithPassword(){return {data:{session:{user:{id:'owner',email:'owner@example.invalid'}}}}},
   async signOut(){this.listener('SIGNED_OUT',null);return {}}
  }};
  window.supabase={createClient:()=>client};
  document.addEventListener('DOMContentLoaded',async()=>{
   const turn=()=>new Promise(resolve=>setTimeout(resolve,20));
   try{
    await turn();
    byId('email').value='owner@example.invalid';byId('password').value='test-only';
    byId('login').querySelector('form').requestSubmit();await turn();
    if(!byId('workspace').getClientRects().length)throw new Error('Login failed '+byId('message').textContent);
    let last='';
    for(const name of ['Calendar','Launch','Customers','Recurring','Crew','Assignments','PayRules','Payroll','Billing']){
     byId('tab'+name).click();await turn();
     const view=byId('content').textContent;
     if(errors.length||!view||last===view)throw new Error('Tab '+name+' '+errors.join(' '));
     last=view;
     if(name==='Calendar'){
      const badge=byId('decisionBadge');
      if(badge.hidden||!badge.textContent.includes('1 new estimate response'))throw Error('Missing alert');
      badge.click();await turn();
      if(!byId('modal').textContent.includes('Pilot Customer · Approved'))throw Error('Wrong decision');
      byId('modal').querySelector('[data-seen]').click();await turn();
      if(!badge.hidden)throw Error('Unread count');
      closeModal();
      const create=byId('createEstimate');
      if(!create.getClientRects().length||!create.textContent.includes('Create estimate'))throw Error('Missing estimate shortcut');
      create.click();
      if(!byId('modal').querySelector('form [name="amount"]'))throw Error('Estimate shortcut failed');
      closeModal();
      const prior=jobs;
      jobs=[rows.jobs[0],...Array.from({length:5},(_,i)=>({...rows.jobs[0],id:'rain'+i,status:'Available',finished_at:null}))];
      month='2026-12';chosen='2026-12-17';renderCalendar();
      const finishes=[...byId('content').querySelectorAll('button')].filter(b=>b.textContent==='Confirm finish');
      if(finishes.length!==5)throw Error('Finish eligibility');
      finishes[0].click();
      const finishForm=byId('modal').querySelector('form');
      if(!finishForm.querySelector('button').disabled||finishForm.elements.verified.checked)throw Error('Missing time allowed');
      finishForm.elements.local.value='2026-01-08T23:59:59';
      finishForm.elements.local.dispatchEvent(new Event('input'));
      if(!byId('finishPreview').textContent.includes('Jan 9, 2026')||!byId('finishPreview').textContent.includes('Different pay week')||!byId('finishPreview').textContent.includes('Jan 8, 2026'))throw Error('Thursday cutoff');
      finishForm.elements.verified.checked=true;
      finishForm.elements.local.value='2026-01-09T00:00:00';
      finishForm.elements.local.dispatchEvent(new Event('input'));
      if(!byId('finishPreview').textContent.includes('Jan 16, 2026')||finishForm.elements.verified.checked||!byId('finishPreview').textContent.includes('Jan 15, 2026'))throw Error('Friday cutoff');
      closeModal();
      {
       const savedAssignments=dbAssignments,savedEvents=crewActivity;
       dbAssignments=['w','second'].map(contractor_id=>({job_id:'rain0',contractor_id,status:'Accepted'}));
       crewActivity=dbAssignments.map((a,i)=>({...a,id:'event'+i,event_type:'completed',created_at:i?'2026-01-09T05:00:00Z':'2026-01-09T04:59:59Z'}));
       reviewFinish('rain0');
       const multi=byId('modal').querySelector('form'),select=multi.elements.source;
       if(select.value!=='choose'||!multi.querySelector('button').disabled)throw Error('Crew time automatically selected');
       select.value='event1';select.dispatchEvent(new Event('change'));
       if(multi.querySelector('button').disabled||!byId('finishPreview').textContent.includes('Jan 16, 2026'))throw Error('Crew payday selection');
       closeModal();dbAssignments=savedAssignments;crewActivity=savedEvents;
      }
      chosen='2026-12-01';renderCalendar();
      const cells=document.querySelectorAll('.grid .day'),start=cells[16],end=cells[17];
      const drag=(el,type)=>el.dispatchEvent(new DragEvent(type,{bubbles:true,cancelable:true,dataTransfer:new DataTransfer()}));
      if(start.querySelectorAll('.event[draggable=true]').length!==5)throw new Error('Calendar drag eligibility');
      drag(start.querySelector('.rainHandle'),'dragstart');drag(end,'dragover');drag(end,'drop');
      const data=new FormData(byId('modal').querySelector('form'));
      if(data.get('source_date')!=='2026-12-17'||data.get('new_date')!=='2026-12-18'||data.getAll('move_job').length!==5||data.getAll('move_job').includes('j'))throw new Error('Rain day selection');
      closeModal();
      drag(start.querySelector('.event[draggable=true]'),'dragstart');drag(end,'drop');
      const form=byId('modal').querySelector('form');
      if(form.elements.new_date.value!=='2026-12-18'||form.elements.notify.checked||jobs.some(j=>j.scheduled_date!=='2026-12-17'))throw new Error('Single visit defaults');
      closeModal();
      reviewMoveNotices([],chosen,'2026-12-18','Rain delay');
      if(byId('noticeBody0'))throw new Error('Draft for failed move');
      reviewMoveNotices(jobs.slice(1),'2026-12-17','2026-12-18','Rain delay');
      const note=byId('noticeBody0').value;
      if(!note.includes('Due to rain')||!note.includes('December 18, 2026')||!note.includes('Pilot address')||byId('noticeBody1')||!byId('modal').textContent.includes('No usable contact'))throw new Error('Grouped rain message');
      closeModal();
      const oldCustomers=customers;
      customers=[{...customers[0],phone:'352-555-0100',email:'pilot@example.invalid'}];
      reviewMoveNotices([jobs[1]],'2026-12-17','2026-12-18','Other');
      if(byId('modal').querySelectorAll('button[onclick^="composeNotice"]').length!==2||byId('noticeBody0').value.includes('rain'))throw new Error('Text and email options');
      customers=oldCustomers;closeModal();
      jobs=prior;renderCalendar();
     }
     if(name==='Launch'){
      const previousJobs=jobs;
      jobs=[{...rows.jobs[0],status:'Available',finished_at:null,scheduled_date:today()}];
      renderLaunchReadiness();
      const account=byId('launchAccounts');
      if(!account.textContent.includes('Pilot address')||!account.textContent.includes('$67.25 per visit'))throw Error('Missing scheduled price');
      account.querySelector('details').open=true;
      account.querySelector('button').click();
      if(byId('modal').querySelector('[name="name"]')?.value!=='Pilot Customer')throw Error('Wrong scheduled customer');
      closeModal();jobs=previousJobs;renderLaunchReadiness();
      const transfer=new DataTransfer();
      const data='customer,lawn_buddy_customer_id,property_address,service,lawn_buddy_date,scheduled_date,amount_as_listed,entry_type,review_note\n'+
       'Mock,one,10 Example St,Mow,Today,,$0.00,Job,\nMock,one,20 Example St,Mow,Today,,$0.00,Estimate,';
      transfer.items.add(new File([data],'check.csv',{type:'text/csv'}));
      const input=byId('reviewInput');input.files=transfer.files;input.files[0].text=async()=>data;await readReviewFile(input);
      const output=byId('reviewOutput');
      if(!output.textContent.includes('Confirm relative date'))throw new Error('Missing review reason '+output.textContent);
      [...output.querySelectorAll('button')].find(b=>b.textContent.includes('Estimates')).click();
      if(!output.textContent.includes('20 Example St')||output.textContent.includes('10 Example St'))throw new Error('Estimate isolation failed');
      [...byId('content').querySelectorAll('button')].find(b=>b.textContent==='Clear preview').click();
      if(byId('reviewOutput').textContent)throw new Error('Preview not cleared');
      // Synthetic three-entry XLSX archive with the target sheet second and no customer data.
      const workbook=Uint8Array.from(atob('UEsDBBQAAAAIAMM5jl0EPj9+pgAAABgBAAAPAAAAeGwvd29ya2Jvb2sueG1sjZA9DsIwDEavEuUApDAwRG0nFhYGbpA2LomaP9kpzfFpAVHExGbLT++zvrrIOeLYxTiy4l0gWRpuck5SCOoNeEW7mCAstyGiV3lZ8SYoIShNBiB7Jw5VdRRe2cDfDvzHEYfB9nCK/eQh5JcEwalsYyBjE/G2LvKZQZ+JBeWh4RcATQzhbmHmDKXVDcez3nPxS16hm6zLbH1ETw6+6MNKiy1CbF20D1BLAwQUAAAACADDOY5dzNn0W0MAAABbAAAAGgAAAHhsL19yZWxzL3dvcmtib29rLnhtbC5yZWxzswlKzUksyczPK87ILCi2s0HmKnim2CoVeaYYKSmEJBalp5bYKulX5OiX5xdlF2ekppYU64MpI72K3BwlfTsbfVSzAFBLAwQUAAAACADDOY5d5ANhnYgBAACxBQAAGAAAAHhsL3dvcmtzaGVldHMvc2hlZXQyLnhtbJWUy27CMBBFf8WKugWHILFAgFQehUqgVoUfsOIBLJI4GjsP/r4OC1oGB8EmUZxznRkfx6N6WGk8mSOAZXWaZGZYj4OjtfmQcxMfIRWmq3PI3Lu9xlRY94gHbnIEIS+xNOFRGA54KlQWTEb18DI6F1Y0D6ir5hYzHAfvvYDZcWAsXrhysnUfkEUCkklhYcSbseYaXyNTGpkVxuoU0AfPKPyNrnS0Z8aZkBLBGF9sflcWYKlibz0Lyq6Vsa5+keois77EB03szrl36iUFv1AdVCYSthZVxqaFlOfWdVrR8A+UCirXOOrCAsu0BW/zn3fN6wJJ7/yq8cZmRJJR2I864aAT9rwmKb6oRZonwGbo6tyB8a7ejKZ6UZ9tdHxiWy8/p/xGV16PlHsLu2Ho9UfJv01r2vfJ8rXFWVHcq4pCe1XbAp9y1X/NFcWfc0VT/aj30BXl21xRrt3VXd3GKndmgfsPSkC1PzOR56hLkXilta5S5JVGcTdzrg1IrzwKP5LHbw5R/u+MnvwCUEsBAhQDFAAAAAgAwzmOXQQ+P36mAAAAGAEAAA8AAAAAAAAAAAAAAIABAAAAAHhsL3dvcmtib29rLnhtbFBLAQIUAxQAAAAIAMM5jl3M2fRbQwAAAFsAAAAaAAAAAAAAAAAAAACAAdMAAAB4bC9fcmVscy93b3JrYm9vay54bWwucmVsc1BLAQIUAxQAAAAIAMM5jl3kA2GdiAEAALEFAAAYAAAAAAAAAAAAAACAAU4BAAB4bC93b3Jrc2hlZXRzL3NoZWV0Mi54bWxQSwUGAAAAAAMAAwDLAAAADAMAAAAA'),x=>x.charCodeAt(0));
      // Chrome's virtual clock can exhaust timers before the operating system reads the File.
      // Wait for actual parsing and rendering instead of polling with virtual time.
      const upload=new DataTransfer();upload.items.add(new File([workbook],'schedule.xlsx'));
      const sheetInput=byId('reviewInput');sheetInput.files=upload.files;
      await readReviewFile(sheetInput);
      const preview=byId('reviewOutput');
      if(!preview.textContent.includes('2 records')||!preview.textContent.includes('Schedule candidates (1)'))throw new Error('Spreadsheet preview '+preview.textContent.slice(0,130));
      [...preview.querySelectorAll('button')].find(b=>b.textContent.includes('Estimates')).click();
      if(!preview.textContent.includes('Original: 2032-06-02')||!preview.textContent.includes('Proposed date change'))throw new Error('Moved estimate not preserved');
      [...preview.querySelectorAll('button')].find(b=>b.textContent==='View candidates on calendar').click();
      const calendar=byId('content').textContent;
      if(!calendar.includes('123 Mock St')||calendar.includes('321 Mock St')||!calendar.includes('1 preview'))throw new Error('Calendar preview did not isolate candidates');
      if(rows.jobs.length!==1)throw new Error('Preview saved jobs');
      [...byId('content').querySelectorAll('button')].find(b=>b.textContent==='Clear preview').click();
      if(byId('content').textContent.includes('123 Mock St'))throw new Error('Calendar preview still visible');
      byId('tabLaunch').click();
     }
     if(['Billing','Customers'].includes(name)){
      const review=byId('contactReview');
      if(!review?.textContent.includes('1 of 1 missing both'))throw new Error('Missing contact review');
      review.open=true;review.querySelector('button').click();
      if(byId('modal').querySelector('input[name="name"]')?.value!=='Pilot Customer')throw new Error('Wrong contact');
      closeModal();review.open=false;
     }
     if(name==='Customers'){
      [...byId('content').querySelectorAll('button')].find(b=>b.textContent==='Service history').click();
      if(!byId('modal').textContent.includes('11:30:00 PM')||!byId('modal').textContent.includes('Photos & service report'))throw Error('Property history time');
      closeModal();
      const savedRpc=client.rpc;
      customers[0].billing_day=15;
      client.rpc=async()=>({data:{day:15,customer:'c',property:'p',stamp:jobs[0].finished_at,photos:[{id:'photo',jpeg:'AAAA'}]}});
      await visitReport('j');
      if(!byId('modal').textContent.includes('$0 due')||byId('modal').querySelector('[name=total]'))throw Error('Subscription billed per visit');
      closeModal();client.rpc=savedRpc;delete customers[0].billing_day;
      byId('content').querySelector('button.primary').click();
      const form=byId('modal').querySelector('form'),f=form.elements;
      if(!byId('planAddress').disabled)throw new Error('Unexpected recurring default');
      f.frequency.value='biweekly';f.frequency.dispatchEvent(new Event('change'));
      f.next_service_date.value='2032-06-01';f.weekday.value='3';f.weekday.dispatchEvent(new Event('change'));
      if(byId('planAddress').disabled||!byId('planPreview').textContent.includes('2032-06-02 · 2032-06-16 · 2032-06-30'))throw new Error('Biweekly dates');
      f.frequency.value='weekly';f.frequency.dispatchEvent(new Event('change'));
      if(!byId('planPreview').textContent.includes('2032-06-09'))throw new Error('Weekly dates');
      closeModal();
      [...byId('content').querySelectorAll('button')].find(b=>b.textContent==='Recurring service').click();
      if(!byId('route_property').value||!byId('planPreview').textContent.includes('12 weeks'))throw new Error('Existing property schedule');
      closeModal();
     }
     if(name==='Assignments'){
      [...byId('content').querySelectorAll('button')].find(b=>b.textContent==='Add crew member').click();
      byId('crewProfileName').value="Pilot O'Brien";
      byId('crewProfileSave').click();await turn();
      if(!byId('content').textContent.includes("Pilot O'Brien")||rows.contractors.length!==2)throw new Error('Scheduling profile missing');
      [...byId('content').querySelectorAll('button')].find(b=>b.textContent==='Check login').click();await turn();
      if(!byId('employeeLinkReview')?.textContent.includes('Waiting for the employee')||byId('employeeLinkReview').querySelector('button'))throw Error('Pending invite allowed');
      closeModal();
     }
     if(name==='Payroll'){
      const date=byId('content').querySelector('input[type="date"]');
      date.value='2026-12-17';date.dispatchEvent(new Event('change'));
      const text=byId('content').textContent;
      if(!text.includes('Download payroll review CSV')||!text.includes('Pilot Worker')||!text.includes('$27.50'))throw new Error('Wrong Thursday total');
      const entry=dbAssignments[0];
      entry.pay_approved=false;
      for(const amount of [27.5,null]){
       entry.agreed_pay=amount;renderPayroll();
       const review=[...byId('content').querySelectorAll('button')].find(b=>b.textContent==='Review pay');
       if(!review)throw Error('Missing checklist review');
       review.click();
       const form=byId('modal').querySelector('form');
       if(!form||!form.elements.reason.required||!!form.elements.amount!==(amount===null))throw Error('Pay edit guard');
       if(amount!==null&&!form.textContent.includes('$27.50'))throw Error('Saved amount missing');
       closeModal();
      }
      entry.pay_approved=true;entry.agreed_pay=27.50;renderPayroll();
     }
     if(name==='Billing'){
      const original=client.rpc,quotes=[];
      client.rpc=async(key,{action,args})=>{
       if(key==='hq_estimate_alerts')return {data:[]};
       if(key!=='hq_estimate_owner')throw Error('Wrong estimate RPC');
       if(action==='list')return {data:quotes};
       if(action==='save'){
        if(args.property_id!=='p'||args.cents!==12345)throw Error('Draft values');
        quotes.push({...args,id:'quote',revision:1,customer:'Pilot Customer',status:'Draft'});
        return {data:quotes[0]};
       }
       throw Error('Unexpected estimate action');
      };
      byId('viewEstimates').click();await turn();
      if(!byId('modal').textContent.includes('No estimates yet'))throw Error('Estimate list shortcut');
      closeModal();
      [...byId('content').querySelectorAll('button')].find(b=>b.textContent.includes('Create estimate')).click();
      const form=byId('modal').querySelector('form');
      const mode=form.elements.mode;
      if(mode.value!=='new'||!form.elements.property_id.disabled||form.elements.customer_name.disabled)throw Error('New customer default');
      form.elements.customer_name.value='QA New';form.elements.address.value='QA Street';
      mode.value='add';mode.dispatchEvent(new Event('change'));
      if(form.elements.customer_id.disabled||!form.elements.customer_name.disabled||form.elements.address.value!=='QA Street')throw Error('Existing customer address');
      mode.value='property';mode.dispatchEvent(new Event('change'));
      if(!form.elements.address.disabled||form.elements.property_id.disabled)throw Error('Existing property');
      form.elements.property_id.value='p';form.elements.amount.value='123.45';form.elements.scope.value='Mulch <test>';
      form.requestSubmit();await turn();
      if(!byId('modal').textContent.includes('$123.45')||!byId('modal').textContent.includes('Mulch <test>'))throw Error('Estimate draft');
      if(byId('modal').querySelector('[data-act="schedule"]'))throw Error('Draft is schedulable');
      Object.assign(quotes[0],{status:'Approved',cadence:'biweekly',rate:'month15'});await openEstimates();
      byId('modal').querySelector('[data-act="schedule"]').click();
      const booking=byId('modal').querySelector('form');
      if(!booking.textContent.includes('Every other week · per month · billed on the 15th'))throw Error('Booking terms');
      booking.elements.weekday.value='3';booking.elements.weekday.dispatchEvent(new Event('change'));
      if(dayOfDate(booking.elements.day.value)!==3)throw Error('Booking weekday');
      if(booking.elements.instructions.value||booking.elements.service.value)throw Error('Estimate terms copied to job');
      quotes[0].job_id='j';await openEstimates();
      if(byId('modal').querySelector('[data-act="schedule"]')||!byId('modal').querySelector('[data-act="view"]'))throw Error('Duplicate booking control');
      closeModal();
      let intake;
      client.rpc=(key,params)=>{
       if(key==='hq_estimate_intake'){
        intake=params.args;return {data:{id:'new'}};
       }
       if(key==='hq_estimate_owner')return {data:quotes};
       return original(key,params);
      };
      byId('createEstimate').click();
      const fresh=byId('modal').querySelector('form');
      Object.entries({customer_name:'QA New',address:'QA Street',amount:'25.05',scope:'Mow',phone:'3525550100'}).forEach(([key,value])=>fresh.elements[key].value=value);
      fresh.elements.cadence.value='weekly';fresh.elements.cadence.dispatchEvent(new Event('change'));
      if(fresh.checkValidity())throw Error('Missing billing choice accepted');
      fresh.elements.rate.value='month1';
      if(!fresh.checkValidity())throw Error('Fresh estimate form blocked');
      await fresh.onsubmit({preventDefault(){}});
      if(intake?.rate!=='month1'||intake.cadence!=='weekly'||intake.cents!==2505||intake.customer_name!=='QA New'||intake.address!=='QA Street'||intake.phone!=='3525550100'||'customer_id' in intake||'property_id' in intake)throw Error('New estimate intake payload');
      closeModal();client.rpc=original;
     }
     if(name==='Billing'&&(!view.includes('$67.25')||!view.includes('Pilot address')))throw new Error('Missing visit');
    }
    billingInvoices=[{id:'billtest',customer_id:'c',status:'unpaid',amount:'76.16',due_date:'2020-01-01'}];
    byId('tabFinance').click();await turn();
    if(!byId('invoiceAging')?.textContent.includes('Past due · $76.16')||byId('financeDetail').textContent.includes('$76.16'))throw Error('Invoice aging and cash separation');
    if(!byId('financeDetail')?.textContent.includes('No records')||document.querySelectorAll('[data-month]').length!==12)throw Error('Cash months');
    if(!byId('accountForecast'))throw Error('Missing account forecast');
    showForecast('2026-12');
    byId('accountForecast').querySelector('[data-scenario]').click();
    const scenario=byId('whatIf');
    for(const [key,value] of Object.entries({sales:'300',crew:'120',extra:'30',target:'40'}))scenario.elements[key].value=value;
    scenario.dispatchEvent(new Event('input'));
    if(!byId('scenarioResult').textContent.includes('50.0%')||!byId('scenarioResult').textContent.includes('$250.00'))throw Error('Target margin');
    closeModal();
    const yearInput=byId('crewYear').querySelector('input');
    yearInput.value='2024';yearInput.dispatchEvent(new Event('change'));await turn();
    if(!byId('crewTotals').textContent.includes('$123.45')||!byId('crewTotals').textContent.includes('Check 12'))throw Error('Crew annual report');
    if(!byId('crewTotals').querySelector('[data-person-csv]')||!byId('crewTotals').textContent.includes('Monthly payments · 2024'))throw Error('Missing monthly breakdown');
    byId('yearPrev').click();await turn();
    if(byId('crewTotals').textContent.includes('$123.45'))throw Error('Previous year leaked');
    byId('addCash').click();
    const cashForm=byId('modal').querySelector('form'),payee=cashForm.elements.worker_id;
    cashForm.elements.category.value='Crew paid';cashForm.elements.category.dispatchEvent(new Event('change'));
    if(!payee.required||payee.disabled||payee.checkValidity())throw Error('Crew selection missing');
    payee.value='w';
    if(new FormData(cashForm).get('worker_id')!=='w')throw Error('Worker ID missing');
    cashForm.elements.category.value='Fuel';cashForm.elements.category.dispatchEvent(new Event('change'));
    if(new FormData(cashForm).has('worker_id'))throw Error('Worker retained on fuel');
    closeModal();
    if(document.querySelectorAll('[data-payroll-month]').length!==12)throw Error('Missing payroll indicators');
    const jump=byId('financeDetail').querySelector('[data-pay-close]');
    if(!jump)throw Error('Friday payroll missing');
    jump.click();
    if(tab!=='payroll'||payPeriodEnd!==jump.dataset.payClose||!byId('content').textContent.includes('Thursday checklist'))throw Error('Wrong payroll week');
    byId('logout').click();await turn();
    if(byId('workspace').getClientRects().length||byId('content').textContent||errors.length)throw new Error('Sign-out '+errors.join(' '));
    document.body.textContent='RESULT verified';
   }catch(err){document.body.textContent='RESULT '+err.message+' '+errors.join(' ')}
  });
 }
 const fixture=inlineVisitPhotos(owner).replace(/<script src="[^"]+"><\/script>/,()=>'<script>('+dashboardFixture.toString()+')()</script>');
 assert.doesNotMatch(fixture,/<script src=/);
 fs.writeFileSync(file,fixture);
 const output=execFileSync(chrome,['--headless','--disable-background-networking','--disable-gpu','--no-first-run','--user-data-dir='+dir+'/profile','--virtual-time-budget=10000','--dump-dom',require('node:url').pathToFileURL(file).href],{encoding:'utf8',timeout:20000,stdio:['ignore','pipe','pipe']});
 assert.equal(output.match(/<body[^>]*>(RESULT [^<]*)/)?.[1],'RESULT verified');
});

test('launch checklist requires every active crew login and excludes closed or declined work',()=>{
 const ctx=vm.createContext({assignmentReady:true,
  dbContractors:[{id:'a',user_id:'u1',active:true},{id:'b',active:true}],
  dbAssignments:[{job_id:'j',contractor_id:'a',status:'Accepted'},{job_id:'j',contractor_id:'b',status:'Offered'}],
  jobs:[{scheduled_date:'2026-12-14'},{scheduled_date:'2026-12-27'},{scheduled_date:'2026-12-28'},
   {scheduled_date:'2026-12-21',status:'Canceled'},{scheduled_date:'2026-12-17',finished_at:'done'}],
  today:()=> '2026-12-14',dateAdd:(_,n)=>'2026-12-'+(14+n),payrollDone:j=>!!j.finished_at});
 vm.runInContext(owner.slice(owner.indexOf('function launchCrewState('),owner.indexOf('function launchReadinessMetrics(')),ctx);
 assert.equal(ctx.launchWindowJobs().length,2);
 assert.equal(ctx.launchCrewState('j'),'unlinked');
 ctx.dbContractors[1].user_id='u2';assert.equal(ctx.launchCrewState('j'),'offered');
 ctx.dbAssignments[1].status='Assigned';assert.equal(ctx.launchCrewState('j'),'accepted');
 ctx.dbContractors[0].active=false;assert.equal(ctx.launchCrewState('j'),'unlinked');
 ctx.dbAssignments.forEach(a=>a.status='Declined');assert.equal(ctx.launchCrewState('j'),'unassigned');
 ctx.assignmentReady=false;assert.equal(ctx.launchCrewState('j'),'unavailable');
});

function fileReviewContext(){
 const elements={reviewOutput:{innerHTML:'',textContent:''}};
 const ctx=vm.createContext({ownerVerified:true,ownerEpoch:1,customers:[],properties:[],jobs:[],
  today:()=> '2026-12-14',$:id=>elements[id],safe:v=>String(v??'').replaceAll('<','&lt;').replaceAll('>','&gt;')});
 const source=owner.slice(owner.indexOf('const reviewFields='),owner.indexOf('function launchCrewState('));
 assert.doesNotMatch(source,/\b(?:fetch|localStorage|sessionStorage|client\.|XMLHttpRequest|sendBeacon)\b/);
 vm.runInContext(source+owner.slice(owner.indexOf('function billingCsvCell('),owner.indexOf('function billingPaymentDraftCsv(')),ctx);
 return ctx;
}
const reviewHeading='customer,lawn_buddy_customer_id,property_address,service,lawn_buddy_date,scheduled_date,amount_as_listed,entry_type,review_note';
const fixtureRow='Sample,external-1,121 Example St,Mow,"Mon, 12/14/2026",2026-12-14,$0.00,Job,';
test('owner local file review parses UTF-8, quoted names, newlines and doubled quotes',()=>{
 const c=fileReviewContext();
 const csv='\uFEFF'+reviewHeading+'\r\n'+fixtureRow.replace('Sample','"Sample, ""LLC"""')+'"Check\naddress"';
 const records=c.parseReviewCsv(csv);
 assert.equal(records[0].customer,'Sample, "LLC"');assert.equal(records[0].review_note,'Check\naddress');
 assert.throws(()=>c.parseReviewCsv('x\n1'),/Missing columns/);
 assert.throws(()=>c.parseReviewCsv(reviewHeading+'\n'+fixtureRow+'"'),/closing quote/);
 assert.throws(()=>c.parseReviewCsv(reviewHeading+'\n'+fixtureRow+',oops'),/column count/);
 assert.throws(()=>c.parseReviewCsv(reviewHeading+',service\n'+fixtureRow+',x'),/Duplicate column/);
});
test('CSV review separates estimates, exact duplicates, mixed visits, holidays and unknown dates',()=>{
 const c=fileReviewContext(),base=c.parseReviewCsv(reviewHeading+'\n'+fixtureRow)[0];
 const list=[base,{...base},{...base,service:'Shrubs'},{...base,entry_type:'Estimate'},
  {...base,scheduled_date:'',lawn_buddy_date:'Today'},
  {...base,scheduled_date:'2026-12-25',lawn_buddy_date:'Fri, 12/25/2026'},
  {...base,scheduled_date:'2027-02-29'},{...base,property_address:'Example Ave'},
  {...base,property_address:'50 Test Ave'},{...base,property_address:'30 Test Ave',amount_as_listed:'$60.00'}];
 const rows=c.reviewPlan(list.map((r,i)=>({...r,number:i+2})),c,c.today());
 assert.equal(c.reviewSubset(rows,'hold').length,7);
 assert.equal(c.reviewSubset(rows,'candidate').length,2);
 assert.equal(c.reviewSubset(rows,'estimate').length,1);
 assert.equal(c.reviewSubset(rows,'amount').length,8);
 assert.match(rows[0].reasons.join(),/duplicate/);assert.match(rows[2].reasons.join(),/Multiple services/);
 assert.match(rows[4].reasons.join(),/relative/);assert.match(rows[5].reasons.join(),/holiday/);
 assert.match(rows[6].reasons.join(),/invalid date/);assert.match(rows[7].reasons.join(),/street number/);
 assert.equal(rows[8].hasAmount,false);assert.equal(rows[9].hasAmount,true);
});
test('review compares address and date with existing HQ stops and guards spreadsheet cells',()=>{
 const c=fileReviewContext(),records=c.parseReviewCsv(reviewHeading+'\n'+fixtureRow);
 c.customers=[{id:'c',name:'Other customer'}];c.properties=[{id:'p',customer_id:'c',address:'121  EXAMPLE St.'}];
 c.jobs=[{id:'j',property_id:'p',scheduled_date:'2026-12-14'}];
 const rows=c.reviewPlan(records,c,c.today());
 assert.match(rows[0].reasons.join(),/already in HQ/);assert.match(rows[0].reasons.join(),/customer/);
 rows[0].customer='=unsafe';assert.ok(c.reviewCsv(rows).includes('"\'=unsafe"'));
});
test('local preview escapes markup and drops file reads that finish after owner sign-out',async()=>{
 const c=fileReviewContext();let resolve;
 const file={size:500,name:'<image>.csv',text:async()=>reviewHeading+'\n'+fixtureRow.replace('Sample','<script>')};
 await c.readReviewFile({files:[file]});
 assert.doesNotMatch(c.reviewResults(),/<script>|<image>/);
 assert.match(c.reviewResults(),/&lt;script&gt;/);
 const delayed=c.readReviewFile({files:[{...file,text:()=>new Promise(r=>{resolve=r})}]});
 c.clearFileReview();c.ownerVerified=false;c.ownerEpoch++;
 resolve(await file.text());await delayed;c.ownerVerified=true;
 assert.equal(c.reviewResults(),'');
});

function rosterContext(){
 const nodes={crewProfileName:{value:"  Pat  O'Brien  "},crewProfileSave:{disabled:false},crewProfileMessage:{isConnected:true}};
 const writes=[];
 const ctx=vm.createContext({$:id=>nodes[id],ownerVerified:true,assignmentReady:true,ownerEpoch:1,session:{user:{id:'owner'}},
  tab:'assignments',dbContractors:[],show(){},closeModal(){},renderAssignments(){},safe:String,
  client:{from(table){
   assert.equal(table,'contractors');
   const chain={select(){return chain},eq(){return chain},limit(){return {data:[]}},
    insert(row){writes.push(row);return chain},single(){return {data:{...writes.at(-1),id:'new',user_id:null}}}};
   return chain;
  }}});
 vm.runInContext(owner.slice(owner.indexOf('function prepareRosterLabels('),owner.indexOf('let assignmentDemo=')),ctx);
 return {ctx,nodes,writes};
}
test('scheduling profile creates one roster row, without login, invitation or pay',async()=>{
 const {ctx,writes,nodes}=rosterContext();
 const e={preventDefault(){}};
 await Promise.all([ctx.saveCrewProfile(e),ctx.saveCrewProfile(e)]);
 assert.equal(writes.length,1);
 assert.deepEqual({...writes[0]},{name:"Pat O'Brien",active:true});
 assert.equal(ctx.dbContractors.length,1);
 nodes.crewProfileName.value="pat o'brien";await ctx.saveCrewProfile(e);
 assert.equal(writes.length,1);
 assert.match(nodes.crewProfileMessage.textContent,/already uses/);
 ctx.ownerVerified=false;nodes.crewProfileName.value='Other';await ctx.saveCrewProfile(e);
 assert.equal(writes.length,1);
});
test('live crew picker disambiguates matching worker names and passes names through attributes',()=>{
 const {ctx}=rosterContext();
 const people=ctx.prepareRosterLabels([{id:'abc-1',name:'Alex'},{id:'abc-2',name:'Alex'}]);
 assert.notEqual(people[0].name,people[1].name);
 assert.deepEqual(people.map(p=>p.rosterName),['Alex','Alex']);
 assert.doesNotMatch(owner,/const contractorRoster=/);
 for(const method of ['assignmentApprove','assignmentPay','assignmentRemove']){
  assert.ok(owner.includes(method+"('${safe(j.id)}',this.dataset.worker"));
 }
});

test('combined review keeps estimates out of scheduling and protects unresolved relative dates',()=>{
 const c=fileReviewContext();
 const rows=c.parseReviewCsv('source,customer,address,service,date,amount,review\n'+
 'a,Example,100 Mock St,Mow,2026-12-13,$0.00,Relative date Today assumed Dec 13; verify\n'+
 'b,Example,150 Mock St,Trim,2026-12-20,$125.00,Estimate: confirm whether scheduled work\n'+
 'c,Example,160 Mock St,Trim,2026-12-21,$40.00,');
 const planned=c.reviewPlan(rows,c,c.today());
 assert.deepEqual(Array.from(planned,r=>r.bucket),['hold','estimate','candidate']);
 assert.match(planned[0].reasons.join(),/relative/);assert.equal(planned[2].lawn_buddy_customer_id,'');
});
test('workbook preview refuses an invalid ZIP and never evaluates formulas',async()=>{
 const c=fileReviewContext();
 await assert.rejects(c.scheduleArchive(new ArrayBuffer(32)),/Cannot read/);
 assert.match(owner,/Save schedule formulas as values before review/);
 assert.match(owner,/total>8000000/);
});
test('review respects the Thursday close, year rollover and unconfirmed dates',()=>{
 const c=fileReviewContext();
 const rows=['2026-12-24','2026-12-25','2026-12-31','2027-01-01','2026-12-30',''].map((scheduled_date,i)=>({scheduled_date,reasons:i===4?['Confirm relative date']:[]}));
 assert.deepEqual(c.reviewWindow(rows,'week:2026-12-31'),rows.slice(1,3));
 assert.deepEqual(c.reviewWindow(rows,'day:2026-12-31'),rows.slice(2,3));
 assert.deepEqual(c.reviewWindow(rows,'undated'),rows.slice(4));
 assert.equal(c.reviewThursday('2027-01-01'),'2027-01-07');
 assert.equal(c.reviewWindow(rows,'day:2026-12-30').length,0);
});

test('Customer review shows the quoted amount and submits a confirmed decision only',async()=>{
 const html=fs.readFileSync(path.join(root,'estimate.html'),'utf8');
 const [script]=inlineScripts(html);
 const fields={details:{},address:{},scope:{},total:{},result:{}},requests=[];
 let confirmed=false;
 const form={querySelector:()=>({value:'Test Customer'})};
 const fixture={location:{hash:'#'+'a'.repeat(64)},document:{querySelector:()=>form,getElementById:id=>fields[id]},
  confirm:()=>confirmed,fetch:async(url,opts)=>{
   assert.ok(url.endsWith('/rpc/hq_estimate_review'));
   const body=JSON.parse(opts.body);requests.push(body);
   return {ok:true,json:async()=>({status:body.decision||'Pending',cents:12345,scope:'<b>Mulch</b>',expires_at:'2032-01-01'})};
  }};
 vm.runInNewContext(script,fixture);await new Promise(setImmediate);
 assert.match(fields.total.textContent,/\$123\.45/);
 assert.equal(fields.scope.textContent,'<b>Mulch</b>');
 const event={preventDefault(){},submitter:{value:'Approved'}};
 form.onsubmit(event);assert.equal(requests.length,1);
 confirmed=true;form.onsubmit(event);await new Promise(setImmediate);
 assert.equal(requests.length,2);assert.equal(requests[1].signer_name,'Test Customer');
 assert.equal(form.hidden,true);assert.match(fields.result.textContent,/Approved/);
});

test('Completed estimate jobs require price review even with routine visit pricing',()=>{
 const code=owner.slice(owner.indexOf('function billingVisitReview('),owner.indexOf('function billingVisitReviewPanel('));
 const result=vm.runInNewContext(code+';billingVisitReview()',{
  billingLoaded:true,pricingReady:true,properties:[{id:'p',customer_id:'c'}],billingInvoices:[],
  jobs:[{id:'test',property_id:'p',from_estimate:true}],payrollDone:()=>true,
  pricingFor:()=>({price_period:'visit',customer_price:50})
 });
 assert.equal(result.visit.length,0);assert.match(result.review[0].reason,/Approved estimate/);
});

test('History separates properties, skipped dates and owner close times from reported times',()=>{
 const src=owner.slice(owner.indexOf('function visitTime('),owner.indexOf('function visitHistory('));
 const ctx=vm.createContext({jobs:[
  {id:'other',property_id:'y',finished_at:'2026-12-17T02:00:00Z'},
  {id:'crew',property_id:'x',scheduled_date:'2026-12-15'},
  {id:'wrong',property_id:'x',status:'Canceled',finished_at:'2026-12-17T02:00:00Z'},
  {id:'unknown',property_id:'x',status:'Completed',scheduled_date:'2026-12-19'},
  {id:'future',property_id:'x',scheduled_date:'2026-12-30'}],
  crewActivityReady:true,crewActivity:[{job_id:'crew',event_type:'completed',created_at:'2026-12-16T02:03:04Z'}],safe:String});
 vm.runInContext(src,ctx);
 assert.equal(ctx.propertyVisits('x').length,2);
 assert.equal(ctx.propertyVisits('x')[0].j.id,'crew');
 assert.match(ctx.visitSummary('x'),/Dec 15, 2026.*9:03:04 PM/);
 ctx.crewActivityReady=false;
 assert.match(ctx.visitSummary('x'),/time unavailable/);
});

test('Photo reports isolate per-visit pricing, both billing days and unavailable links',async()=>{
 const [code]=inlineScripts(fs.readFileSync(path.join(root,'visit.html'),'utf8'));
 for(const day of [null,1,15,'expired']){
  const nodes={},pictures=[];
  const element=id=>nodes[id]??={replaceChildren(){},appendChild(img){pictures.push(img)}};
  const ctx={document:{getElementById:element,createElement:()=>({style:{}})},location:{hash:'#'+'b'.repeat(64)},window:{addEventListener(){}},
   fetch:async()=>({ok:true,json:async()=>day==='expired'?null:{day,cents:day?null:2500,photos:['AAAA','BBBB'],completed:'2026-12-15T17:01:02Z'}})};
  vm.runInNewContext(code,ctx);await new Promise(setImmediate);
  if(day==='expired'){assert.equal(nodes.report.hidden,true);assert.equal(pictures.length,0);continue}
  assert.equal(nodes.report.hidden,false);assert.equal(pictures.length,2);
  assert.match(nodes.total.textContent,day?/\$0.00/:/\$25.00/);
  if(day)assert.match(nodes.terms.textContent,day===1?/1st/:/15th/);
 }
});
test('Monthly accounts are excluded from ordinary per-visit billing even with a saved visit price',()=>{
 const src=owner.slice(owner.indexOf('function billingVisitReview('),owner.indexOf('function billingVisitReviewPanel('));
 const ctx={customers:[{id:'c',billing_day:15}],properties:[{id:'p',customer_id:'c'}],jobs:[{id:'j',property_id:'p'}],
  billingInvoices:[],billingLoaded:true,pricingReady:true,payrollDone:()=>true,pricingFor:()=>({price_period:'visit',customer_price:50})};
 assert.equal(vm.runInNewContext(src+';billingVisitReview()',ctx).visit.length,0);
});
test('Operating cash combines paid invoices and outside receipts without deducting crew twice',()=>{
 const source=owner.slice(owner.indexOf('function cashMonths('),owner.indexOf('function financeEntry('));
 const ctx=vm.createContext({});vm.runInContext(source,ctx);
 const day='2026-12-15';
 const rows=ctx.cashMonths('2027-01',{payments:[{day,cents:50000}],entries:[
 {day,category:'Outside payment',cents:50000},{day,category:'Fuel',cents:10000},
 {day,category:'Crew paid',cents:35000},{day,category:'Refund',cents:10000},
 {day:'2027-01-02',category:'Fuel',cents:1500}]});
 assert.equal(rows.length,12);assert.equal(rows[0].month,'2026-02');
 assert.equal(rows[10].net,45000);assert.equal(rows[10].margin,50);assert.equal(rows[10].crew,35000);
 assert.equal(rows[11].margin,null);assert.equal(rows[11].net,-1500);assert.equal(rows[0].count,0);
});
test('Customer and owner agree on frequency and billing without changing legacy terms',()=>{
 for(const page of [owner,fs.readFileSync(path.join(root,'estimate.html'),'utf8')]){
  const src=page.slice(page.indexOf('function estimateTerms('));
  const fn=vm.runInNewContext('('+src.slice(0,src.indexOf('\n}')+2)+')');
  assert.equal(fn({}),'');
  assert.equal(fn({cadence:'weekly',rate:'visit'}),'Every week · per visit');
  assert.equal(fn({cadence:'biweekly',rate:'month15'}),'Every other week · per month · billed on the 15th');
  assert.equal(fn({cadence:'monthly',rate:'month1'}),'Once a month · per month · billed on the 1st');
 }
});
test('Account forecast counts shared monthly prices once and handles split labor and missing inputs',()=>{
 const src=owner.slice(owner.indexOf('function accountForecast('),owner.indexOf('function forecastScenario('));
 const ctx=vm.createContext({});vm.runInContext(src+owner.slice(owner.indexOf('function billingCsvCell('),owner.indexOf('function billingPaymentDraftCsv(')),ctx);
 const data={customers:[{id:'c',name:'=Test'}],properties:[{id:'p',customer_id:'c'},{id:'q',customer_id:'c'}],assignmentReady:true,pricingReady:true,
 jobs:['p','p','q'].map((property_id,id)=>({property_id,id,scheduled_date:'2026-12-15'})),
 prices:[{customer_id:'c',price_period:'monthly',customer_price:300,labor_period:'monthly',labor_budget:120}],assignments:[]};
 data.jobs.push({...data.jobs[0],id:4,status:'Cancelled'},{...data.jobs[0],id:5,scheduled_date:'2027-01-05'});
 const run=()=>ctx.accountForecast('2026-12',data)[0];
 assert.equal(run().sales,30000);assert.equal(run().jobs.length,3);assert.equal(run().percent,60);
 assert.match(ctx.forecastCsv([run()]),/"'=Test"/);
 data.prices[0].labor_period='visit';assert.equal(run().left,null);
 data.assignments=[{job_id:0,contractor_id:'a',agreed_pay:17.55},{job_id:0,contractor_id:'b',agreed_pay:12.45},{job_id:1,contractor_id:'a',agreed_pay:20},{job_id:2,contractor_id:'b',agreed_pay:35}];
 assert.equal(run().cost,8500);assert.equal(run().left,21500);
 data.assignments[0].agreed_pay=null;assert.equal(run().left,null);
 data.assignments[0].agreed_pay=10;data.prices[0].price_period='visit';assert.equal(run().left,null);
 data.prices=[{customer_id:'c',property_id:'p',price_period:'visit',customer_price:15},{customer_id:'c',property_id:'q',price_period:'monthly',customer_price:30}];
 assert.equal(run().sales,6000);assert.ok(run().left<0);
 data.prices.push({...data.prices[0]});assert.equal(run().left,null);
 data.prices=[];assert.equal(run().percent,null);assert.match(ctx.forecastCsv([run()]),/Missing price/);
});

test('Thursday worksheet holds duplicate pay, missing statuses and offers while retaining split crews',()=>{
 const ctx=vm.createContext({});
 vm.runInContext(owner.slice(owner.indexOf('function weeklyPayRows('),owner.indexOf('function weeklyCloseData(')),ctx);
 const a={job_id:'one',contractor_id:'crew1',status:'Assigned',agreed_pay:'25.75',pay_approved:true};
 const run=rows=>ctx.weeklyPayRows([{id:'one'},{id:'two'}],rows,new Map());
 const b={...a,contractor_id:'crew2',agreed_pay:15.10,status:'Accepted'};
 assert.equal(ctx.paySum(run([a,b])),40.85);
 const held=run([a,b,{...a},{...a,job_id:'two'}]);
 assert.equal(ctx.paySum(held),40.85);assert.match(held[0].reason,/Duplicate/);assert.match(held[2].reason,/Duplicate/);
 for(const status of ['Offered','Pending','Declined','Withdrawn',null,undefined]){
  assert.equal(ctx.paySum(run([{...a,status}])),0);
 }
 for(const agreed_pay of [null,'','bad',-1,2.123])assert.equal(ctx.paySum(run([{...a,agreed_pay}])),0);
 assert.equal(ctx.paySum(run([{...a,pay_approved:false}])),0);
});
test('Close export respects Florida midnight, excludes canceled stops, and distinguishes missing crew from open work',()=>{
 const context=vm.createContext({jobs:[
  {id:'thurs',status:'Completed',finished_at:'2026-12-18T04:59:59Z'},
  {id:'fri',status:'Completed',finished_at:'2026-12-18T05:00:00Z'},
  {id:'missing',status:'Completed',finished_at:'2026-12-14T18:00:00Z'},
  {id:'open',status:'Available',scheduled_date:'2026-12-14'},
  {id:'canceled',status:'Cancelled',finished_at:'2026-12-16T18:00:00Z'},
  {id:'undated',status:'Completed',scheduled_date:'2026-12-17'}],dbAssignments:[{job_id:'thurs',contractor_id:'w',status:'Accepted',pay_approved:true,agreed_pay:35}],
  dbContractors:[{id:'w',name:'Jane'}],nameFor:()=>'=Example',propFor:()=>({address:'Test, FL'})});
 vm.runInContext(owner.slice(owner.indexOf('function payrollJobDate('),owner.indexOf('function payrollOpenReports('))+owner.slice(owner.indexOf('function billingCsvCell('),owner.indexOf('function billingPaymentDraftCsv(')),context);
 const range={start:'2026-12-11',end:'2026-12-17'},data=context.weeklyCloseData(range);
 assert.equal(data.completed.length,2);assert.equal(data.missing.length,1);assert.equal(data.open.length,1);assert.equal(data.undated.length,1);
 const csv=context.weeklyPayCsv(range,data);
 assert.match(csv,/35.00","35.00","Included"/);assert.match(csv,/"'=Example"/);
 assert.match(csv,/Missing assignment/);assert.match(csv,/Open visit/);assert.doesNotMatch(csv,/"fri"|"canceled"/);
});
test('Finish choices require the latest activity of a currently assigned worker on this job',()=>{
 const src=owner.slice(owner.indexOf('function finishReviewData('),owner.indexOf('function finishCloseDay('));
 const ctx=vm.createContext({});vm.runInContext(src,ctx);
 const events=['other','prior','a','a','b','c'].map((contractor_id,i)=>({id:'e'+i,job_id:i?'j':'k',contractor_id,event_type:i===2?'started':'completed'}));
 const assignments=['a','b','c'].map(contractor_id=>({job_id:'j',contractor_id,status:contractor_id==='c'?'Offered':'Accepted'}));
 const result=ctx.finishReviewData({id:'j'},assignments,events,[]);
 assert.equal(result.last_event,'e1');assert.equal(result.crew.length,2);
 assert.equal(result.crew[0].report,null);assert.equal(result.crew[1].report.id,'e4');
});

test('Thursday cutoff holds unconfirmed visits and moves Friday finishes into the next pay week',()=>{
 const ctx=vm.createContext({jobs:[],dbAssignments:[],dbContractors:[{id:'w',name:'Crew'}]});
 vm.runInContext(owner.slice(owner.indexOf('function payrollJobDate('),owner.indexOf('function openPayDay(')),ctx);
 for(const [id,finished_at] of Object.entries({last:'2026-06-12T03:59:59.999Z',next:'2026-06-12T04:00:00Z',held:null})){
  ctx.jobs.push({id,finished_at,scheduled_date:'2026-06-11',status:'Completed'});
  ctx.dbAssignments.push({id,job_id:id,contractor_id:'w',status:'Accepted',pay_approved:true,agreed_pay:id==='last'?20:30});
 }
 const first=()=>ctx.weeklyCloseData({start:'2026-06-05',end:'2026-06-11'});
 assert.equal(ctx.paySum(first().rows),20);
 assert.equal(first().undated[0].id,'held');
 assert.equal(ctx.paySum(ctx.weeklyCloseData({start:'2026-06-12',end:'2026-06-18'}).rows),30);
 const a=ctx.dbAssignments[0];
 assert.equal(first().rows[0].reviewable,false);
 a.pay_approved=false;
 assert.equal(first().rows[0].reviewable,true);
 a.agreed_pay=null;
 assert.equal(first().rows[0].reviewable,true);
 ctx.dbAssignments.push({...a,id:'duplicate'});
 assert.ok(first().rows.every(r=>!r.reviewable));
});

test('Friday payroll comparison spans year end, excludes holds and preserves recorded cash',()=>{
 const ctx=vm.createContext({assignmentReady:true,safe:String,payrollDateLabel:String,dbContractors:[],
  jobs:['2027-01-01T04:59:59Z','2027-01-01T05:00:00Z',null].map((finished_at,id)=>({id,finished_at,status:'Completed'})),
  dbAssignments:[0,1,2].map(job_id=>({job_id,contractor_id:'w',status:'Accepted',agreed_pay:25.50,pay_approved:job_id!==1}))});
 const line=start=>owner.split('\n').find(s=>s.startsWith(start));
 vm.runInContext([line('const dateAdd='),line('function dayOfDate('),line('function payrollPeriodForPayday('),
  owner.slice(owner.indexOf('function payrollJobDate('),owner.indexOf('function openPayDay(')),
  owner.slice(owner.indexOf('function monthPaydays('),owner.indexOf('async function renderFinance('))].join('\n'),ctx);
 const jan=ctx.monthPaydays('2027-01');
 assert.equal(jan.length,5);assert.equal(jan[0].close,'2026-12-31');assert.equal(jan[0].approved,2550);
 assert.equal(jan[1].held,1);assert.equal(jan[1].approved,0);assert.equal(jan[0].undated,1);
 assert.equal(ctx.monthPaydays('2026-12').reduce((n,w)=>n+w.approved,0),0);
 const r=Object.freeze({month:'2027-01',crew:500,net:9000});
 assert.match(ctx.crewCashReview(r,String),/exceeds recorded crew payments by 2050/);
 assert.match(ctx.crewCashReview({...r,crew:3000},String),/exceed approved pay by 450/);
 assert.doesNotMatch(ctx.crewCashReview({...r,crew:2550},String),/exceed/);
 ctx.assignmentReady=false;
 assert.doesNotMatch(ctx.crewCashReview(r,String),/data-pay-close/);
});

test('Cash export separates payroll differences from net and reports unconfirmed visits once',()=>{
 const ctx=vm.createContext({});
 vm.runInContext(owner.slice(owner.indexOf('function payrollFlag('),owner.indexOf('function crewCashReview(')),ctx);
 const payroll={total:11000,gap:1000,held:2,missing:1,undated:3};
 const r={month:'2026-12',income:40000,refund:0,cost:15000,crew:10000,net:25000,count:3,margin:62.5,payroll};
 const lines=ctx.cashReportCsv([r,{...r,month:'2027-01',payroll:{...payroll,gap:-500,total:9500}},{...r,month:'2027-02',payroll:null}]).split('\r\n');
 assert.equal(lines.length,4);
 for(const line of lines)assert.equal(line.split(',').length,14);
 assert.match(lines[1],/250.00,62.50,Recorded,110.00,10.00,2,1,Review,3$/);
 assert.match(lines[2],/95.00,-5.00,2,1,Review,$/);
 assert.match(lines[3],/Recorded,,,,,Unavailable,$/);
 assert.match(ctx.payrollFlag(payroll,String),/more approved.*2 held.*1 missing crew/);
 assert.match(ctx.payrollFlag({...payroll,gap:-500},String),/500 more recorded/);
 assert.equal(ctx.payrollFlag(null,String),'Unavailable');
});

test('Open invoice amounts use calendar days across DST and separate unpaid from ambiguous balances',()=>{
 const ctx=vm.createContext({billingLoaded:false});
 vm.runInContext(owner.slice(owner.indexOf('function invoiceAging('),owner.indexOf('async function renderFinance(')),ctx);
 assert.match(ctx.invoiceAgingPanel(),/unavailable/);
 const item={status:' Sent ',amount:'10.01',due_date:'2026-03-09'};
 const dated=['2026-03-10','2026-03-09','2026-03-08','2026-02-07','2026-02-06','2026-01-08','2026-01-07',null].map(due_date=>({...item,due_date}));
 const skip=['draft','Paid','voided','Cancelled'].map(status=>({...item,status}));
 const verify=[{paid_at:'2026-03-09'},{status:'partial'},{status:null},{amount:-1},{amount:0.123},{due_date:'2026-02-30'},{job_id:'same'},{job_id:'same'}];
 const a=ctx.invoiceAging([...dated,...skip,{...item,amount:0},...verify.map(v=>({...item,...v}))],'2026-03-09');
 assert.deepEqual([...a.buckets],[2002,2002,2002,1001,1001]);
 assert.equal(a.late,5005);assert.equal(a.total,8008);assert.equal(a.review.length,8);
 assert.equal(a.open[0].days,61);assert.equal(a.open.at(-1).days,null);
});

test('Annual crew payments use payment date and worker ID, exclude voids and protect spreadsheet cells',()=>{
 const ctx=vm.createContext({});
 vm.runInContext(owner.slice(owner.indexOf('function annualCrewPaid('),owner.indexOf('function bindCrewYear('))+owner.slice(owner.indexOf('function billingCsvCell('),owner.indexOf('function billingPaymentDraftCsv(')),ctx);
 const a={day:'2026-12-31',category:'Crew paid',worker_id:'a',worker_name:'=Alex',cents:3301};
 const r=ctx.annualCrewPaid([a,{...a,day:'2026-01-01',cents:199},{...a,worker_id:'b'},{...a,day:'2027-01-01'},{...a,voided_at:'now'},{...a,category:'Fuel'},{...a,worker_id:null,cents:50}],2026);
 assert.equal(r.total,6851);assert.equal(r.people.length,3);assert.equal(r.people[0].total,3500);
 assert.equal(r.people[2].name,'Unassigned payments');
 const csv=ctx.annualCrewCsv(r,2026);
 assert.ok(csv.includes('"\'=Alex","a","2","35.00"'));
 assert.equal(csv.split('\n').length,4);
});

test('Crew monthly totals match annual cents and individual exports isolate references',()=>{
 const ctx=vm.createContext({});
 vm.runInContext(owner.slice(owner.indexOf('function annualCrewPaid('),owner.indexOf('function bindCrewYear('))+owner.slice(owner.indexOf('function billingCsvCell('),owner.indexOf('function billingPaymentDraftCsv(')),ctx);
 const e={day:'2024-02-29',category:'Crew paid',worker_name:'Lee',worker_id:'a',cents:1234,memo:'=1+1'};
 const report=ctx.annualCrewPaid([e,{...e,cents:66,memo:'Check "7", cash'},{...e,day:'2024-03-01',cents:55},{...e,worker_id:'b',memo:'Private'}],2024);
 const g=report.people[0];
 assert.deepEqual([...g.months.slice(0,4)],[0,1300,55,0]);
 assert.equal(g.months.reduce((a,b)=>a+b),g.total);
 const detail=ctx.personPaymentsCsv(g);
 assert.equal(detail.split('\r\n').length,4);
 assert.doesNotMatch(detail,/Private/);
 assert.ok(detail.includes('"\'=1+1"')&&detail.includes('"Check ""7"", cash"'));
 assert.ok(ctx.annualCrewCsv(report,2024,3).includes('"13.55","0.00","13.00","0.55",""'));
});

test('Crew pairing is one way and checks the proposed day after adding or replacing stops',()=>{
 const day='2026-12-17',ctx=vm.createContext({alert:()=>{},dbContractors:[{id:'a',name:'A',requiredWorker:'b'},{id:'b',name:'B'}],
 jobs:[1,2,3].map(id=>({id,scheduled_date:id===3?'2026-12-18':day})),dbAssignments:[]});
 vm.runInContext(owner.slice(owner.indexOf('function crewDayIssues('),owner.indexOf('function dispatchDaySummary(')),ctx);
 const a={job_id:1,contractor_id:'a',status:'Offered'},b={job_id:2,contractor_id:'b',status:'Accepted'};
 assert.equal(ctx.checkCrewDay(day,[],[a]),false);
 assert.equal(ctx.checkCrewDay(day,[],[b]),true);
 assert.equal(ctx.checkCrewDay(day,[],[a,{...b,job_id:3}]),false);
 assert.equal(ctx.checkCrewDay(day,[],[a,{...b,job_id:1}]),true);
 ctx.dbAssignments=[a,b];
 assert.equal(ctx.crewDayIssues(day).length,0);
 assert.equal(ctx.checkCrewDay(day,[2],[]),false);
 b.status='Offered';assert.equal(ctx.crewDayIssues(day)[0].blocked,false);
 b.status='Declined';assert.equal(ctx.crewDayIssues(day)[0].blocked,true);
 b.status='Accepted';ctx.jobs[1].status='Cancelled';assert.equal(ctx.crewDayIssues(day)[0].blocked,true);
});

test('Owner landing sends only invite fragments to the same employee portal before starting auth',()=>{
 const src=owner.slice(owner.indexOf('const crewInvite='),owner.indexOf('const today='));
 for(const type of ['invite','recovery','signup','']){
  const hash='#type='+type+'&access_token=fake',redirects=[];
  let created=0;
  vm.runInNewContext(src,{URL_SUPA:'stage',PUBLIC_KEY:'fixture',URLSearchParams,window:{
   location:{hash,replace:s=>redirects.push(s)},supabase:{createClient:()=>{created++}}}});
  assert.deepEqual(redirects,type==='invite'?['/employee.html'+hash]:[]);
  assert.equal(created,type==='invite'?0:1);
 }
});

test('Employee invite and reset setup reject mismatched sessions, expired links and switched identities',async()=>{
 async function run(hash,token,user='u'){
  const nodes={},events={},updates=[];
  const $=id=>nodes[id]??={value:'',textContent:'',addEventListener:(k,f)=>events[id+':'+k]=f,
   classList:{hidden:true,add(){this.hidden=true},remove(){this.hidden=false},toggle(k,on){this.hidden=on}}};
  let current=user,auth;
  const db={auth:{onAuthStateChange(f){auth=f},getSession(){return {data:{session:{access_token:token,user:{id:'u'}}}}},
   getUser(){return {data:{user:{id:current}}}},updateUser(){updates.push(current);return {data:{}}}},
   from(){return {select(){return this},eq(){return this},maybeSingle(){return {data:null}}}}};
  const ctx=vm.createContext({window:{location:{hash,search:'',pathname:'/employee.html'},history:{replaceState(){}},supabase:{createClient:()=>db},addEventListener(){}},
   document:{getElementById:$,addEventListener(){}},navigator:{onLine:true},URLSearchParams,setTimeout});
  vm.runInContext(employee.split('<script>')[1].split('</script>')[0],ctx);
  await new Promise(r=>setImmediate(r));
  assert.equal(vm.runInContext('callback.token',ctx),null);
  const submit=async()=>{
   $('newPassword').value='fixture-only-value';
   await events['resetForm:submit']({preventDefault(){},currentTarget:{querySelector:()=>({})}});
  };
  return {$,submit,updates,switchUser:()=>{current='other';auth('SIGNED_IN',{user:{id:'other'}})}};
 }
 for(const hash of ['#type=invite','#type=invite&access_token=other','#type=invite&error=expired&access_token=matched','#type=recovery&access_token=old']){
  const a=await run(hash,'matched');
  assert.match(a.$('status').textContent,/expired or invalid/);
  await a.submit();assert.equal(a.updates.length,0);
 }
 const wrong=await run('#type=invite&access_token=matched','matched','different');
 await wrong.submit();assert.equal(wrong.updates.length,0);
 const changed=await run('#type=invite&access_token=matched','matched');
 changed.switchUser();await changed.submit();assert.equal(changed.updates.length,0);
 for(const type of ['invite','recovery']){
  const a=await run('#type='+type+'&access_token=matched','matched');
  assert.equal(a.$('resetForm').classList.hidden,false);
  assert.equal(a.$('loginForm').classList.hidden,true);
  assert.equal(a.$('app').classList.hidden,true);
  await a.submit();await a.submit();assert.deepEqual(a.updates,['u']);
  assert.match(a.$('status').textContent,/not linked/);
 }
});

test('Chrome employee invitation waits for owner review and opens only a linked route on recheck',t=>{
 const {execFileSync}=require('node:child_process');
 const chrome=['/usr/bin/google-chrome','/opt/google/chrome/chrome','/usr/lib/chromium/chromium'].find(p=>fs.existsSync(p));
 if(!chrome)return t.skip('Chrome unavailable');
 const dir=fs.mkdtempSync(path.join(require('node:os').tmpdir(),'hq-invite-'));
 t.after(()=>fs.rmSync(dir,{recursive:true,force:true}));
 const file=path.join(dir,'employee.html');
 function setupFixture(){
  const node=id=>document.getElementById(id);
  const visible=id=>!!node(id).getClientRects().length;
  let linked=false,writes=0,reads=0,signout;
  const user={id:'fixture-user'};
  const client={
   auth:{
    getSession(){return {data:{session:{access_token:'fixture',user}}}},
    getUser(){return {data:{user}}},
    onAuthStateChange(fn){signout=()=>fn('SIGNED_OUT',null)},
    updateUser(){writes++;return {data:{user}}},
    signOut(){signout();return {error:null}}
   },
   from(table){
    if(table==='job_assignments')reads++;
    const q={select(){return q},eq(){return q},order(){return q},
     maybeSingle(){return {data:linked?{id:'profile',name:'Pilot employee'}:null}},
     range(){return {data:[]}}};
    return q;
   }
  };
  window.supabase={createClient(){return client}};
  document.addEventListener('DOMContentLoaded',async()=>{
   const tick=()=>new Promise(resolve=>setTimeout(resolve,20));
   try{
    await tick();
    if(location.hash||!visible('resetForm')||visible('loginForm')||visible('app')||reads)throw Error('setup');
    node('newPassword').value='fixture-value-only';
    node('resetForm').requestSubmit();await tick();
    if(writes!==1||reads||!visible('retryLink')||!visible('signout')||visible('app'))throw Error('review gate');
    node('retryLink').click();await tick();
    if(writes!==1||reads||!visible('retryLink'))throw Error('premature access');
    linked=true;node('retryLink').click();await tick();
    if(!reads||!visible('app')||visible('retryLink')||!node('welcome').textContent.includes('Pilot employee'))throw Error('route');
    node('signout').click();await tick();
    if(visible('app')||!visible('loginForm')||visible('retryLink')||node('newPassword').value)throw Error('session clearing');
    document.body.textContent='RESULT passed';
   }catch(err){document.body.textContent='RESULT '+err.message}
  });
 }
 const fixture=inlineVisitPhotos(employee).replace(/<script src="[^"]+"><\/script>/,()=>'<script>('+setupFixture.toString()+')()</script>');
 assert.doesNotMatch(fixture,/<script src=/);
 fs.writeFileSync(file,fixture);
 const url=require('node:url').pathToFileURL(file).href+'#type=invite&access_token=fixture';
 const output=execFileSync(chrome,['--headless','--disable-background-networking','--disable-gpu','--no-first-run','--user-data-dir='+dir+'/profile','--virtual-time-budget=4000','--dump-dom',url],{encoding:'utf8',timeout:20000,stdio:['ignore','pipe','pipe']});
 assert.equal(output.match(/<body[^>]*>(RESULT [^<]*)/)?.[1],'RESULT passed');
});

test('Scheduled accounts group shared prices once and flag repeat dates without assuming a contract',()=>{
 const ctx=vm.createContext({pricingReady:true,safe:String,billingMoney:n=>'$'+n,today:()=> '2026-12-18',payrollDone:j=>!!j.finished_at,
  properties:['a','b'].map(id=>({id,customer_id:'c'})),customers:[{id:'c',name:'Account',billing_day:15}],
  jobs:['a','b','a','a','b','b'].map((property_id,i)=>({property_id,scheduled_date:['2026-12-25','2026-12-18','2027-01-01','2026-12-01','2027-01-02','2027-01-03'][i],status:i===4?'Cancelled':'Available',finished_at:i===5?'done':null})),
  pricing:[{customer_id:'c',customer_price:400,price_period:'monthly'}],recurring:[]});
 vm.runInContext(owner.slice(owner.indexOf('function launchAccounts('),owner.indexOf('function renderLaunchReadiness(')),ctx);
 const panel=()=>ctx.launchAccountPanel();
 assert.equal(panel().split('$400 per month').length,2);
 assert.match(panel(),/2 properties · 3 upcoming visits/);
 assert.match(panel(),/1<\/b> have repeat dates/);
 ctx.recurring.push({property_id:'a',active:true,frequency:'weekly'});
 assert.doesNotMatch(panel(),/Review repeat dates/);
 ctx.pricing.push({customer_id:'c',property_id:'a',customer_price:40,price_period:'visit'});
 assert.match(panel(),/Review pricing.*Check subscription/);
 ctx.pricing=[];assert.match(panel(),/2<\/b> properties need/);
 ctx.pricingReady=false;assert.doesNotMatch(panel(),/Missing price/);
});

test('Two-person visit pay shares one 40% pool and leaves saved pay untouched',()=>{
 const rate={customer_id:'c',property_id:'p',price_period:'visit',customer_price:60};
 const ctx=vm.createContext({customers:[{id:'c'}],pricing:[rate],pricingReady:true,assignmentReady:true,
  payrollDone:j=>!!j.finished_at,propFor:()=>({id:'p',customer_id:'c'}),safe:String,payrollCurrency:v=>'$'+v.toFixed(2)});
 vm.runInContext(owner.slice(owner.indexOf('function twoPersonShare('),owner.indexOf('function renderAssignments(')),ctx);
 const entries=[['B',{pay:30,approved:true}],['A',{pay:null}]],before=JSON.stringify(entries);
 const preview=(job={})=>ctx.twoPersonPreview(job,entries);
 assert.match(preview(),/Crew total \$24.00.*Business share before other costs \$36.00/);
 assert.match(preview(),/A · \$12.00.*B · \$12.00/);
 assert.equal(JSON.stringify(entries),before);
 assert.equal(ctx.twoPersonPreview({},entries.slice(1)),'');
 assert.equal(preview({status:'Canceled'}),'');
 for(let cents=1;cents<=10000;cents++){
  const x=ctx.twoPersonShare(cents/100);
  assert.equal(x.first+x.second,Math.round(cents*2/5));
  assert.equal(x.business+x.pool,cents);
  assert.ok(Math.abs(x.first-x.second)<=1);
 }
 for(const amount of [null,0,-1,NaN,2.555])assert.equal(ctx.twoPersonShare(amount),null);
 assert.doesNotMatch(preview({from_estimate:true}),/Crew total/);
 rate.price_period='monthly';assert.doesNotMatch(preview(),/Crew total/);
 rate.price_period='visit';ctx.customers[0].billing_day=15;assert.doesNotMatch(preview(),/Crew total/);
 ctx.customers[0].billing_day=null;ctx.pricing.push({...rate});assert.doesNotMatch(preview(),/Crew total/);
});
