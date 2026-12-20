'use strict';
const EXTRAS=(()=>{
 const statusLabel={waiting:'Aguardando',offered:'Horário oferecido',booked:'Agendado',cancelled:'Cancelado'};
 const flags=[['can_book','Criar agendamentos'],['can_reschedule','Remarcar horários'],['can_start','Iniciar atendimentos e comandas'],['can_add_items','Adicionar serviços e produtos às comandas']];
 let waitFilter='open',crmTab='return',crmDays=60,crmQuery='',crmPage=0,reminderHours=48,month=null;
 const wa=(number,message,caption='Abrir WhatsApp')=>{const url=WCB_EXTRA.whatsapp(number,message);return url?'<a class="secondary compact" href="'+esc(url)+'" target="_blank" rel="noopener noreferrer">'+esc(caption)+'</a>':'—'};
 const checkbox=(name,labelText,checked=false)=>'<label class="extra-check"><input type="checkbox" name="'+esc(name)+'" '+(checked?'checked':'')+'><span>'+esc(labelText)+'</span></label>';
 const safe=(view,gen)=>active===view&&generation===gen;
 const error=(title,e)=>heading(title,'')+'<div class="notice error">'+esc(errorText(e))+'</div>';
 async function waiting(){
  const gen=generation;
  try{
   const [rows,clients,bs,ss]=await Promise.all([list('wcb_waitlist?select=*,clients(name,phone,whatsapp_opt_in),services(name),barbers(name)&order=requested_date,created_at'),list('clients?select=id,name,phone&order=name,id'),list('barbers?select=id,name&active=eq.true&order=name'),list('services?select=id,name&active=eq.true&order=name')]);
   if(!safe('waiting',gen))return;
   const open=rows.filter(r=>['waiting','offered'].includes(r.status)),shown=waitFilter==='open'?open:rows;
   $('#screen').innerHTML=heading('Lista de espera','Preencha horários vagos com pedidos de clientes.','<button class="primary" id="wait-new">+ Solicitação</button>')+
    '<div class="stats">'+stat('Aguardando',open.filter(r=>r.status==='waiting').length)+stat('Horário oferecido',open.filter(r=>r.status==='offered').length)+stat('Agendados',rows.filter(r=>r.status==='booked').length)+'</div>'+
    '<div class="card"><div class="toolbar">'+label('Situação',select('wait-filter',[['open','Pendentes'],['all','Todos']],waitFilter))+'</div>'+table(['Cliente','Serviço','Profissional','Data desejada','Situação','Ação'],shown.map(r=>[esc(r.clients?.name||'Cliente'),esc(r.services?.name||'Serviço'),esc(r.barbers?.name||'Qualquer profissional'),esc(r.requested_date),pill(statusLabel[r.status],r.status==='waiting'?'warn':r.status==='cancelled'?'gray':''),['waiting','offered'].includes(r.status)?btn('Buscar encaixe','data-wait-slot="'+esc(r.id)+'"')+' '+btn('Cancelar','data-wait-cancel="'+esc(r.id)+'"'):'—']))+'</div>';
   $('select[name=wait-filter]').onchange=e=>{waitFilter=e.target.value;render()};
   $('#wait-new').onclick=()=>modal('Adicionar à lista de espera',form(
    label('Cliente',select('client',[['','Selecione'],...clients.map(x=>[x.id,x.name+' · '+x.phone])]))+label('Serviço',select('service',[['','Selecione'],...ss.map(s=>[s.id,s.name])]))+
    label('Profissional',select('barber',[['','Qualquer profissional'],...bs.map(b=>[b.id,b.name])]))+
    label('Data desejada',input('date','date',today(),'required min="'+today()+'"'))+label('Observação',input('note','text','','maxlength="300"')),'Registrar'),async f=>{
     if(!f.get('client')||!f.get('service'))throw Error('dados_invalidos');
     await db('wcb_waitlist',{method:'POST',headers:{Prefer:'return=minimal'},body:JSON.stringify({client_id:f.get('client'),service_id:f.get('service'),barber_id:f.get('barber')||null,requested_date:f.get('date'),note:required(f.get('note'))||null})});showToast('Solicitação registrada.');
    });
   $('#screen').querySelectorAll('[data-wait-cancel]').forEach(b=>b.onclick=async()=>{if(!confirm('Cancelar esta solicitação da lista de espera?'))return;try{await db('wcb_waitlist?id=eq.'+encodeURIComponent(b.dataset.waitCancel),{method:'PATCH',headers:{Prefer:'return=minimal'},body:JSON.stringify({status:'cancelled'})});showToast('Solicitação cancelada.');render()}catch(e){showToast(errorText(e),true)}});
   $('#screen').querySelectorAll('[data-wait-slot]').forEach(b=>b.onclick=()=>slots(rows.find(r=>r.id===b.dataset.waitSlot),bs));
  }catch(e){if(safe('waiting',gen))$('#screen').innerHTML=error('Lista de espera',e)}
 }
 function slots(r,bs){
  const candidates=r.barber_id?bs.filter(x=>x.id===r.barber_id):bs,request=crypto.randomUUID();let seq=0;
  modal('Encaixe · '+r.clients?.name,'<p>'+esc(r.services?.name)+' · '+esc(r.requested_date)+'</p>'+(r.note?'<p class="muted">'+esc(r.note)+'</p>':'')+form(label('Profissional',select('barber',candidates.map(b=>[b.id,b.name])))+label('Horário disponível','<select name="slot" required disabled><option value="">Carregando…</option></select>')+'<div class="wide" id="wait-offer"></div>','Confirmar agendamento'),async f=>{
   if(!f.get('slot')||!confirm('Registrar o agendamento neste horário e concluir a lista de espera?'))throw Error('dados_invalidos');
   await rpc('wcb_waitlist_book',{p_id:r.id,p_barber:f.get('barber'),p_start:f.get('slot'),p_appointment:request});showToast('Agendamento registrado na agenda.');
  });
  const f=$('#modal-body form'),b=f.querySelector('select[name=barber]'),s=f.querySelector('select[name=slot]'),submit=f.querySelector('[type=submit]'),offer=$('#wait-offer');submit.disabled=true;
  const updateOffer=()=>{submit.disabled=!s.value;offer.innerHTML=s.value&&r.clients?.whatsapp_opt_in?wa(r.clients.phone,'Olá, '+r.clients.name+'! Surgiu um horário na Barbearia D’França para '+r.services?.name+' em '+dateTime(s.value)+'. Gostaria de confirmar?','Oferecer pelo WhatsApp')+' <button type="button" class="secondary compact" id="wait-offered">Marcar como oferecido</button>':'';
   if($('#wait-offered'))$('#wait-offered').onclick=async()=>{try{await db('wcb_waitlist?id=eq.'+encodeURIComponent(r.id),{method:'PATCH',headers:{Prefer:'return=minimal'},body:JSON.stringify({status:'offered'})});showToast('Oferta registrada manualmente.')}catch(e){showToast(errorText(e),true)}}};
  async function load(){const n=++seq;s.disabled=true;submit.disabled=true;s.innerHTML='<option>Buscando…</option>';offer.innerHTML='';if(!b.value)return;
   try{const results=await rpc('wcb_schedule_slots',{p_barber:b.value,p_service:r.service_id,p_day:r.requested_date,p_appointment:null});if(seq!==n||!f.isConnected)return;s.innerHTML='<option value="">'+(results.length?'Selecione':'Sem horários livres')+'</option>'+results.map(x=>'<option value="'+esc(x.starts_at)+'">'+esc(dateTime(x.starts_at))+'</option>').join('');s.disabled=!results.length;updateOffer()}catch(e){if(seq===n&&f.isConnected){s.innerHTML='<option value="">Indisponível</option>';offer.textContent=errorText(e)}}}
  b.onchange=load;s.onchange=updateOffer;load();
 }
 async function relationship(){
  const gen=generation;
  try{
   const [clients,reminders]=await Promise.all([rpc('wcb_relationship_clients',{}),rpc('wcb_due_reminders',{p_hours:reminderHours})]);
   if(!safe('relationship',gen))return;
   const now=today(),monthNum=+now.slice(5,7),dayNum=+now.slice(8,10);
   const data=clients.map(c=>({...c,inactive:WCB_EXTRA.daysSince(c.last_visit,now)})),inactive=data.filter(c=>c.inactive!==null&&c.inactive>=crmDays),birthdays=data.filter(c=>c.birthday_month===monthNum);
   $('#screen').innerHTML=heading('Relacionamento','Retorno, aniversários e lembretes de atendimento.')+
    '<div class="stats">'+stat('Sem visita há '+crmDays+' dias',inactive.length,'Somente histórico conhecido')+stat('Aniversários neste mês',birthdays.length)+stat('Lembretes pendentes',reminders.filter(r=>!r.recorded_at&&r.authorized).length,'Próximas '+reminderHours+' horas')+'</div>'+
    '<div class="card"><div class="toolbar">'+[['return','Retorno'],['birthday','Aniversários'],['reminder','Lembretes'],['contacts','Preferências de contato']].map(([id,label])=>'<button class="'+(crmTab===id?'primary':'secondary')+'" data-crm-tab="'+id+'">'+label+'</button>').join('')+'</div><div id="crm-content"></div></div>';
   $('#screen').querySelectorAll('[data-crm-tab]').forEach(b=>b.onclick=()=>{crmTab=b.dataset.crmTab;crmQuery='';crmPage=0;render()});
   const C=$('#crm-content');
   if(crmTab==='reminder'){
    C.innerHTML='<div class="notice">Os lembretes são preparados automaticamente conforme a agenda. Envio manual pelo WhatsApp; integração automática de mensagens ainda não configurada.</div><div class="toolbar">'+label('Antecedência',select('reminder-hours',[[24,'24 horas'],[48,'48 horas'],[72,'72 horas']],reminderHours))+'</div>'+table(['Horário','Cliente','Serviço','Profissional','Situação','Ação'],reminders.map(r=>[esc(dateTime(r.starts_at)),esc(r.client_name),esc(r.service_name),esc(r.barber_name),pill(!r.authorized?'Sem autorização':r.recorded_at?'Envio registrado':'Pendente',r.authorized?'':'warn'),!r.authorized||r.recorded_at?'—':wa(r.phone,'Olá, '+r.client_name+'! Lembrete do seu horário na Barbearia D’França: '+dateTime(r.starts_at)+' · '+r.service_name+' com '+r.barber_name+'.')+' '+btn('Marcar enviado','data-reminder="'+esc(r.id)+'"')]));
    $('select[name=reminder-hours]').onchange=e=>{reminderHours=+e.target.value;render()};
    C.querySelectorAll('[data-reminder]').forEach(b=>b.onclick=async()=>{if(!confirm('Confirma que a mensagem já foi enviada manualmente pelo WhatsApp?'))return;const r=reminders.find(x=>x.id===b.dataset.reminder);try{await rpc('wcb_mark_reminder',{p_id:r.id,p_start:r.starts_at});showToast('Envio manual registrado.');render()}catch(e){showToast(errorText(e),true)}});
    return;
   }
   let candidates=crmTab==='return'?inactive.sort((a,b)=>b.inactive-a.inactive):crmTab==='birthday'?birthdays.sort((a,b)=>a.birthday_day-b.birthday_day):data;
   C.innerHTML=(crmTab==='return'?'<p class="muted">Clientes sem visita conhecida não são classificados como inativos. '+data.filter(c=>c.inactive===null).length+' clientes não têm histórico de atendimento suficiente.</p>':'')+
    '<div class="toolbar">'+(crmTab==='return'?label('Sem visita há pelo menos',select('crm-days',[[30,'30 dias'],[60,'60 dias'],[90,'90 dias'],[180,'180 dias']],crmDays)):'')+label('Buscar cliente',input('crm-search','text',crmQuery,'placeholder="Nome ou telefone" autocomplete="off"'))+'</div><div id="crm-rows"></div>';
   function draw(){
    const q=WCB.fold(crmQuery),digits=crmQuery.replace(/\D/g,''),filtered=candidates.filter(c=>!q||WCB.fold(c.name).includes(q)||digits&&String(c.phone).includes(digits));const pages=Math.max(1,Math.ceil(filtered.length/40));crmPage=Math.min(crmPage,pages-1);
    $('#crm-rows').innerHTML=table(['Cliente',crmTab==='birthday'?'Aniversário':'Última visita','Contato promocional','Ação'],filtered.slice(crmPage*40,(crmPage+1)*40).map(c=>[esc(c.name),esc(crmTab==='birthday'?String(c.birthday_day).padStart(2,'0')+'/'+String(c.birthday_month).padStart(2,'0')+(c.birthday_day===dayNum?' · Hoje':''):c.inactive===null?'Sem histórico':c.inactive+' dias atrás'),pill(c.marketing_opt_in?'Autorizado':'Não autorizado',c.marketing_opt_in?'':'warn'),(crmTab!=='contacts'&&c.marketing_opt_in?wa(c.phone,WCB_EXTRA.greeting(c.name,crmTab==='birthday'?'birthday':'return'))+' ':'')+btn('Preferências','data-contact="'+esc(c.id)+'"')]))+
     '<div class="toolbar"><button class="secondary" id="crm-prev" '+(!crmPage?'disabled':'')+'>Anterior</button><span>Página '+(crmPage+1)+' de '+pages+'</span><button class="secondary" id="crm-next" '+(crmPage+1>=pages?'disabled':'')+'>Próxima</button></div>';
    $('#crm-prev').onclick=()=>{crmPage--;draw()};$('#crm-next').onclick=()=>{crmPage++;draw()};C.querySelectorAll('[data-contact]').forEach(b=>b.onclick=()=>editContact(data.find(x=>x.id===b.dataset.contact)));
   }
   draw();$('input[name=crm-search]').oninput=e=>{crmQuery=e.target.value;crmPage=0;draw()};if($('select[name=crm-days]'))$('select[name=crm-days]').onchange=e=>{crmDays=+e.target.value;crmPage=0;render()};
  }catch(e){if(safe('relationship',gen))$('#screen').innerHTML=error('Relacionamento',e)}
 }
 function editContact(c){
  modal('Preferências · '+c.name,'<p>Registre aniversário somente se informado pelo cliente. Marque autorização promocional apenas após consentimento específico; não é a mesma autorização para agendamentos.</p>'+form(label('Dia de aniversário',input('day','number',c.birthday_day??'','min="1" max="31"'))+label('Mês de aniversário',select('month',[['','Não informado'],...Array.from({length:12},(_,i)=>[i+1,new Date(2026,i,1).toLocaleDateString('pt-BR',{month:'long'})])],c.birthday_month??''))+checkbox('marketing','Cliente autorizou receber mensagens de retorno e aniversário',c.marketing_opt_in),'Salvar preferências'),async f=>{
   let d=f.get('day')?+f.get('day'):null,m=f.get('month')?+f.get('month'):null;if((d!==null||m!==null)&&!WCB_EXTRA.birthdayValid(m,d))throw Error('dados_invalidos');
   await db('wcb_contact_preferences?on_conflict=client_id',{method:'POST',headers:{Prefer:'resolution=merge-duplicates,return=minimal'},body:JSON.stringify({client_id:c.id,birthday_day:d,birthday_month:m,marketing_opt_in:f.get('marketing')==='on',updated_at:new Date().toISOString()})});showToast('Preferências registradas.');
  });
 }
 async function goals(){
  if(!month)month=today().slice(0,7);
  const gen=generation;try{
   const rows=await rpc('wcb_goal_progress',{p_month:WCB_EXTRA.goalMonth(month)});if(!safe('goals',gen))return;
   const gp=(n,t)=>{const v=WCB_EXTRA.percent(n,t);return v===null?'Sem meta':'<div class="extra-progress"><progress max="100" value="'+Math.min(100,v)+'"></progress><small>'+v+'%</small></div>'};
   $('#screen').innerHTML=heading('Metas e produtividade','Metas individuais e ranking por vendas das comandas finalizadas.')+
    '<div class="card"><div class="toolbar">'+label('Mês',input('goal-month','month',month,'required'))+'</div>'+table(['Posição por vendas','Profissional','Comandas','Serviços','Produtos','Vendas','Meta comandas','Meta vendas','Ação'],rows.map((r,i)=>[esc(i+1),esc(r.name),esc(r.commands),esc(r.services),esc(r.products),esc(money(r.sales_cents)),r.target_commands?esc(r.target_commands)+' '+gp(r.commands,r.target_commands):'Sem meta',r.target_sales_cents?esc(money(r.target_sales_cents))+' '+gp(r.sales_cents,r.target_sales_cents):'Sem meta',btn('Definir meta','data-goal="'+esc(r.barber_id)+'"')]))+'<p class="muted">Apenas dados da Gestão PRO; cada comanda conta uma vez por profissional participante.</p></div>';
   $('input[name=goal-month]').onchange=e=>{if(WCB_EXTRA.goalMonth(e.target.value)){month=e.target.value;render()}};
   $('#screen').querySelectorAll('[data-goal]').forEach(b=>b.onclick=()=>editGoal(rows.find(r=>r.barber_id===b.dataset.goal)));
  }catch(e){if(safe('goals',gen))$('#screen').innerHTML=error('Metas e produtividade',e)}
 }
 function editGoal(r){modal('Meta mensal · '+r.name,form(label('Comandas no mês',input('commands','number',r.target_commands??0,'required min="0" max="100000" step="1"'))+label('Vendas no mês (R$)',input('sales','text',(r.target_sales_cents??0)/100,'required inputmode="decimal"')),'Salvar meta'),async f=>{
   const n=+f.get('commands');if(!Number.isInteger(n)||n<0)throw Error('dados_invalidos');await db('wcb_monthly_goals?on_conflict=barber_id,month',{method:'POST',headers:{Prefer:'resolution=merge-duplicates,return=minimal'},body:JSON.stringify({barber_id:r.barber_id,month:WCB_EXTRA.goalMonth(month),target_commands:n,target_sales_cents:validCents(f.get('sales'))})});showToast('Meta definida.');
  })}
 async function permissions(){
  const gen=generation;try{
   const [bs,settings]=await Promise.all([list('barbers?select=id,name&active=eq.true&order=name'),list('wcb_staff_controls?select=*')]);if(!safe('permissions',gen))return;
   $('#screen').innerHTML=heading('Permissões da equipe','Personalize o que cada profissional pode fazer. O administrador mantém o acesso completo.')+bs.map(b=>{
    const r=settings.find(s=>s.barber_id===b.id)||{};return '<form class="card extra-permissions" data-permission="'+esc(b.id)+'"><h2>'+esc(b.name)+'</h2>'+flags.map(([k,l])=>checkbox(k,l,r[k]!==false)).join('')+'<button class="primary" type="submit">Salvar permissões</button></form>';
   }).join('')+'<div class="notice">Essas opções restringem ações operacionais. Nenhuma permissão concede aos barbeiros acesso ao caixa, estoque administrativo ou financeiro geral.</div>';
   $('#screen').querySelectorAll('[data-permission]').forEach(f=>f.onsubmit=async e=>{e.preventDefault();if(!confirm('Salvar essas permissões para o profissional selecionado?'))return;const submit=f.querySelector('[type=submit]');submit.disabled=true;try{const data=new FormData(f),row={barber_id:f.dataset.permission,updated_at:new Date().toISOString()};flags.forEach(([k])=>row[k]=data.get(k)==='on');await db('wcb_staff_controls?on_conflict=barber_id',{method:'POST',headers:{Prefer:'resolution=merge-duplicates,return=minimal'},body:JSON.stringify(row)});showToast('Permissões salvas.')}catch(e){showToast(errorText(e),true)}finally{submit.disabled=false}});
  }catch(e){if(safe('permissions',gen))$('#screen').innerHTML=error('Permissões',e)}
 }
 return {waiting,relationship,goals,permissions};
})();
