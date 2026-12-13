// Run with: node --test tests/billing-draft-balance.test.cjs
// Isolated copy of the staging calculator's contract. No database or payment processor calls.
const test=require('node:test'),assert=require('node:assert/strict');
function balance(p,month,drafts){
 const charge=Math.round(Number(p.customer_price)*100);
 if(!Number.isSafeInteger(charge)||charge<0)return {status:'Invalid price',due:null,credit:null,paid:null};
 const matching=drafts.filter(x=>x.pricing_id===p.id&&x.customer_id===p.customer_id&&x.period===month);
 const paid=matching.reduce((sum,x)=>sum+Math.round(Number(x.amount)*100),0);
 if(!Number.isSafeInteger(paid)||paid<0)return {status:'Invalid payment',due:null,credit:null,paid:null};
 return {status:paid===0?'No draft payment':paid<charge?'Partial draft':paid===charge?'Covered by drafts':'Draft overpayment',due:Math.max(0,charge-paid)/100,credit:Math.max(0,paid-charge)/100,paid:paid/100};
}
const p={id:'subscription-A',customer_id:'customer-1',customer_price:200};
const draft=(amount,pricing_id='subscription-A',customer_id='customer-1',period='2026-12')=>({amount,pricing_id,customer_id,period});
test('no draft leaves full amount',()=>assert.deepEqual(balance(p,'2026-12',[]),{status:'No draft payment',due:200,credit:0,paid:0}));
test('partial payments add exactly in cents',()=>assert.deepEqual(balance(p,'2026-12',[draft(50.25),draft(49.75)]),{status:'Partial draft',due:100,credit:0,paid:100}));
test('full payment covers the draft price',()=>assert.equal(balance(p,'2026-12',[draft(200)]).status,'Covered by drafts'));
test('overpayment appears as excess, not negative due',()=>assert.deepEqual(balance(p,'2026-12',[draft(220)]),{status:'Draft overpayment',due:0,credit:20,paid:220}));
test('different property, customer and billing month are excluded',()=>assert.equal(balance(p,'2026-12',[draft(30,'subscription-B'),draft(50,'subscription-A','customer-2'),draft(40,'subscription-A','customer-1','2027-01')]).paid,0));
test('invalid subscription amount cannot be treated as paid',()=>assert.equal(balance({...p,customer_price:-1},'2026-12',[]).status,'Invalid price'));
