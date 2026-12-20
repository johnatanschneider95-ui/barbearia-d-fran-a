'use strict';
const PLANS=(()=>{
 const kindLabel={package:'Pacote',subscription:'Assinatura'};
 const kindText=k=>kindLabel[k]||k;
 const nowDate=()=>today();
 let planFilter='all',salesFilter='',pointsQuery='',pointsPage=0;
 const eligible=p=>p.active&&p.valid_days!==null&&Array.isArray(p.services)&&p.services.length;
 const validity=p=>p.valid_days===null?'A definir':Number(p.valid_days)===0?'Sem vencimento':p.valid_days+' dias';
 const endDate=s=>s.expires_on?'Até '+s.expires_on.split('-').reverse().join('/')+' (exclusivo)':'Sem vencimento';
 const composition=p=>(p.services||[]).map(s=>s.quantity+'× '+s.service_name).join(' · ')||'Composição a definir';
 const formatDate=d=>d?d.split('-').reverse().join('/'):'—';
 const guard=(view,gen)=>active===view&&generation===gen;
 const error=(view,e,gen)=>{if(guard(view,gen))$('#screen').innerHTML=heading(view==='plans'?'Pacotes e assinaturas':'Fidelidade','Gestão interna')+'<div class="notice error">'+esc(errorText(e))+'</div>';};
 async function show(){
  const gen=generation;
  try{
   const [plans,sales,credits,clients]=await Promise.all([list('wcb_plans?select=*&order=name'),list('wcb_plan_sales?select=*&order=created_at.desc'),list('wcb_plan_credits?select=*&order=sale_id,service_name'),list('clients?select=id,name&order=name,id')]);
   if(!guard('plans',gen))return;
   const names=new Map(clients.map(c=>[c.id,c.name]));
   const status=s=>s.expires_on&&s.expires_on<=nowDate()?'Vencido':credits.some(c=>c.sale_id===s.id&&Number(c.remaining)>0)?'Disponível':'Consumido';
   $('#screen').innerHTML=heading('Pacotes e assinaturas','Venda pela comanda, validade e controle de créditos por cliente.','<button class="primary" id="new-plan">+ Novo plano</button>')+
    '<div class="stats">'+stat('Planos ativos',plans.filter(eligible).length)+stat('Rascunhos',plans.filter(p=>!eligible(p)).length)+stat('Créditos disponíveis',credits.filter(c=>sales.some(s=>s.id===c.sale_id&&status(s)==='Disponível')).reduce((n,c)=>n+Number(c.remaining),0))+stat('Vendas registradas',sales.length)+'</div>'+
    '<div class="card"><div class="toolbar"><label>Tipo'+select('plan-filter',[['all','Todos'],['package','Pacotes'],['subscription','Assinaturas']],planFilter)+'</label></div><div id="plans-list"></div></div>'+
    '<div class="card"><h2>Planos vendidos e créditos</h2><div class="toolbar"><label>Pesquisar cliente ou plano<input id="plan-sales-search" value="'+esc(salesFilter)+'" placeholder="Nome" autocomplete="off"></label></div><div id="plan-sales-list"></div></div>'+
    '<p class="muted">Planos importados ficam em rascunho até a confirmação da validade e dos serviços. As assinaturas são ciclos registrados manualmente na comanda; não há cobrança automática ou integração de cartão. A comissão é registrada na venda; o uso de créditos não gera nova cobrança nem nova comissão.</p>';
   const drawPlans=()=>{const a=plans.filter(p=>planFilter==='all'||p.kind===planFilter);$('#plans-list').innerHTML=table(['Plano','Tipo','Preço','Comissão','Serviços','Validade','Status','Ação'],a.map(p=>[esc(p.name),esc(kindText(p.kind)),esc(money(p.price_cents)),esc(pct(p.commission_pct)),esc(composition(p)),esc(validity(p)),pill(eligible(p)?'Ativo':'Rascunho',eligible(p)?'':'warn'),btn('Configurar','data-plan-id="'+esc(p.id)+'"')]));$('#plans-list').querySelectorAll('[data-plan-id]').forEach(b=>b.onclick=()=>editPlan(plans.find(p=>p.id===b.dataset.planId)));};
   const drawSales=()=>{const q=WCB.fold(salesFilter);const a=sales.filter(s=>!q||WCB.fold([names.get(s.client_id),s.plan_name].join(' ')).includes(q));$('#plan-sales-list').innerHTML=table(['Cliente','Plano','Saldo por serviço','Início','Vencimento','Situação'],a.slice(0,100).map(s=>[esc(names.get(s.client_id)||'Cliente cadastrado'),esc(s.plan_name),esc(credits.filter(c=>c.sale_id===s.id).map(c=>c.service_name+': '+c.remaining+'/'+c.total).join(' · ')||'—'),esc(formatDate(s.starts_on)),esc(s.expires_on?formatDate(s.expires_on)+' (exclusivo)':'Sem vencimento'),pill(status(s),status(s)==='Disponível'?'':'gray')]))+(a.length>100?'<p class="muted">Exibindo os 100 primeiros. Refine a pesquisa.</p>':'');};
   $('select[name=plan-filter]').onchange=e=>{planFilter=e.target.value;drawPlans()};$('#plan-sales-search').oninput=e=>{salesFilter=e.target.value;drawSales()};$('#new-plan').onclick=()=>editPlan(null);drawPlans();drawSales();
  }catch(e){error('plans',e,gen);}
 }
 function editPlan(p){
  if(!services?.length){showToast('Serviços indisponíveis. Atualize a tela.',true);return;}
  const id=p?.id||crypto.randomUUID(),selected=new Map((p?.services||[]).map(x=>[x.service_id,x.quantity]));
  const all=[...services,...(p?.services||[]).filter(x=>!services.some(s=>s.id===x.service_id)).map(x=>({id:x.service_id,name:x.service_name+' (inativo)'}))];
  modal(p?'Configurar '+p.name:'Novo plano','<p>Informe os serviços e suas quantidades, o preço e a validade. Use 0 apenas para pacote sem vencimento. Para assinatura, informe a duração de cada ciclo.</p>'+
   form(label('Nome',input('name','text',p?.name||'','required maxlength="200"'))+
    label('Tipo',select('kind',Object.entries(kindLabel),p?.kind||'package'))+
    label('Preço (R$)',input('price','text',p?String(Number(p.price_cents)/100).replace('.',','):'','required inputmode="decimal"'))+
    label('Comissão (%)',input('commission','text',p?.commission_pct??'','required inputmode="decimal"'))+
    label('Validade em dias',input('days','number',p?.valid_days??'','min="0" max="3660" step="1" placeholder="A definir"'))+
    label('Situação',select('active',[['false','Rascunho / inativo'],['true','Ativo para venda']],String(!!p?.active)))+
    '<div class="wide"><h3>Serviços incluídos</h3><p class="muted">Quantidade 0 significa que o serviço não faz parte deste plano.</p><div class="plan-service-grid">'+all.map(s=>'<label>'+esc(s.name)+input('service_'+s.id,'number',selected.get(s.id)||0,'min="0" max="1000" step="1" required')).join('')+'</div></div>','Salvar plano'),async f=>{
     const price=validCents(f.get('price')),commission=WCB.percentage(f.get('commission')),raw=required(f.get('days')),days=raw===''?null:Number(raw),enabled=f.get('active')==='true',kind=f.get('kind');
     const items=all.map(s=>({service_id:s.id,quantity:Number(f.get('service_'+s.id)||0)})).filter(x=>x.quantity>0);
     if(!price||commission===null||days!==null&&(!Number.isInteger(days)||days<0||days>3660)||items.some(x=>!Number.isInteger(x.quantity)||x.quantity>1000))throw new Error('dados_invalidos');
     if(enabled&&(days===null||!items.length||kind==='subscription'&&days===0))throw new Error('plano_incompleto');
     await rpc('wcb_save_plan',{p_id:id,p_name:required(f.get('name')),p_kind:kind,p_price_cents:price,p_commission_pct:commission,p_valid_days:days,p_active:enabled,p_services:items});showToast('Plano salvo. Vendas anteriores permanecem inalteradas.');
    });
 }
 async function sell(c){
  try{
   if(!c.client_id)throw new Error('plano_precisa_cliente');const plans=(await list('wcb_plans?select=*&active=eq.true&order=name')).filter(eligible);
   if(!plans.length){showToast('Nenhum plano ativo. Configure os planos antes de vender.',true);return;}
   if(active!=='commands')return;
   const id=crypto.randomUUID();
   modal('Vender pacote ou assinatura','<p>O plano e seus créditos serão liberados apenas após a finalização do pagamento. A comissão será calculada sobre o valor efetivamente recebido.</p>'+
    form(label('Plano',select('plan',[['','Selecione'],...plans.map(p=>[p.id,p.name+' · '+money(p.price_cents)+' · '+validity(p)])]))+
    label('Profissional',select('barber',staff.map(b=>[b.id,b.name]),c.barber_id))+
    label('Desconto total (R$)',input('discount','text','0','inputmode="decimal" required'))+'<div id="plan-selection" class="wide notice"></div>','Adicionar à comanda'),async f=>{
     if(!f.get('plan'))throw new Error('dados_invalidos');
     await rpc('wcb_add_plan_sale',{p_id:id,p_command:c.id,p_plan:f.get('plan'),p_barber:f.get('barber'),p_discount_cents:validCents(f.get('discount'))});showToast('Plano adicionado à comanda.');
    });
   const draw=()=>{const p=plans.find(x=>x.id===$('#modal-body select[name=plan]').value);$('#plan-selection').textContent=p?composition(p)+' · '+validity(p)+' · Comissão '+pct(p.commission_pct):'Selecione um plano.';};
   $('#modal-body select[name=plan]').onchange=draw;draw();
  }catch(e){showToast(errorText(e),true);}
 }
 async function use(c){
  try{
   if(!c.client_id)throw new Error('plano_precisa_cliente');const credits=await rpc('wcb_available_plan_credits',{p_client:c.client_id});
   if(!credits.length){showToast('Este cliente não tem créditos disponíveis.',true);return;}
   if(active!=='commands')return;
   const id=crypto.randomUUID();
   modal('Usar crédito do plano','<p>O crédito é baixado somente na finalização da comanda. Não haverá nova cobrança ou comissão pelo serviço já pago.</p>'+
    form(label('Crédito',select('credit',[['','Selecione'],...credits.map((x,i)=>[i,x.plan_name+' · '+x.service_name+' · '+x.remaining+' restante(s)'])]))+
    label('Profissional',select('barber',staff.map(b=>[b.id,b.name]),c.barber_id))+
    label('Quantidade',input('qty','number','1','min="1" max="1000" step="1" required')),'Adicionar à comanda'),async f=>{
     const value=f.get('credit'),x=value===''?null:credits[Number(value)],qty=Number(f.get('qty'));
     if(!x||!Number.isInteger(qty)||qty<1||qty>Number(x.remaining))throw new Error('credito_indisponivel');
     await rpc('wcb_add_plan_use',{p_id:id,p_command:c.id,p_sale:x.sale_id,p_service:x.service_id,p_barber:f.get('barber'),p_quantity:qty});showToast('Crédito adicionado à comanda.');
    });
  }catch(e){showToast(errorText(e),true);}
 }
 const pointKind={import:'Importação',earn:'Crédito de pontos',redeem:'Resgate',adjust:'Ajuste'};
 async function loyalty(){
  const gen=generation;
  try{
   const balances=await list('rpc/wcb_loyalty_balances?select=*&order=name,client_id');
   if(!guard('loyalty',gen))return;
   $('#screen').innerHTML=heading('Fidelidade','Consulte pontos e registre créditos, resgates ou ajustes com motivo.')+
    '<div class="stats">'+stat('Pontos em saldo',balances.reduce((n,b)=>n+Number(b.balance),0))+stat('Clientes com pontos',balances.filter(b=>Number(b.balance)>0).length)+stat('Pontos importados',balances.reduce((n,b)=>n+Number(b.imported),0))+'</div>'+
    '<div class="card"><div class="toolbar"><label>Pesquisar cliente<input id="loyalty-search" value="'+esc(pointsQuery)+'" autocomplete="off" placeholder="Nome"></label></div><div id="loyalty-list"></div></div><p class="muted">Os pontos foram preservados, sem conversão automática em dinheiro ou descontos. Um cadastro conciliado possui formato de pontos não validado; os demais casos pendentes continuam no histórico.</p>';
   const draw=()=>{const q=WCB.fold(pointsQuery),a=balances.filter(b=>!q||WCB.fold(b.name).includes(q)),max=Math.max(0,Math.ceil(a.length/50)-1);pointsPage=Math.min(pointsPage,max);
    $('#loyalty-list').innerHTML=table(['Cliente','Saldo de pontos','Importados','Ações'],a.slice(pointsPage*50,pointsPage*50+50).map(b=>[esc(b.name),esc(b.balance),esc(b.imported),btn('Movimentar','data-pt-move="'+esc(b.client_id)+'"')+' '+btn('Extrato','data-pt-history="'+esc(b.client_id)+'"')]))+
    '<div class="toolbar"><button id="pts-prev" class="secondary" '+(!pointsPage?'disabled':'')+'>Anterior</button><span>Página '+(pointsPage+1)+' de '+(max+1)+' · '+a.length+' clientes</span><button id="pts-next" class="secondary" '+(pointsPage>=max?'disabled':'')+'>Próxima</button></div>';
    $('#pts-prev').onclick=()=>{pointsPage--;draw()};$('#pts-next').onclick=()=>{pointsPage++;draw()};
    $('#loyalty-list').querySelectorAll('[data-pt-move]').forEach(b=>b.onclick=()=>move(balances.find(x=>x.client_id===b.dataset.ptMove)));
    $('#loyalty-list').querySelectorAll('[data-pt-history]').forEach(b=>b.onclick=()=>statement(balances.find(x=>x.client_id===b.dataset.ptHistory)));
   };$('#loyalty-search').oninput=e=>{pointsQuery=e.target.value;pointsPage=0;draw()};draw();
  }catch(e){error('loyalty',e,gen);}
 }
 function move(b){
  const id=crypto.randomUUID();
  modal('Movimentar pontos · '+b.name,'<p>Saldo atual: <strong>'+esc(b.balance)+' pontos</strong>. Registre apenas créditos ou resgates realmente autorizados. Ajuste admite valor positivo ou negativo.</p>'+
   form(label('Operação',select('kind',[['earn','Creditar'],['redeem','Resgatar'],['adjust','Ajustar']]))+
   label('Quantidade',input('qty','number','1','step="1" required'))+
   '<div class="wide">'+label('Motivo',input('note','text','','required maxlength="300"'))+'</div>','Registrar movimento'),async f=>{
    const k=f.get('kind'),v=Number(f.get('qty'));if(!Number.isSafeInteger(v)||!v||k!=='adjust'&&v<0)throw new Error('dados_invalidos');
    await rpc('wcb_loyalty_move',{p_id:id,p_client:b.client_id,p_kind:k,p_delta:k==='redeem'?-v:v,p_note:required(f.get('note'))});showToast('Pontos atualizados.');
   });
 }
 async function statement(b){
  try{const entries=await db('wcb_loyalty_entries?select=kind,delta,note,created_at&client_id=eq.'+encodeURIComponent(b.client_id)+'&order=created_at.desc&limit=100');
   if(active!=='loyalty')return;
   modal('Extrato de pontos · '+b.name,'<p>Saldo: <strong>'+esc(b.balance)+'</strong> pontos. Últimos 100 lançamentos.</p>'+table(['Data','Operação','Pontos','Motivo'],entries.map(e=>[esc(dateTime(e.created_at)),esc(pointKind[e.kind]||e.kind),esc(Number(e.delta)>0?'+'+e.delta:e.delta),esc(e.note)])));
  }catch(e){showToast(errorText(e),true);}
 }
 return {show,loyalty,sell,use};
})();
