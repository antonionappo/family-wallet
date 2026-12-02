import test from 'node:test';
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
const app=readFileSync(new URL('../src/main.tsx',import.meta.url),'utf8');
test('monthly home separates actual and future entries and excludes transfers',()=>{
 assert.match(app,/const homeActual=postedItems\.filter\(x=>visibleWalletIds\.has\(x.wallet_id\)&&!x.transfer_id&&x.occurred_on.startsWith\(homeMonth\)\)/);
 assert.match(app,/const homeFuture=futureItems\.filter\(x=>visibleWalletIds\.has\(x.wallet_id\)&&!x.transfer_id&&x.occurred_on.startsWith\(homeMonth\)\)/);
 assert.match(app,/detailCard\('Previsione mensile',\[\.\.\.actualRows,\.\.\.remainingRows\]\)/);
});
test('variable estimate uses received amount, last three payments or nominal',()=>{
 const source=app.match(/const billEstimate=\(r:Recurring\)=>(\{[^\n]+\});/)[1];
 const estimate=new Function('r','billPayments',source);
 const r={variable_amount:true,amount:180,received_amount:238.78,next_due_on:'2026-12-07'};
 assert.equal(estimate(r,()=>[]),238.78);
 assert.equal(estimate({...r,received_amount:null},()=>[100,80,60,40].map(amount=>({amount,occurred_on:'2026-11-01'}))),80);
 assert.equal(estimate({...r,received_amount:null},()=>[]),180);
 assert.equal(estimate({...r,variable_amount:false},()=>[]),180);
 const delta=[{amount:180,received_amount:238.78},{amount:52,received_amount:51.86},{amount:60,received_amount:52.10}].reduce((n,x)=>n+x.amount-estimate({...r,...x},()=>[]),0);
 assert.equal(Math.round(delta*100),-5074);
});
test('cumulative indicators preserve original totals and show reconciliation',()=>{
 for(const [label,total] of [['Saldo disponibile oggi','totalBalance'],['Saldo con movimenti futuri registrati','totalProjected'],['Previsione fine mese','monthEndEstimate']]){
 assert.ok(app.includes("detailCard('"+label+"'"));
 assert.ok(app.includes('false,'+total+')'));
 }
 assert.match(app,/Differenza da riconciliare/);
 assert.match(app,/Ricorrenza stimata/);
 assert.match(app,/Futuro registrato/);
});
