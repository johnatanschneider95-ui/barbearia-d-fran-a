const test=require('node:test'),assert=require('node:assert/strict'),nav=require('../pro-nav.js');
test('gestor recebe todos os módulos e links integrados entre as páginas',()=>{
 const main=nav.navHtml('admin','pro','overview'),agenda=nav.navHtml('admin','team','agenda');
 assert.match(main,/data-view="overview" aria-current="page"/);
 assert.match(main,/href="painel.html\?modo=equipe"/);
 assert.match(main,/href="painel.html\?modo=equipe&amp;aba=novo"/);
 assert.match(agenda,/data-t="agenda" aria-current="page"/);
 assert.match(agenda,/href="gestao-pro.html\?view=finance"/);
 assert.match(agenda,/href="gestao-pro.html\?view=commands"/);
 for(const item of ['clients','cash','catalog','plans','loyalty','stock','commissions','team','payouts','history','reports','import'])assert.ok(nav.validPro(item));
 assert.equal(nav.validPro('https://example.com'),false);
});
test('barbeiros não recebem os atalhos administrativos e aba na URL é limitada ao seu papel',()=>{
 const html=nav.navHtml('barber','team','agenda');
 assert.doesNotMatch(html,/gestao-pro\.html|Financeiro|Importar AppBarber|Serviços e horários/);
 assert.match(html,/data-t="comandas"/);
 assert.equal(nav.teamTab('barber','?aba=gestao'),'agenda');
 assert.equal(nav.teamTab('barber','?aba=res'),'res');
 assert.equal(nav.teamTab('admin','?aba=gestao'),'gestao');
 assert.equal(nav.teamTab('admin','?aba=commands'),'agenda');
 assert.equal(nav.teamTab('barber','?aba=https://example.com'),'agenda');
 assert.equal(nav.navHtml('unknown','team','agenda'),'');
});
