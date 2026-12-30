'use strict';
// One navigation model for the administrative workspace and the operational workspace.
// The role is always read from the authenticated profile, never from the URL.
const WCB_NAV=(()=>{
 const admin=[
  ['OPERAÇÃO',[
   ['overview','Dashboard','▦','pro'],['agenda','Agenda','▤','team'],['novo','Atendimento','✂','team'],['commands','Comandas','▤','pro'],['cash','Caixa','▣','pro'],['waiting','Lista de espera','◷','pro']]],
  ['GESTÃO',[
   ['clients','Clientes','♙','pro'],['catalog','Produtos','▧','pro'],['stock','Estoque','◫','pro'],['plans','Pacotes e assinaturas','◇','pro'],['loyalty','Fidelidade','✦','pro'],['relationship','Relacionamento','◇','pro'],['reviews','Pós-atendimento','☆','pro'],['suppliers','Fornecedores','▧','pro'],['finance','Financeiro','＄','pro'],['commissions','Comissões','%','pro'],['team','Profissionais','♙','pro'],['payouts','Acertos de comissão','✓','pro']]],
  ['CONFIGURAÇÃO',[
   ['folga','Folgas e bloqueios','◷','team'],['gestao','Serviços e horários','≡','team'],['conta','Minha conta','♙','team'],['permissions','Permissões da equipe','≡','pro']]],
  ['RELATÓRIOS',[
   ['reports','Relatórios','▥','pro'],['goals','Metas e ranking','▦','pro'],['history','Histórico importado','◷','pro'],['import','Importar AppBarber','⇩','pro']]]
 ];
 const staff=[['MEU TRABALHO',[
  ['agenda','Minha agenda','▤','team'],['novo','Atendimento','✂','team'],['comandas','Minhas comandas','▤','team'],['res','Meu desempenho','▥','team'],['my-goals','Minhas metas','◇','team'],['minhas-comissoes','Minhas comissões','%','team'],['folga','Folgas','◷','team'],['conta','Minha conta','♙','team']]]];
 const groups=role=>role==='admin'?admin:role==='barber'?staff:[];
 const items=role=>groups(role).flatMap(g=>g[1]);
 const teamTab=(role,query='')=>{const tab=new URLSearchParams(query).get('aba');return items(role).some(i=>i[0]===tab&&i[3]==='team')?tab:'agenda'};
 const validPro=view=>items('admin').some(i=>i[0]===view&&i[3]==='pro');
 const href=(id,area)=>area==='pro'?'gestao-pro.html'+(id==='overview'?'':'?view='+encodeURIComponent(id)):'painel.html?modo=equipe'+(id==='agenda'?'':'&aba='+encodeURIComponent(id));
 const navHtml=(role,area,active)=>groups(role).map(([label,rows])=>'<div class="nav-caption">'+label+'</div>'+rows.map(([id,title,icon,target])=>{
  const text='<span class="nav-icon" aria-hidden="true">'+icon+'</span><span>'+title+'</span>';
  const current=id===active&&target===area?' aria-current="page"':'';
  if(target===area)return '<button type="button" '+(area==='pro'?'data-view':'data-t')+'="'+id+'"'+current+'>'+text+'</button>';
  return '<a href="'+href(id,target).replace('&','&amp;')+'">'+text+'</a>';
 }).join('')).join('');
 const label=(role,key)=>items(role).find(x=>x[0]===key)?.[1]||'Agenda';
 return {teamTab,validPro,href,navHtml,label};
})();
if(typeof module!=='undefined'&&module.exports)module.exports=WCB_NAV;
