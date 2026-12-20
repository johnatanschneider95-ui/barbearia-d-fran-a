const test=require('node:test'),assert=require('node:assert/strict'),p=require('../pro-profissional.js'),nav=require('../pro-nav.js');
test('período próprio: dia, mês, ano e limite com datas válidas',()=>{
 assert.deepEqual(p.period('month','2026-12-20'),{from:'2026-12-01',to:'2026-12-20'});
 assert.deepEqual(p.period('year','2026-12-20'),{from:'2026-01-01',to:'2026-12-20'});
 assert.deepEqual(p.period('day','2026-12-20'),{from:'2026-12-20',to:'2026-12-20'});
 assert.equal(p.validPeriod('2026-02-30','2026-03-02'),false);
 assert.equal(p.validPeriod('2026-12-20','2026-12-19'),false);
 assert.equal(p.validPeriod('2025-01-01','2026-12-20'),false);
 assert.equal(p.validPeriod('2026-01-01','2026-12-31'),true);
});
test('comissões respeitam o tipo de regra e os valores preservados',()=>{
 assert.equal(p.ruleLabel({commission_mode:'pct',commission_pct:25.5}),'25,5%');
 assert.match(p.ruleLabel({commission_mode:'fixed',commission_fixed_cents:150}),/1,50 por unidade/);
 assert.equal(p.ruleLabel({commission_mode:null}),'A definir');
 assert.equal(p.commandTotal([{unit_price_cents:4000,quantity:1,discount_cents:500},{unit_price_cents:1500,quantity:2,discount_cents:0}]),6500);
 assert.equal(p.commissionStatus('paid'),'Acertada');
});
test('menu de barbeiro tem extrato individual, sem finanças do dono',()=>{
 const html=nav.navHtml('barber','team','minhas-comissoes');
 assert.match(html,/data-t="minhas-comissoes" aria-current="page"/);
 assert.match(html,/Minhas comissões/);
 assert.doesNotMatch(html,/gestao-pro\.html|Acertos de comissão|Financeiro|Estoque|Importar AppBarber/);
 assert.equal(nav.teamTab('barber','?aba=minhas-comissoes'),'minhas-comissoes');
 assert.equal(nav.teamTab('admin','?aba=minhas-comissoes'),'agenda');
});
