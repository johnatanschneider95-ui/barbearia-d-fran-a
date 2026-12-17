'use strict';
const DASHBOARD=(()=>{
 const TZ='America/Sao_Paulo', OPEN=new Set(['pending','confirmed']), ACTIVE=new Set(['pending','confirmed','completed']);
 const STATUS={pending:'Pendente',confirmed:'Confirmado',completed:'Concluído',cancelled:'Cancelado',no_show:'Não compareceu'};
 const MONTHS=['Janeiro','Fevereiro','Março','Abril','Maio','Junho','Julho','Agosto','Setembro','Outubro','Novembro','Dezembro'];
 const moneyNumber=v=>v===null||v===undefined||v===''||typeof v==='boolean'||!Number.isFinite(Number(v))?null:Math.round(Number(v)*100);
 const isoDay=(v=new Date())=>new Date(v).toLocaleDateString('sv-SE',{timeZone:TZ});
 const civil=s=>new Date(s+'T12:00:00Z');
 const dayPlus=(s,n)=>{const d=civil(s);d.setUTCDate(d.getUTCDate()+n);return d.toISOString().slice(0,10)};
 const monthStart=s=>s.slice(0,7)+'-01';
 function monthPlus(s,n){const d=civil(monthStart(s));d.setUTCMonth(d.getUTCMonth()+n);return d.toISOString().slice(0,10)}
 const monthBounds=s=>({start:monthStart(s),end:monthPlus(s,1)});
 const boundary=s=>new Date(s+'T00:00:00-03:00').toISOString(); // current Brazilian civil dates (dashboard 2020+)
 const hour=s=>new Date(s).toLocaleTimeString('pt-BR',{timeZone:TZ,hour:'2-digit',minute:'2-digit',hourCycle:'h23'});
 const clock=s=>{const [h,m]=hour(s).split(':').map(Number);return h*60+m};
 const minutes=v=>String(Math.floor(v/60)).padStart(2,'0')+':'+String(v%60).padStart(2,'0');
 const dateLabel=s=>civil(s).toLocaleDateString('pt-BR',{timeZone:'UTC',weekday:'long',day:'numeric',month:'long'});
 const monthLabel=s=>MONTHS[Number(s.slice(5,7))-1]+' '+s.slice(0,4);
 const shortDay=s=>s.slice(8,10)+'/'+s.slice(5,7);
 const rel=x=>Array.isArray(x)?x[0]:x;
 const client=x=>rel(x.clients)?.name||'Cliente não informado';
 const service=x=>rel(x.services)?.name||'Serviço não informado';
 const barber=x=>rel(x.barbers)?.name||'Profissional não informado';
 const initials=n=>String(n||'').trim().split(/\s+/).filter(Boolean).slice(0,2).map(x=>x.slice(0,1)).join('').toUpperCase()||'—';
 const isVisible=x=>ACTIVE.has(x.status);
 const sorted=rows=>[...rows].sort((a,b)=>String(a.starts_at).localeCompare(String(b.starts_at))||String(a.id).localeCompare(String(b.id)));
 const values=x=>Array.isArray(x.payments)?x.payments:(x.payments?[x.payments]:[]);
 function summarize(rows){
  const completed=rows.filter(x=>x.status==='completed');
  let paid=0,paymentRecords=0,missingPaymentAmounts=0;
  for(const x of completed) for(const v of values(x)){
   const c=moneyNumber(v?.amount);if(c===null){missingPaymentAmounts++;continue}paid+=c;paymentRecords++;
  }
  return {appointments:rows.filter(isVisible).length,completed:completed.length,open:rows.filter(x=>OPEN.has(x.status)).length,
   cancelled:rows.filter(x=>['cancelled','no_show'].includes(x.status)).length,clients:new Set(completed.map(x=>x.client_id).filter(Boolean)).size,
   missingClients:completed.filter(x=>!x.client_id).length,paid,paymentRecords,missingPaymentAmounts};
 }
 function weeks(rows,day){
  const {start,end}=monthBounds(day),result=[];
  for(let d=start;d<end;d=dayPlus(d,7)){
   const next=dayPlus(d,7)<end?dayPlus(d,7):end,subset=rows.filter(x=>{const local=isoDay(x.starts_at);return local>=d&&local<next});
   result.push({start:d,end:dayPlus(next,-1),...summarize(subset)});
  }
  return result;
 }
 // Build a timeline by professional; overlapping slots are placed in parallel lanes.
 function timeline(rows,staffRows,day){
  const records=sorted(rows.filter(isVisible)),people=new Map();
  for(const p of staffRows||[])people.set(String(p.id),{id:String(p.id),name:p.name||'Profissional',events:[]});
  for(const row of records){
   const key=String(row.barber_id||'unknown');if(!people.has(key))people.set(key,{id:key,name:barber(row),events:[]});
   const from=clock(row.starts_at),to=isoDay(row.ends_at)>day?1440:clock(row.ends_at);
   if(!Number.isFinite(from)||!Number.isFinite(to)||to<=from)continue;
   people.get(key).events.push({row,from,to});
  }
  let min=records.length?1440:480,max=records.length?0:1200;
  for(const col of people.values()){
   const lanes=[];
   for(const event of col.events){
    min=Math.min(min,event.from);max=Math.max(max,event.to);
    let lane=lanes.findIndex(end=>end<=event.from);if(lane===-1){lane=lanes.length;lanes.push(0)}
    lanes[lane]=event.to;event.lane=lane;
   }
   col.lanes=Math.max(1,lanes.length);
  }
  if(max<=min){min=480;max=1200}
  min=Math.max(0,Math.floor(min/60)*60);
  max=Math.min(1440,Math.ceil(max/60)*60);
  // Keep a useful time ruler around the recorded appointments; not business hours.
  if(max-min<360){const extra=360-(max-min);max=Math.min(1440,max+Math.ceil(extra/120)*60);min=Math.max(0,max-360)}
  return {min,max,columns:[...people.values()],records};
 }
 let selectedDay=isoDay(),seq=0,cache=null;
 const queryRange=(start,end,fields,tail='')=>'appointments?select='+fields+'&starts_at=gte.'+encodeURIComponent(boundary(start))+'&starts_at=lt.'+encodeURIComponent(boundary(end))+'&order=starts_at.asc,id.asc'+tail;
 const monthFields='id,client_id,starts_at,status,payments(amount)';
 const dayFields='id,barber_id,starts_at,ends_at,status,price,clients(name),services(name),barbers(name)';
 const fmtCount=n=>n===null||n===undefined?'—':Number(n).toLocaleString('pt-BR');
 const pctHeight=(n,max)=>Math.max(0,Math.min(100,Math.round(n/Math.max(1,max)*100)));
 const statusClass=x=>x.status==='completed'?'done':x.status==='confirmed'?'confirmed':'pending';
 const statusTag=x=>'<span class="dash-status '+statusClass(x)+'">'+esc(STATUS[x.status]||x.status||'Não informado')+'</span>';
 const icon=(n)=>'<span class="dash-symbol" aria-hidden="true">'+n+'</span>';
 const head=(title,sub,action='')=>'<div class="dash-panel-head"><div><h2>'+esc(title)+'</h2>'+(sub?'<p>'+esc(sub)+'</p>':'')+'</div>'+action+'</div>';
 const unavailable=message=>'<div class="dash-empty"><strong>Consulta indisponível</strong><p>'+esc(message)+'</p></div>';
 const emptyPanel=(title,message)=>'<div class="dash-empty"><strong>'+esc(title)+'</strong><p>'+esc(message)+'</p></div>';
 const navButton=(id,label,txt)=>'<button type="button" id="'+id+'" class="dash-icon" aria-label="'+esc(label)+'" title="'+esc(label)+'">'+txt+'</button>';
 function metric(label,value,note,color,symbol){
  return '<article class="dash-metric '+color+'">'+icon(symbol)+'<div class="dash-metric-label">'+esc(label)+'</div><strong>'+esc(value)+'</strong><div class="dash-metric-note">'+esc(note)+'</div></article>';
 }
 function metrics(rows){
  const s=rows?summarize(rows):null;
  return '<div class="dash-kpis">'+metric('Agendamentos',fmtCount(s?.appointments),s?fmtCount(s.open)+' em aberto · '+fmtCount(s.cancelled)+' cancelados/faltas':'Dados não disponíveis','bronze','▤')+
   metric('Atendimentos concluídos',fmtCount(s?.completed),'Agendamentos finalizados no mês','green','✓')+
   metric('Clientes atendidos',fmtCount(s?.clients),s?.missingClients?fmtCount(s.missingClients)+' sem cliente identificado':'Clientes únicos nos concluídos','blue','♙')+
   metric('Pagamentos registrados',money(s&&s.paymentRecords?s.paid:(s&&s.completed===0?0:null)),s?(s.missingPaymentAmounts?'Valores informados · registros incompletos':s.paymentRecords?fmtCount(s.paymentRecords)+' registros em atendimentos concluídos':'Sem pagamentos registrados'):'Dados não disponíveis','gold','R$')+'</div>';
 }
 function calendar(day,rows){
  const start=monthStart(day),end=monthPlus(day,1),first=(civil(start).getUTCDay()+6)%7,nd=Number(dayPlus(end,-1).slice(8,10)),counts={};
  for(const row of rows||[]){if(isVisible(row)){const k=isoDay(row.starts_at);counts[k]=(counts[k]||0)+1}}
  let cells=['S','T','Q','Q','S','S','D'].map(d=>'<span class="dash-weekday">'+d+'</span>').join('');
  for(let i=0;i<first;i++)cells+='<span aria-hidden="true"></span>';
  for(let i=1;i<=nd;i++){
   const d=start.slice(0,7)+'-'+String(i).padStart(2,'0'),n=counts[d],title=shortDay(d)+(n?' · '+n+' agendamentos':'');
   cells+='<button type="button" class="dash-date '+(d===day?'selected ':'')+(d===isoDay()?'is-today ':'')+(n?'has-appointments':'')+'" data-dash-date="'+d+'" aria-label="'+esc(title)+'" aria-pressed="'+String(d===day)+'">'+i+'</button>';
  }
  return '<div class="dash-calendar"><div class="dash-cal-head"><strong>'+esc(monthLabel(day))+'</strong><div>'+navButton('dash-prev-month','Mês anterior','‹')+navButton('dash-next-month','Próximo mês','›')+'</div></div><div class="dash-calendar-grid">'+cells+'</div><div class="dash-calendar-key"><i></i> Dias com agendamentos</div></div>';
 }
 function eventButton(event,col,min,scale,idx){
  const {row,from,to,lane}=event,top=(from-min)*scale,height=(to-from)*scale,width=100/col.lanes,left=lane*width;
  return '<button type="button" class="dash-event '+statusClass(row)+(height<43?' short':'')+'" style="top:'+top.toFixed(1)+'px;height:'+Math.max(1,height-2).toFixed(1)+'px;left:'+left.toFixed(3)+'%;width:calc('+width.toFixed(3)+'% - 4px)" data-dash-appointment="'+idx+'" title="'+esc(hour(row.starts_at)+' · '+service(row)+' · '+client(row))+'"><small>'+esc(hour(row.starts_at)+'–'+hour(row.ends_at))+'</small><b>'+esc(service(row))+'</b><span>'+esc(client(row))+'</span></button>';
 }
 function schedule(day,rows,staffRows,lookup){
  const heading=head('Agenda do dia',dateLabel(day),'<div class="dash-day-actions">'+navButton('dash-prev-day','Dia anterior','‹')+'<button class="dash-today" id="dash-today">Hoje</button>'+navButton('dash-next-day','Próximo dia','›')+'</div>');
  if(!rows)return heading+unavailable('Não foi possível carregar os agendamentos deste dia.');
  const view=timeline(rows,staffRows,day),records=view.records;
  const summary='<div class="dash-schedule-summary"><span><b>'+records.length+'</b> agendamentos</span><span class="dash-key"><i class="confirmed"></i> Confirmado</span><span class="dash-key"><i class="pending"></i> Pendente</span><span class="dash-key"><i class="done"></i> Concluído</span></div>';
  if(!records.length)return heading+summary+emptyPanel('Agenda livre neste dia','Nenhum agendamento ativo encontrado para a data selecionada.')+'<a class="dash-link" href="painel.html?modo=equipe">Abrir agenda da equipe ↗</a>';
  const scale=1.5,height=(view.max-view.min)*scale,columns=view.columns;
  let ruler='';for(let time=view.min;time<view.max;time+=60)ruler+='<span style="top:'+((time-view.min)*scale)+'px">'+minutes(time)+'</span>';
  const grid='<div class="dash-timeline-scroll"><div class="dash-timeline" style="--staff-count:'+Math.max(1,columns.length)+';--grid-hour:'+(60*scale)+'px;--timeline-height:'+height+'px"><div class="dash-time-heading">Hora</div>'+
   columns.map(col=>'<div class="dash-staff-heading"><span class="dash-staff-avatar">'+esc(initials(col.name))+'</span><strong>'+esc(col.name)+'</strong></div>').join('')+
   '<div class="dash-time-ruler" style="height:'+height+'px">'+ruler+'</div>'+
   columns.map(col=>'<div class="dash-lane">'+col.events.map(ev=>{const idx=lookup.push(ev.row)-1;return eventButton(ev,col,view.min,scale,idx)}).join('')+'</div>').join('')+'</div></div>';
  const mobile='<div class="dash-mobile-agenda">'+records.map(row=>{const i=lookup.push(row)-1;return '<button type="button" class="dash-mobile-event" data-dash-appointment="'+i+'"><div class="dash-event-time">'+esc(hour(row.starts_at))+'<small>'+esc(hour(row.ends_at))+'</small></div><div><strong>'+esc(service(row))+'</strong><span>'+esc(client(row))+' · '+esc(barber(row))+'</span>'+statusTag(row)+'</div><span aria-hidden="true">›</span></button>'}).join('')+'</div>';
  return heading+summary+grid+mobile+'<div class="dash-panel-foot"><span>Horários registrados, não disponibilidade.</span><a class="dash-link" href="painel.html?modo=equipe">Agenda completa ↗</a></div>';
 }
 function chartVisits(rows,day){
  const heading=head('Movimento do mês','Concluídos e em aberto por período');
  if(!rows)return heading+unavailable('Não foi possível consultar os dados do mês.');
  const w=weeks(rows,day),max=Math.max(1,...w.map(q=>q.completed+q.open)),all=summarize(rows);
  return heading+'<div class="dash-chart-total"><b>'+fmtCount(all.appointments)+'</b><span>agendamentos ativos ou concluídos</span></div><div class="dash-chart-legend"><span><i class="done"></i> Concluídos</span><span><i class="pending"></i> Em aberto</span></div>'+
   '<div class="dash-bars" role="list" aria-label="Agendamentos por período">'+w.map(q=>'<div class="dash-bar-group" role="listitem" aria-label="'+esc(shortDay(q.start)+' a '+shortDay(q.end)+': '+q.completed+' concluídos, '+q.open+' em aberto')+'"><div class="dash-bar-track"><div class="dash-bar-stack" title="'+esc(q.completed+' concluídos · '+q.open+' em aberto')+'" style="height:'+pctHeight(q.completed+q.open,max)+'%"><div class="dash-bar-done" style="flex:'+q.completed+'"></div><div class="dash-bar-open" style="flex:'+q.open+'"></div></div><b class="dash-bar-number">'+(q.completed+q.open)+'</b></div><span>'+Number(q.start.slice(8,10))+'–'+Number(q.end.slice(8,10))+'</span></div>').join('')+'</div>';
 }
 function chartPayments(rows,day){
  const heading=head('Pagamentos do mês','Nos atendimentos concluídos, por data da agenda');
  if(!rows)return heading+unavailable('Não foi possível consultar os pagamentos.');
  const s=summarize(rows),w=weeks(rows,day),max=Math.max(1,...w.map(q=>Math.abs(q.paid)));
  if(!s.paymentRecords)return heading+emptyPanel('Sem pagamentos informados','Nenhum valor registrado nos atendimentos concluídos deste mês.');
  return heading+'<div class="dash-chart-total"><b>'+esc(money(s.paid))+'</b><span>valor registrado nos atendimentos</span></div><div class="dash-pay-bars" role="list" aria-label="Valores registrados por período">'+w.map(q=>'<div class="dash-pay-row" role="listitem"><span>'+Number(q.start.slice(8,10))+'–'+Number(q.end.slice(8,10))+'</span><div class="dash-pay-track" aria-hidden="true"><i class="'+(q.paid<0?'negative':'')+'" style="width:'+pctHeight(Math.abs(q.paid),max)+'%"></i></div><b>'+esc(q.paymentRecords?money(q.paid):'—')+'</b></div>').join('')+'</div><p class="dash-chart-note">Não inclui o histórico do AppBarber ou valores sem registro.</p>';
 }
 function upcoming(rows,lookup){
  if(!rows)return unavailable('Não foi possível carregar os próximos atendimentos.');
  if(!rows.length)return emptyPanel('Nenhum atendimento futuro','Não há agendamentos pendentes ou confirmados nos próximos sete dias.');
  return '<div class="dash-upcoming-list">'+sorted(rows).slice(0,8).map(row=>{
   const i=lookup.push(row)-1;return '<button class="dash-upcoming-item" type="button" data-dash-appointment="'+i+'"><span class="dash-client-avatar '+statusClass(row)+'">'+esc(initials(client(row)))+'</span><span class="dash-upcoming-info"><strong>'+esc(client(row))+'</strong><span>'+esc(service(row))+'</span><small>'+esc(shortDay(isoDay(row.starts_at))+' · '+hour(row.starts_at)+' · '+barber(row))+'</small></span><span class="dash-upcoming-end"><small>'+esc(STATUS[row.status]||'')+'</small><b>›</b></span></button>';
  }).join('')+'</div>';
 }
 function historyCard(r,day){
  const heading=head('Histórico AppBarber','Comandas e comissões importadas · '+monthLabel(day),'<button class="dash-text-button" data-go="reports">Relatórios ↗</button>');
  const h=r?.historical;
  if(!h?.available)return heading+unavailable('O relatório histórico não está disponível nesta consulta.');
  if(h.coverage==='none')return heading+emptyPanel('Mês ainda não importado','O período coletado é '+shortDay(h.coverage_start)+'/'+h.coverage_start.slice(0,4)+' a '+shortDay(h.coverage_end)+'/'+h.coverage_end.slice(0,4)+'.');
  const quality=(h.commands?.missing_amounts||0)+(h.commissions?.missing_amounts||0);
  return heading+'<div class="dash-history-values"><div><span>Comandas fechadas</span><b>'+fmtCount(h.commands?.closed_count)+'</b></div><div><span>Faturamento das comandas</span><b>'+esc(money(h.commands?.revenue_cents))+'</b></div><div><span>Comissões registradas</span><b>'+esc(money(h.commissions?.total_cents))+'</b></div></div><p class="dash-history-note"><span class="dash-history-badge">'+(h.coverage==='partial'?'Cobertura parcial':'Período coletado')+'</span> '+(quality?'Há valores não informados. ':'')+'Consulta independente: não soma ao painel atual.</p>';
 }
 function details(row){
  const price=moneyNumber(row.price);
  modal('Detalhes do agendamento','<div class="dash-detail">'+statusTag(row)+'<dl><div><dt>Cliente</dt><dd>'+esc(client(row))+'</dd></div><div><dt>Serviço</dt><dd>'+esc(service(row))+'</dd></div><div><dt>Profissional</dt><dd>'+esc(barber(row))+'</dd></div><div><dt>Horário</dt><dd>'+esc(dateLabel(isoDay(row.starts_at))+' · '+hour(row.starts_at)+'–'+hour(row.ends_at))+'</dd></div><div><dt>Valor previsto</dt><dd>'+esc(money(price))+'</dd></div></dl><div class="form-actions"><button class="secondary" type="button" data-close>Fechar</button><a class="primary" href="painel.html?modo=equipe">Abrir agenda</a></div></div>');
 }
 function renderView(data){
  const {day,monthRows,dayRows,staffRows,nextRows,history}=data,lookup=[];
  const screen=$('#screen');
  screen.innerHTML='<div class="dash-screen"><div class="dash-page-head"><div><h1>Dashboard</h1><p>Visão geral da Barbearia D’França · '+esc(monthLabel(day))+'</p></div><div class="dash-head-actions"><label class="dash-date-field">Data de referência<input id="dash-date-input" type="date" min="2020-01-01" max="2099-12-31" value="'+esc(day)+'"></label><a href="painel.html?modo=equipe" class="dash-primary">Abrir agenda ↗</a></div></div>'+
   '<div class="dash-section-label"><span>Painel atual · '+esc(monthLabel(day))+'</span><span>Indicadores por data de agendamento</span></div>'+metrics(monthRows)+
   '<div class="dash-body"><div class="dash-main"><div class="dash-center"><section class="dash-panel dash-schedule">'+schedule(day,dayRows,staffRows,lookup)+'</section><div class="dash-charts"><section class="dash-panel dash-chart">'+chartVisits(monthRows,day)+'</section><section class="dash-panel dash-chart">'+chartPayments(monthRows,day)+'</section></div></div><section class="dash-panel dash-history">'+historyCard(history,day)+'</section></div>'+
   '<aside class="dash-panel dash-right"><div class="dash-panel-head"><div><h2>Calendário</h2><p>Selecione um dia da agenda</p></div></div>'+calendar(day,monthRows)+'<div class="dash-divider"></div>'+head('Próximos atendimentos','A partir de agora · próximos 7 dias')+upcoming(nextRows,lookup)+'<a class="dash-all-link" href="painel.html?modo=equipe">Ver agenda completa <span>↗</span></a></aside></div></div>';
  const setDay=d=>{if(/^\d{4}-\d{2}-\d{2}$/.test(d)&&d>='2020-01-01'&&d<='2099-12-31'){selectedDay=d;show()}};
  $('#dash-prev-month').onclick=()=>setDay(monthPlus(day,-1));$('#dash-next-month').onclick=()=>setDay(monthPlus(day,1));
  $('#dash-prev-day').onclick=()=>setDay(dayPlus(day,-1));$('#dash-next-day').onclick=()=>setDay(dayPlus(day,1));$('#dash-today').onclick=()=>setDay(isoDay());
  $('#dash-date-input').onchange=e=>setDay(e.target.value);
  screen.querySelectorAll('[data-dash-date]').forEach(b=>b.onclick=()=>setDay(b.dataset.dashDate));
  screen.querySelectorAll('[data-dash-appointment]').forEach(b=>b.onclick=()=>{const row=lookup[Number(b.dataset.dashAppointment)];if(row)details(row)});
 }
 async function show(refresh=false){
  const id=++seq,gen=generation,day=selectedDay,range=monthBounds(day),now=new Date(),month=Number(day.slice(5,7)),year=Number(day.slice(0,4));
  const monthCached=!refresh&&cache?.start===range.start?cache:null;
  const screen=$('#screen');
  if(!screen.querySelector('.dash-screen'))screen.innerHTML='<div class="dash-loading"><div class="dash-load-icon">▥</div><h1>Dashboard</h1><p>Consultando agenda, indicadores e histórico…</p></div>';
  else {screen.querySelector('.dash-screen').classList.add('dash-loading-view');screen.setAttribute('aria-busy','true')}
  const settled=await Promise.allSettled([
   monthCached?Promise.resolve(monthCached.monthRows):list(queryRange(range.start,range.end,monthFields)),
   list(queryRange(day,dayPlus(day,1),dayFields)),
   monthCached?Promise.resolve(monthCached.staffRows):list('barbers?select=id,name&active=eq.true&order=name'),
   db('appointments?select='+dayFields+'&starts_at=gte.'+encodeURIComponent(now.toISOString())+'&starts_at=lt.'+encodeURIComponent(new Date(now.getTime()+7*86400000).toISOString())+'&status=in.(pending,confirmed)&order=starts_at.asc,id.asc&limit=8'),
   monthCached?Promise.resolve(monthCached.history):rpc('wcb_report_period',{p_year:year,p_month:month})
  ]);
  if(id!==seq||gen!==generation||active!=='overview')return;
  const val=i=>settled[i].status==='fulfilled'?settled[i].value:null;
  const data={day,monthRows:Array.isArray(val(0))?val(0):null,dayRows:Array.isArray(val(1))?val(1):null,staffRows:Array.isArray(val(2))?val(2):null,nextRows:Array.isArray(val(3))?val(3):null,history:val(4)};
  cache=data.monthRows&&data.staffRows&&data.history?{...data,start:range.start}:null;
  screen.removeAttribute('aria-busy');renderView(data);
 }
 return {show,summarize,weeks,timeline,dayPlus,monthBounds,isoDay,boundary};
})();
if(typeof module!=='undefined'&&module.exports)module.exports=DASHBOARD;
