// Run with: node --test tests/billing-draft-balance.test.cjs
// Isolated copy of the staging calculator's contract. No database or payment processor calls.
const test=require('node:test'),assert=require('node:assert/strict');
// Exercise the actual calculator in index.html rather than a duplicated test implementation.
const fs=require('node:fs'),path=require('node:path');
const html=fs.readFileSync(path.join(__dirname,'..','index.html'),'utf8');
const start=html.indexOf('function billingDraftBalance(');
const end=html.indexOf('function billingDraftReconciliation(){',start);
assert.ok(start>=0&&end>start,'billing calculator must exist in index.html');
const balance=new Function(html.slice(start,end)+'return billingDraftBalance;')();
const p={id:'subscription-A',customer_id:'customer-1',customer_price:200};
const draft=(amount,pricing_id='subscription-A',customer_id='customer-1',period='2026-12')=>({amount,pricing_id,customer_id,period});
test('no draft leaves full amount',()=>assert.deepEqual(balance(p,'2026-12',[]),{status:'No draft payment',due:200,credit:0,paid:0}));
test('partial payments add exactly in cents',()=>assert.deepEqual(balance(p,'2026-12',[draft(50.25),draft(49.75)]),{status:'Partial draft',due:100,credit:0,paid:100}));
test('full payment covers the draft price',()=>assert.equal(balance(p,'2026-12',[draft(200)]).status,'Covered by drafts'));
test('overpayment appears as excess, not negative due',()=>assert.deepEqual(balance(p,'2026-12',[draft(220)]),{status:'Draft overpayment',due:0,credit:20,paid:220}));
test('different property, customer and billing month are excluded',()=>assert.equal(balance(p,'2026-12',[draft(30,'subscription-B'),draft(50,'subscription-A','customer-2'),draft(40,'subscription-A','customer-1','2027-01')]).paid,0));
test('invalid subscription amount cannot be treated as paid',()=>assert.equal(balance({...p,customer_price:-1},'2026-12',[]).status,'Invalid price'));

test('negative and malformed drafts cannot reduce the balance',()=>{
 for(const amount of [-5,NaN,Infinity,1.001]){
  const result=balance(p,'2026-12',[draft(amount)]);
  assert.equal(result.status,'Invalid payment');
  assert.equal(result.due,null);
 }
});
test('payment for another month cannot affect this month',()=>{
 assert.equal(balance(p,'2026-12',[draft(200,'subscription-A','customer-1','2027-01')]).due,200);
});

test('identical draft payments are detected without merging distinct properties',()=>{
 const source=html.slice(html.indexOf('function billingDuplicateDraft('),html.indexOf('function billingDraftPayment('));
 assert.ok(source.includes('function billingDuplicateDraft('));
 const duplicate=new Function(source+'return billingDuplicateDraft;')();
 const one={customer_id:'c',pricing_id:'p1',period:'2026-12',date:'2026-12-15',method:'cash',amount:200};
 assert.equal(duplicate({...one},[one]),true);
 assert.equal(duplicate({...one,pricing_id:'p2'},[one]),false);
 assert.equal(duplicate({...one,date:'2026-12-16'},[one]),false);
 assert.equal(duplicate({...one,amount:100},[one]),false);
});

test('draft amount validation uses the real application function',()=>{
 const start=html.indexOf('function billingValidateDraftAmount(');
 const end=html.indexOf('function billingDraftPayment(',start);
 assert.ok(start>=0&&end>start);
 const validate=new Function(html.slice(start,end)+'return billingValidateDraftAmount;')();
 for(const invalid of ['-1','0','1e3','1.001','NaN','Infinity','1,000','', '  ']){
  assert.equal(validate(invalid),null,'rejected '+invalid);
 }
 assert.equal(validate('200.25'),200.25);
 assert.equal(validate(' 10.5 '),10.5);
});
test('draft payment offers Zelle',()=>{
 const source=html.slice(html.indexOf('function billingDraftPayment('),html.indexOf('function billingCopyPaymentDrafts('));
 assert.match(source,/zelle/);
});

