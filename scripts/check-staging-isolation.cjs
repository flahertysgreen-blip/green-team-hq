#!/usr/bin/env node
'use strict';

// Read-only preflight. Never creates users, jobs, or database records.
// Usage: STAGING_SUPABASE_PROJECT_REF=<dedicated-staging-ref> node scripts/check-staging-isolation.cjs
const fs=require('node:fs');
const path=require('node:path');
const productionRef='fwosqywzvxryapgcjpli';
const expected=(process.env.STAGING_SUPABASE_PROJECT_REF||'').trim();
const files=['index.html','employee.html'];
let failed=false;
if(!/^[a-z0-9]{20}$/.test(expected)){
 console.error('BLOCKED: Set STAGING_SUPABASE_PROJECT_REF to the dedicated staging Supabase project ref (20 lowercase letters/digits).');
 failed=true;
}
if(expected===productionRef){
 console.error('BLOCKED: The configured staging project matches the known production project.');
 failed=true;
}
const observed=[];
for(const file of files){
 const source=fs.readFileSync(path.join(__dirname,'..',file),'utf8');
 const refs=[...new Set([...source.matchAll(/https:\/\/([a-z0-9]{20})\.supabase\.co/g)].map(m=>m[1]))];
 observed.push({file,refs});
 if(refs.length!==1||refs[0]!==expected){
  console.error('BLOCKED: '+file+' points to '+(refs.join(', ')||'no detectable Supabase project')+'; expected staging ref '+(expected||'(unset)')+'.');
  failed=true;
 }
}
if(failed){
 console.error('Staging isolation NOT VERIFIED. Do not run pilot writes or employee account tests.');
 process.exitCode=1;
}else{
 console.log('PASS: Both browser entry points reference the dedicated staging project '+expected+'.');
 console.log('NEXT: Verify staging auth/RLS and deployment commit before creating test data.');
}
