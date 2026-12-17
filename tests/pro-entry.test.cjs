const test=require('node:test'),assert=require('node:assert/strict'),fs=require('node:fs'),path=require('node:path'),entry=require('../pro-entry.js');
test('administrador autenticado entra no dashboard por padrão',()=>{assert.equal(entry.destination('admin',''),'gestao-pro.html');assert.equal(entry.destination('admin','?foo=1'),'gestao-pro.html')});
test('agenda antiga explícita e perfis não administradores permanecem no painel da equipe',()=>{assert.equal(entry.destination('admin','?modo=equipe'),null);assert.equal(entry.destination('barber',''),null);assert.equal(entry.destination('unknown','?role=admin'),null);assert.equal(entry.destination(null,'?role=admin'),null)});
test('rota fixa sem redirecionamento aberto',()=>{assert.equal(entry.destination('admin','?next=https://example.com'),'gestao-pro.html');});
test('entrada pública e links internos não formam ciclo',()=>{
 const read=p=>fs.readFileSync(path.join(__dirname,'..',p),'utf8');
 const legacy=read('painel.html'),pro=read('gestao-pro.html'),dash=read('pro-dashboard.js');
 assert.match(legacy,/src="pro-entry.js"/);assert.match(legacy,/const p=await db\(`profiles[\s\S]*?WCB_ENTRY\.destination\(me\.role,location\.search\)/);
 assert.match(pro,/class="primary">Entrar no Gestão PRO/);
 assert.match(pro,/href="painel.html\?modo=equipe"><span class="nav-icon">/);
 assert.ok(!dash.includes('href="painel.html"'));assert.match(legacy,/href="gestao-pro.html">↗ Dashboard PRO/);
});