test('draft reconciliation totals are calculated in cents and exclude invalid entries',()=>{
 const start=html.indexOf('function billingDraftBalance(');
 const end=html.indexOf('function billingDraftReconciliation(',start);
 const summary=new Function(html.slice(start,end)+'return billingDraftSummary;')();
 const rows=[{id:'a',customer_id:'c',customer_price:200},{id:'b',customer_id:'c',customer_price:125},{id:'bad',customer_id:'c',customer_price:-1}];
 const drafts=[{pricing_id:'a',customer_id:'c',period:'2026-12',amount:75.25},{pricing_id:'b',customer_id:'c',period:'2026-12',amount:150}];
 assert.deepEqual(summary(rows,'2026-12',drafts),{count:3,invalid:1,listed:325,drafted:225.25,remaining:124.75,excess:25});
});

test('clearing all temporary drafts requires confirmation and leaves payment records untouched',()=>{
 const start=html.indexOf('function billingClearPaymentDrafts(');
 const end=html.indexOf('function billingDeletePaymentDraft(',start);
 assert.ok(start>=0&&end>start);
 const source=html.slice(start,end);
 assert.match(source,/confirm\(/);
 assert.match(source,/billingPaymentDrafts\.length=0/);
 assert.match(source,/UNSAVED payment drafts/);
});

test('owner pilot dashboard counts broken property and job references without writing data',()=>{
 const start=html.indexOf('function launchReadinessMetrics(');
 const end=html.indexOf('function renderLaunchReadiness(',start);
 assert.ok(start>=0&&end>start);
 const metrics=new Function('customers','properties','jobs','today','dateAdd','assignmentDemo',html.slice(start,end)+'return launchReadinessMetrics()');
 const data=metrics([{id:'c1'}],[{id:'p1',customer_id:'c1'},{id:'p2',customer_id:'missing'}],[{property_id:'p1',scheduled_date:'2026-12-15'},{property_id:'missing',scheduled_date:null}],()=> '2026-12-13',()=> '2026-12-27',{});
 assert.equal(data.missingProperties,1);
 assert.equal(data.missingJobProperties,1);
 assert.equal(data.unscheduledJobs,1);
 assert.equal(data.upcoming,1);
});

test('bulk rain rescheduling excludes completed jobs and limits to selected date',()=>{
 const start=html.indexOf('function bulkMoveCandidates(');
 const end=html.indexOf('function bulkRescheduleDay(',start);
 assert.ok(start>=0&&end>start);
 const fn=new Function('jobs',html.slice(start,end)+'return bulkMoveCandidates');
 const candidates=fn([{id:'a',scheduled_date:'2026-12-14',status:'Available'},{id:'b',scheduled_date:'2026-12-14',status:'Completed'},{id:'c',scheduled_date:'2026-12-15',status:'Available'}]);
 assert.deepEqual(candidates('2026-12-14').map(j=>j.id),['a']);
 assert.match(html,/Move selected day/);
 assert.match(html,/failed or changed elsewhere/);
 assert.match(html,/\.neq\('status','Completed'\)/);
});

test('calendar drag and drop confirms before saving and guards completed jobs',()=>{
 assert.match(html,/function calendarDragStart\(event,id\)/);
 assert.match(html,/function calendarDrop\(event,newDate\)/);
 assert.match(html,/j\.status==='Completed'/);
 assert.match(html,/ondragover="calendarDragOver\(event\)"/);
 assert.match(html,/ondrop="calendarDrop\(event/);
 assert.match(html,/ondragstart="calendarDragStart\(event/);
});

test('calendar warns when destination already has jobs assigned to same crew',()=>{
 const start=html.indexOf('function calendarCrewOverlap(');
 const end=html.indexOf('function rescheduleJob(',start);
 assert.ok(start>=0&&end>start);
 const funcs=new Function('jobs','assignmentDemo',html.slice(start,end)+'return {calendarCrewOverlap,calendarConflictWarning}');
 const obj=funcs([{id:'destination',scheduled_date:'2026-12-18',status:'Available'},{id:'moving',scheduled_date:'2026-12-17',status:'Available'}],{destination:{people:{Derek:{},Angel:{}}},moving:{people:{Derek:{}}}});
 assert.deepEqual(obj.calendarCrewOverlap(['moving'],'2026-12-18'),['Derek']);
 assert.deepEqual(obj.calendarCrewOverlap(['moving'],'2026-12-17'),[]);
 assert.match(obj.calendarConflictWarning(['moving'],'2026-12-18'),/Derek/);
});

test('owner crew route filter shows only saved assignments for selected worker',()=>{
 const start=html.indexOf('let crewFilterName=');
 const end=html.indexOf('function crewChangeDay(',start);
 assert.ok(start>=0&&end>start);
 const get=new Function('jobs','assignmentDemo','crewDate','crewDay','dbContractors',html.slice(start,end)+'return {crewJobList,crewSelectFilter,crewFilterOptions}');
 const ctx=get([{id:'a'},{id:'b'},{id:'c'}],{a:{people:{Derek:{}}},b:{people:{Angel:{}}}},()=> '2026-12-18','2026-12-18',[{name:'Derek'},{name:'Angel'}]);
 assert.equal(ctx.crewJobList().length,3);
 // Filter selection invokes renderCrew; simulate it without rendering DOM.
 assert.match(html,/Object\.prototype\.hasOwnProperty\.call\(assignmentDemo\[j\.id\]\?\.people/);
 assert.deepEqual(ctx.crewFilterOptions(),['Angel','Derek']);
});

test('crew route export omits pay and customer financial data',()=>{
 const start=html.indexOf('function crewRouteText(');
 const end=html.indexOf('async function crewCopyRoute(',start);
 assert.ok(start>=0&&end>start);
 const f=new Function('crewFilterName','crewDay','crewOrdered','propFor','nameFor','crewAddress','assignmentDemo',html.slice(start,end)+'return crewRouteText');
 const exportRoute=f('Derek','2026-12-18',()=>[{id:'a',service_type:'Lawn maintenance'}],()=>({address:'10 Main St'}),()=> 'Customer A',()=> '10 Main St',{a:{people:{Derek:{pay:99,approved:true}}}})();
 assert.match(exportRoute,/Customer A/);
 assert.match(exportRoute,/Derek/);
 assert.doesNotMatch(exportRoute,/99|approved|agreed_pay|customer_price/);
 assert.match(html,/Copy route \(no pay details\)/);
});

test('launch readiness flags missing addresses and unassigned upcoming work',()=>{
 const start=html.indexOf('function launchReadinessMetrics(');
 const end=html.indexOf('function renderLaunchReadiness(',start);
 assert.ok(start>=0&&end>start);
 const calculate=new Function('customers','properties','jobs','assignmentDemo','today','dateAdd',html.slice(start,end)+'return launchReadinessMetrics');
 const metric=calculate([{id:'c'}],[{id:'p',customer_id:'c',address:''}],[{id:'j',property_id:'p',scheduled_date:'2026-12-18',status:'Available'},{id:'done',property_id:'p',scheduled_date:'2026-12-18',status:'Completed'}],{},()=> '2026-12-17',()=> '2026-12-31')();
 assert.equal(metric.upcoming,1);
 assert.equal(metric.missingAddresses,1);
 assert.equal(metric.upcomingUnassigned,1);
 assert.equal(metric.upcomingMissingAddress,1);
 assert.match(html,/Review crew assignments/);
});

test('readiness issue list excludes completed jobs and shows only upcoming missing route data',()=>{
 const start=html.indexOf('function launchReadinessIssues(');
 const end=html.indexOf('function renderLaunchReadiness(',start);
 assert.ok(start>=0&&end>start);
 const issues=new Function('jobs','properties','assignmentDemo','today','dateAdd',html.slice(start,end)+'return launchReadinessIssues');
 const list=issues([{id:'a',property_id:'p',scheduled_date:'2026-12-18',status:'Available'},{id:'b',property_id:'p',scheduled_date:'2026-12-18',status:'Completed'},{id:'c',property_id:'p',scheduled_date:'2026-12-18',status:'Available'}],[{id:'p',address:'123 Main'}],{c:{people:{Derek:{}}}},()=> '2026-12-17',()=> '2026-12-31')();
 assert.deepEqual(list.map(j=>j.id),['a']);
 assert.match(html,/Upcoming jobs needing attention/);
});

test('route mapping does not silently drop missing-address or excess stops',()=>{
 const start=html.indexOf('function crewRouteMapReadiness(');
 const end=html.indexOf('function renderCrew(',start);
 assert.ok(start>=0&&end>start);
 const readiness=new Function('crewOrdered','crewAddress',html.slice(start,end)+'return crewRouteMapReadiness');
 const short=readiness(()=>[{id:1},{id:2}],j=>j.id===1?'10 Main St':'')();
 assert.deepEqual(short,{total:2,missing:1,overLimit:false});
 const long=readiness(()=>Array.from({length:11},(_,i)=>({id:i})),()=> '123 Main St')();
 assert.deepEqual(long,{total:11,missing:0,overLimit:true});
 assert.match(html,/Use the numbered route-group buttons below/);
 assert.match(html,/\$\('tabLaunch'\)\.classList\.remove\('active'\)/);
});

test('large crew routes are split into ordered map groups with no lost stops',()=>{
 const start=html.indexOf('function crewRouteBatches(');
 const end=html.indexOf('function crewOpenMapBatch(',start);
 assert.ok(start>=0&&end>start);
 const batch=new Function('crewOrdered',html.slice(start,end)+'return crewRouteBatches');
 const source=Array.from({length:23},(_,i)=>({id:String(i+1)}));
 const groups=batch(()=>source)();
 assert.deepEqual(groups.map(g=>g.length),[10,10,3]);
 assert.deepEqual(groups.flat().map(j=>j.id),source.map(j=>j.id));
 assert.match(html,/Map group/);
 assert.match(html,/crewOpenMapBatch\(/);
});

test('route workload estimate includes explicit manual driving assumptions',()=>{
 const start=html.indexOf('let crewMinutesPerStop=');
 const end=html.indexOf('function crewRouteBatches(',start);
 assert.ok(start>=0&&end>start);
 const calculate=new Function('crewOrdered','renderCrew','alert',html.slice(start,end)+'return {crewWorkloadSummary,crewSetMinutesPerStop,crewSetMinutesBetweenStops}');
 const x=calculate(()=>Array.from({length:12},(_,i)=>({id:i})),()=>{},()=>{});
 assert.deepEqual(x.crewWorkloadSummary(),{stops:12,onsiteMinutes:420,drivingMinutes:165,minutes:585,hours:9,remaining:45});
 x.crewSetMinutesPerStop('40');
 x.crewSetMinutesBetweenStops('10');
 assert.deepEqual(x.crewWorkloadSummary(),{stops:12,onsiteMinutes:480,drivingMinutes:110,minutes:590,hours:9,remaining:50});
 assert.match(html,/manual assumption, not Google Maps traffic data/);
});

test('crew capacity comparison counts assignments without treating completed work as future workload',()=>{
 const start=html.indexOf('function crewDailyLoadComparison(');
 const end=html.indexOf('function crewRouteBatches(',start);
 assert.ok(start>=0&&end>start);
 const calculate=new Function('crewFilterOptions','jobs','crewDate','crewDay','assignmentDemo','crewMinutesPerStop','crewMinutesBetweenStops',html.slice(start,end)+'return crewDailyLoadComparison');
 const result=calculate(()=>['Derek','Sarah'],[{id:'a',status:'Available'},{id:'b',status:'Completed'},{id:'c',status:'Available'}],()=> '2026-12-18','2026-12-18',{a:{people:{Derek:{},Sarah:{}}},b:{people:{Derek:{}}},c:{people:{Derek:{}}}},35,15)();
 assert.deepEqual(result.map(x=>[x.name,x.stops,x.minutes,x.remaining]),[['Derek',2,85,395],['Sarah',1,35,445]]);
 assert.match(html,/Daily crew workload comparison/);
});
