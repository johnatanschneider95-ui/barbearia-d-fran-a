'use strict';
const TEAM=(()=>{
 async function show(){
  const gen=generation;
  try{
   const [staffRows,snapshot]=await Promise.all([list('rpc/wcb_professionals_list?select=*&order=active.desc,name,id'),rpc('wcb_snapshot_history',{p_dataset:'professionals',p_offset:0,p_limit:50})]);
   if(active!=='team'||gen!==generation)return;
   const records=snapshot||[],match=x=>staffRows.filter(s=>WCB.fold(s.name)===WCB.fold(x.payload?.name)||x.payload?.alias&&WCB.fold(s.name)===WCB.fold(x.payload.alias));
   $('#screen').innerHTML=heading('Profissionais','Cadastro, comissões gerais e situação de acesso da equipe.','<button class="primary" id="team-new">+ Novo profissional</button>')+
    '<div class="stats">'+stat('Profissionais ativos',staffRows.filter(s=>s.active).length)+stat('Com acesso vinculado',staffRows.filter(s=>s.profile_linked).length)+stat('Rascunhos sem acesso',staffRows.filter(s=>!s.profile_linked).length)+'</div>'+
    '<div class="card"><h2>Equipe cadastrada</h2>'+table(['Nome','Situação','Acesso da equipe','Comissão geral','Ação'],staffRows.map(s=>[esc(s.name),pill(s.active?'Ativo':'Inativo',s.active?'':'gray'),pill(s.profile_linked?'Vinculado':'Pendente',s.profile_linked?'':'warn'),esc(pct(s.commission_pct)),btn('Editar','data-staff-edit="'+esc(s.id)+'"')]))+'</div>'+
    '<div class="card"><h2>Conferência AppBarber</h2>'+table(['Nome na origem','Apelido','Correspondência'],records.map(r=>{const matches=match(r);return [esc(r.payload?.name||'—'),esc(r.payload?.alias||'—'),matches.length===1?pill(matches[0].name):pill('Revisar','warn')]}))+'<p class="muted">A conferência é por nome ou apelido. Não cria contas duplicadas nem altera vínculos de login automaticamente.</p></div>'+
    '<div class="card"><h2>Permissões</h2><div class="list-row"><span>Administrador</span><b>Todos os módulos administrativos</b></div><div class="list-row"><span>Barbeiros</span><b>Painel da equipe</b></div><p class="muted">O cadastro novo começa inativo e sem acesso. A criação ou vinculação do login deve ser feita de forma segura; não é possível definir senha por esta tela. As regras específicas por serviço ou produto prevalecem sobre a comissão geral nas novas comandas.</p><a class="secondary" href="gestao-pro.html?view=permissions">Personalizar permissões da equipe</a> <a class="secondary" href="painel.html?modo=equipe">Abrir agenda e equipe</a></div>';
   $('#team-new').onclick=()=>edit(null);$('#screen').querySelectorAll('[data-staff-edit]').forEach(b=>b.onclick=()=>edit(staffRows.find(s=>s.id===b.dataset.staffEdit)));
  }catch(e){if(active==='team'&&gen===generation)$('#screen').innerHTML=heading('Profissionais','Gestão da equipe')+'<div class="notice error">'+esc(errorText(e))+'</div>'}
 }
 function edit(s){
  const id=s?.id||crypto.randomUUID();
  const fields=label('Nome público',input('name','text',s?.name||'','required maxlength="150"'))+
   label('Cor na agenda',input('color','color',/^#[0-9a-fA-F]{6}$/.test(s?.color||'')?s.color:'#D4AF37','required'))+
   label('Biografia',input('bio','text',s?.bio||'','maxlength="1000"'))+
   label('Comissão geral (%)',input('pct','text',s?.commission_pct??'','inputmode="decimal" placeholder="Não alterar"'))+
   label('Situação',select('active',s?.profile_linked||s?.active?[['true','Ativo'],['false','Inativo']]:[['false','Inativo · acesso pendente']],String(!!s?.active)));
  modal(s?'Editar profissional':'Novo profissional','<p>Nome, biografia e situação também aparecem na agenda/site de clientes. Desativar não exclui o profissional nem sua conta; agendamentos futuros e comandas abertas impedem a desativação. Nenhum vínculo de login ou senha será alterado.</p>'+
   form(fields,'Salvar profissional'),async f=>{
    const raw=required(f.get('pct')),rate=raw?WCB.percentage(raw):null;if(raw&&rate===null)throw new Error('dados_invalidos');
    await rpc('wcb_save_professional',{p_id:id,p_name:required(f.get('name')),p_bio:required(f.get('bio')),p_color:f.get('color'),p_active:f.get('active')==='true',p_pct:rate});showToast('Profissional salvo. Acesso de login preservado.');
   });
 }
 return {show};
})();
