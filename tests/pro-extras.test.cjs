const test=require('node:test'),assert=require('node:assert/strict'),x=require('../pro-extra-core.js'),nav=require('../pro-nav.js');
test('retorno considera somente visita conhecida e fuso de São Paulo',()=>{
 assert.equal(x.daysSince(null,'2026-12-20'),null);
 assert.equal(x.daysSince('2026-12-01T01:00:00Z','2026-12-20'),20);
 assert.equal(x.daysSince('2026-12-20T11:00:00Z','2026-12-20'),0);
});
test('aniversário é opcional e valida dia e mês sem inferir idade',()=>{
 assert.equal(x.birthdayValid(2,29),true);assert.equal(x.birthdayValid(2,30),false);assert.equal(x.birthdayValid(4,31),false);assert.equal(x.birthdayValid(null,4),false);
});
test('WhatsApp somente forma válida, mensagem codificada e sem envio automático',()=>{
 assert.equal(x.phone('(41) 99999-9999'),'5541999999999');
 assert.equal(x.phone('123'),null);assert.equal(x.whatsapp('123','oi'),null);
 const u=new URL(x.whatsapp('41999999999','Olá & bom dia'));assert.equal(u.hostname,'wa.me');assert.equal(u.searchParams.get('text'),'Olá & bom dia');
});
test('metas sem alvo não produzem percentuais e ranking não aparece para barbeiros',()=>{
 assert.equal(x.percent(4,0),null);assert.equal(x.percent(12,10),120);assert.equal(x.goalMonth('2026-12'),'2026-12-01');assert.equal(x.goalMonth('2026-13'),null);
 for(const k of ['waiting','relationship','permissions','goals'])assert.ok(nav.validPro(k));
 const html=nav.navHtml('barber','team','my-goals');assert.match(html,/Minhas metas/);assert.doesNotMatch(html,/Metas e ranking|Lista de espera|Relacionamento|Permissões da equipe/);
});
