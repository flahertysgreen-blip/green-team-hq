const vm=require('node:vm'),fs=require('node:fs'),assert=require('node:assert/strict'),{setTimeout:sleep}=require('node:timers/promises');
// Run from any directory with node tests/employee-route-session.js [cycles].
// Synthetic responses only. Each cycle delays a route read across a session or connection change.
const cycles=Number(process.argv[2]||5);
assert.ok(Number.isSafeInteger(cycles)&&cycles>=5&&cycles<=1000,'Use 5 to 1000 cycles');
const source=fs.readFileSync(require('node:path').resolve(__dirname,'../employee.html'),'utf8').split('<script>')[1].split('</script>')[0];
const hooks={},elements={};
const on=(event,fn)=>hooks[event]=fn;
function $(id){return elements[id]??={value:'',html:'',classList:{add(){},remove(){},toggle(){}},set textContent(t){this.html=t},get textContent(){return this.html},set innerHTML(h){this.html=h},get innerHTML(){return this.html},addEventListener:on,querySelectorAll:()=>[],querySelector:()=>true}}
let version=0,delay=0,enabled=true,auth,reads=0;
const db={auth:{onAuthStateChange(cb){auth=cb},getUser(){return {data:{user:{id:'qa'}}}}},from(table){
 const id=version,ms=delay;reads++;
 const rows={job_assignments:[{id:'a',job_id:'j',status:'Accepted'}],jobs:[{id:'j',property_id:'p',service_type:'Mow',status:'Offered'}],properties:[{id:'p',address:'address-'+id+'-end'}],job_activity:[]};
 const q={select(){return q},eq(){return q},in(){return q},order(){return q},maybeSingle(){return {data:enabled?{id:'c',name:'QA'}:null}},async range(){await sleep(ms);return {data:rows[table]}},then(resolve){setTimeout(()=>resolve({data:rows[table]}),ms)}};
 return q;
}};
const ctx=vm.createContext({console,setTimeout,URLSearchParams,document:{visibilityState:'visible',getElementById:$,addEventListener:on},window:{supabase:{createClient:()=>db},location:{hash:'',search:''},addEventListener:on},navigator:{onLine:true}});
const run=code=>vm.runInContext(code,ctx);
run(source);
(async()=>{
 await sleep(200);let n=0;
 while(n<cycles){
   delay=40+(n%6)*42;
   const pending=run('loadRoute()');
   await sleep(10+(n%5)*52);
   version++;
   delay=2;
   switch(n%5){
    case 0:await run('loadRoute()');break;
    case 1:ctx.navigator.onLine=false;hooks.offline();assert.equal($('printRoute').disabled,true);ctx.navigator.onLine=true;hooks.online();break;
    case 2:hooks.pageshow({persisted:true});break;
    case 3:auth('SIGNED_OUT');assert.equal($('stops').textContent,'');await run('loadIdentity()');break;
    case 4:enabled=false;await run('loadIdentity()');assert.equal($('stops').textContent,'');enabled=true;await run('loadIdentity()');break;
   }
   await pending;await sleep(120);
   assert.ok($('stops').innerHTML.includes('address-'+version+'-end'),JSON.stringify({n,version,status:$('status').textContent,body:$('stops').innerHTML.slice(0,180)}));
   assert.equal(run('loadedRouteDate'),$('date').value);
   n++;
   if(n%20===0)console.log('PASS',n,reads,new Date().toISOString());
   if(n<cycles)await sleep(2300);
 }
 console.log('DONE',n,reads,new Date().toISOString());
})().catch(e=>{console.error(e);process.exitCode=1})