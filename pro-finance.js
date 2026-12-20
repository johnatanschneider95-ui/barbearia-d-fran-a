'use strict';
const FINANCE=(()=>{
 const categories={rent:'Aluguel',utilities:'Água, luz e internet',inventory:'Mercadorias para revenda',supplies:'Materiais de consumo',taxes:'Impostos e taxas',marketing:'Marketing',payroll:'Pessoal (exceto comissão)',maintenance:'Manutenção',services:'Serviços contratados',other_expense:'Outras despesas',other_receipt:'Outras receitas'};
 const methods={cash:'Dinheiro',pix:'Pix',credit_card:'Crédito',debit_card:'Débito',transfer:'Transferência',other:'Outro'};
 const typeLabel=k=>k==='pay'?'A pagar':'A receber';
 const fmtDate=s=>s?s.slice(0,10).split('-').reverse().join('/'):'—';
 const dateToday=()=>new Date().toLocaleDateString('sv-SE',{timeZone:'America/Sao_Paulo'});
 const amountInput=c=>c===null||c===undefined?'':(Number(c)/100).toFixed(2).replace('.',',');
 let y=Number(dateToday().slice(0,4)),m=Number(dateToday().slice(5,7)),period='monthly',kind='all',state='pending',query='',supplierQuery='',supplierState='active',page=0;
 const guard=(view,g)=>active===view&&generation===g;
 const cat=k=>categories[k]||k;
 function status(a){if(a.status==='cancelled')return 'Cancelado';if(Number(a.balance_cents)===0)return 'Quitado';if(a.due_on<dateToday())return 'Vencido';return Number(a.paid_cents)>0?'Parcial':'Pendente';}
 const statusPill=a=>pill(status(a),(['Vencido','Parcial','Pendente'].includes(status(a))?'warn':status(a)==='Cancelado'?'gray':''));
 function sectionError(view,e,g){if(guard(view,g))$('#screen').innerHTML=heading(view==='finance'?'Financeiro':'Fornecedores','Gestão administrativa')+'<div class="notice error">'+esc(errorText(e))+'</div>'}
 const cashOpen=async()=>{const a=await db('wcb_cash_sessions?select=id,status&status=eq.open&limit=1');return a?.[0]?.id||null;};
 function flowRows(f){return [['Vendas recebidas',f.sales_cents],['Outras receitas recebidas',f.other_receipts_cents],['Despesas pagas',f.expenses_cents],['Acertos de comissão pagos',f.payouts_cents],['Fluxo líquido registrado',f.net_cents]];}
 function flowCard(f){
  if(!f)return '';
  return '<div class="grid2"><div class="card"><h2>Fluxo do período</h2>'+flowRows(f).map(([k,v])=>'<div class="list-row"><span>'+esc(k)+'</span><b>'+esc(money(v))+'</b></div>').join('')+'<p class="muted">Fluxo registrado, não lucro contábil. Saldos de abertura e movimentos manuais de caixa não entram no cálculo; estornos descontam no dia do registro.</p></div><div class="card"><h2>Despesas e receitas por categoria</h2>'+table(['Tipo','Categoria','Total líquido'],(f.categories||[]).map(x=>[esc(x.kind==='pay'?'Despesa':'Receita'),esc(cat(x.category)),esc(money(x.cents))]))+'</div></div>';
 }
 async function show(){
  const gen=generation;
  try{
   const [accounts,suppliers,clients,f,cash]=await Promise.all([list('rpc/wcb_fin_accounts_list?select=*&order=due_on,id'),list('wcb_fin_suppliers?select=*&order=name,id'),list('clients?select=id,name&order=name,id'),rpc('wcb_fin_report',{p_year:y,p_month:period==='annual'?null:m}),cashOpen()]);
   if(!guard('finance',gen))return;const sp=new Map(suppliers.map(s=>[s.id,s.name])),cl=new Map(clients.map(c=>[c.id,c.name]));
   const name=a=>a.kind==='pay'?(sp.get(a.supplier_id)||'—'):(cl.get(a.client_id)||'—');
   $('#screen').innerHTML=heading('Financeiro','Contas a pagar e a receber, despesas, baixas e fluxo mensal ou anual.','<button class="primary" id="fin-new">+ Novo lançamento</button>')+
    '<div class="card"><form id="fin-period" class="toolbar">'+label('Período',select('period',[['monthly','Mensal'],['annual','Anual']],period))+label('Ano',input('year','number',y,'required min="2000" max="2100"'))+'<label id="fin-month-label" '+(period==='annual'?'hidden':'')+'>Mês'+select('month',['Jan','Fev','Mar','Abr','Mai','Jun','Jul','Ago','Set','Out','Nov','Dez'].map((x,i)=>[i+1,x]),m)+'</label><button type="submit" class="primary">Consultar</button></form></div>'+
    '<div class="stats">'+stat('A pagar no período',money(f.pending_pay_cents),'Saldo atual · vencidos '+money(f.overdue_pay_cents))+stat('A receber no período',money(f.pending_receive_cents),'Saldo atual · vencidos '+money(f.overdue_receive_cents))+stat('Despesas pagas',money(f.expenses_cents),'Baixas líquidas no período')+stat('Fluxo líquido',money(f.net_cents),'Vendas + receitas − despesas − comissões')+'</div>'+flowCard(f)+
    '<div class="card"><div class="screen-header"><div><h2>Todos os lançamentos</h2><p>Filtre os títulos independentemente do período de resumo.</p></div>'+pill(cash?'Caixa aberto':'Caixa fechado',cash?'':'gray')+'</div><div class="toolbar"><label>Buscar<input id="fin-search" placeholder="Descrição, fornecedor ou cliente" value="'+esc(query)+'"></label><label>Tipo'+select('fin-kind',[['all','Todos'],['pay','A pagar'],['receive','A receber']],kind)+'</label><label>Situação'+select('fin-state',[['pending','Em aberto'],['all','Todos'],['overdue','Vencidos'],['paid','Quitados'],['cancelled','Cancelados']],state)+'</label></div><div id="fin-list"></div></div>'+
    '<p class="muted">Não cadastre novamente vendas das comandas ou acertos de comissão. A baixa registra um pagamento que já aconteceu; não envia dinheiro, não cobra e não agenda transferência. Os registros de 2026 já preservados no histórico não são incorporados neste módulo.</p>';
   const filter=$('#fin-period');filter.elements.period.onchange=e=>{$('#fin-month-label').hidden=e.target.value==='annual'};filter.onsubmit=e=>{e.preventDefault();period=filter.elements.period.value;y=Number(filter.elements.year.value);m=Number(filter.elements.month.value);render()};
   const draw=()=>{
    const q=WCB.fold(query),a=accounts.filter(x=>(kind==='all'||x.kind===kind)&&(!q||WCB.fold([x.description,name(x),cat(x.category),x.reference].join(' ')).includes(q))&&(state==='all'||state==='pending'&&x.status==='open'&&Number(x.balance_cents)>0||state==='overdue'&&status(x)==='Vencido'||state==='paid'&&status(x)==='Quitado'||state==='cancelled'&&x.status==='cancelled'));
    const last=Math.max(0,Math.ceil(a.length/40)-1);page=Math.min(page,last);
    $('#fin-list').innerHTML=table(['Tipo','Descrição','Pessoa / empresa','Vencimento','Valor','Saldo','Situação','Ações'],a.slice(page*40,page*40+40).map(x=>[esc(typeLabel(x.kind)),esc(x.description)+'<div class="muted">'+esc(cat(x.category))+'</div>',esc(name(x)),esc(fmtDate(x.due_on)),esc(money(x.amount_cents)),esc(money(x.balance_cents)),statusPill(x),btn('Detalhes','data-fin-detail="'+esc(x.id)+'"')+(x.status==='open'&&Number(x.balance_cents)>0?' '+btn('Dar baixa','data-fin-settle="'+esc(x.id)+'"'):'')]))+'<div class="toolbar"><button class="secondary" id="fin-prev" '+(!page?'disabled':'')+'>Anterior</button><span>Página '+(page+1)+' de '+(last+1)+' · '+a.length+' lançamentos</span><button class="secondary" id="fin-next" '+(page>=last?'disabled':'')+'>Próxima</button></div>';
    $('#fin-prev').onclick=()=>{page--;draw()};$('#fin-next').onclick=()=>{page++;draw()};
    $('#fin-list').querySelectorAll('[data-fin-detail]').forEach(b=>b.onclick=()=>details(accounts.find(x=>x.id===b.dataset.finDetail),suppliers,clients));
    $('#fin-list').querySelectorAll('[data-fin-settle]').forEach(b=>b.onclick=()=>settle(accounts.find(x=>x.id===b.dataset.finSettle)));
   };
   $('#fin-search').oninput=e=>{query=e.target.value;page=0;draw()};$('select[name=fin-kind]').onchange=e=>{kind=e.target.value;page=0;draw()};$('select[name=fin-state]').onchange=e=>{state=e.target.value;page=0;draw()};
   $('#fin-new').onclick=()=>edit(null,suppliers,clients);draw();
  }catch(e){sectionError('finance',e,gen)}
 }
 function edit(a,suppliers,clients){
  const id=a?.id||crypto.randomUUID();
  modal(a?'Editar lançamento':'Novo lançamento','<p>Registre uma despesa ou receita que não tenha sido lançada na comanda ou acerto de comissão. Um título em aberto ainda não movimenta dinheiro.</p>'+
   form(label('Tipo',select('kind',[['pay','Conta a pagar'],['receive','Conta a receber']],a?.kind||'pay'))+
    label('Descrição',input('description','text',a?.description||'','maxlength="200" required'))+'<div id="finance-cat"></div><div id="finance-party"></div>'+
    label('Valor (R$)',input('amount','text',amountInput(a?.amount_cents),'inputmode="decimal" required'))+label('Emissão',input('issue','date',a?.issue_on||dateToday(),'required max="'+dateToday()+'"'))+
    label('Vencimento',input('due','date',a?.due_on||dateToday(),'required'))+label('Referência / documento',input('reference','text',a?.reference||'','maxlength="200"')),'Salvar lançamento'),async f=>{
     const v=validCents(f.get('amount'));if(!v||f.get('due')<f.get('issue'))throw new Error('dados_invalidos');
     const k=f.get('kind');await rpc('wcb_save_fin_account',{p_id:id,p_kind:k,p_description:required(f.get('description')),p_category:f.get('category'),p_supplier:k==='pay'?f.get('party')||null:null,p_client:k==='receive'?f.get('party')||null:null,p_amount_cents:v,p_issue:f.get('issue'),p_due:f.get('due'),p_reference:required(f.get('reference'))});showToast('Lançamento salvo.');
    });
  const update=()=>{const k=$('#modal-body select[name=kind]').value;
   $('#finance-cat').innerHTML=label('Categoria',select('category',Object.entries(categories).filter(([x])=>k==='receive'?x==='other_receipt':x!=='other_receipt'),a?.category||''));
   const list=k==='pay'?suppliers.filter(s=>s.active||s.id===a?.supplier_id):clients;
   $('#finance-party').innerHTML=label(k==='pay'?'Fornecedor (opcional)':'Cliente (opcional)',select('party',[['','Não vincular'],...list.map(p=>[p.id,p.name])],k==='pay'?(a?.supplier_id||''):(a?.client_id||'')));
  };$('#modal-body select[name=kind]').onchange=update;update();
 }
 async function settle(a){
  try{
   const cash=await cashOpen();if(active!=='finance')return;
   if($('#modal').open)$('#modal').close();
   const id=crypto.randomUUID();
   modal('Registrar baixa · '+a.description,'<p>Saldo em aberto: <strong>'+esc(money(a.balance_cents))+'</strong>. Confirme somente depois de '+(a.kind==='pay'?'pagar':'receber')+' efetivamente. Em dinheiro será registrada uma '+(a.kind==='pay'?'saída':'entrada')+' no caixa aberto.</p>'+
    form(label('Valor (R$)',input('amount','text',amountInput(a.balance_cents),'inputmode="decimal" required'))+label('Forma',select('method',Object.entries(methods).filter(([k])=>k!=='cash'||cash),'pix'))+
    label('Data do pagamento',input('paid','date',dateToday(),'required max="'+dateToday()+'" min="'+esc(a.issue_on)+'"'))+
    label('Comprovante / observação',input('note','text','','maxlength="300"'))+
    '<div class="wide notice">'+(cash?'Pagamentos em dinheiro exigem a data de hoje.':'Caixa fechado: pagamentos em dinheiro indisponíveis.')+'</div>','Registrar baixa'),async f=>{
     const amount=validCents(f.get('amount')),method=f.get('method');if(!amount||amount>Number(a.balance_cents))throw new Error('valor_acima_saldo');
     if(method==='cash'&&f.get('paid')!==dateToday())throw new Error('caixa_data_invalida');
     await rpc('wcb_fin_settle',{p_id:id,p_account:a.id,p_amount_cents:amount,p_method:method,p_paid_on:f.get('paid'),p_cash:method==='cash'?cash:null,p_note:required(f.get('note'))});showToast('Baixa registrada. Nenhum pagamento externo foi enviado.');
    });
  }catch(e){showToast(errorText(e),true)}
 }
 async function details(a,suppliers,clients){
  try{const settlements=await list('wcb_fin_settlements?select=*&account_id=eq.'+encodeURIComponent(a.id)+'&order=created_at.desc'),reversals=settlements.length?await db('wcb_fin_reversals?select=*&settlement_id=in.('+settlements.map(s=>encodeURIComponent(s.id)).join(',')+')'):[];if(active!=='finance')return;
   const map=new Map(reversals.map(r=>[r.settlement_id,r]));
   modal(a.description,'<div class="list-row"><span>Valor do título</span><b>'+esc(money(a.amount_cents))+'</b></div><div class="list-row"><span>Valor liquidado</span><b>'+esc(money(a.paid_cents))+'</b></div><div class="list-row"><span>Saldo</span><b>'+esc(money(a.balance_cents))+'</b></div><div class="list-row"><span>Referência</span><b>'+esc(a.reference||'—')+'</b></div><h3>Baixas registradas</h3>'+
    table(['Data','Forma','Valor','Situação','Ação'],settlements.map(s=>[esc(fmtDate(s.paid_on)),esc(methods[s.method]||s.method),esc(money(s.amount_cents)),map.has(s.id)?pill('Estornada','gray'):pill('Registrada'),!map.has(s.id)&&a.status==='open'?btn('Estornar','data-fin-reverse="'+esc(s.id)+'"'):'—']))+
    (a.status==='open'?'<div class="form-actions">'+(Number(a.settlement_count)===0?'<button class="secondary" id="fin-edit">Editar</button>':'')+(Number(a.paid_cents)===0?'<button class="danger" id="fin-cancel">Cancelar título</button>':'')+(Number(a.balance_cents)>0?'<button class="primary" id="fin-pay">Dar baixa</button>':'')+'</div>':''));
   if($('#fin-edit'))$('#fin-edit').onclick=()=>{$('#modal').close();edit(a,suppliers,clients)};if($('#fin-cancel'))$('#fin-cancel').onclick=()=>{$('#modal').close();cancel(a)};if($('#fin-pay'))$('#fin-pay').onclick=()=>settle(a);
   $('#modal-body').querySelectorAll('[data-fin-reverse]').forEach(b=>b.onclick=()=>reverse(settlements.find(s=>s.id===b.dataset.finReverse)));
  }catch(e){showToast(errorText(e),true)}
 }
 async function reverse(s){
  try{const cash=s.method==='cash'?await cashOpen():null;if(s.method==='cash'&&!cash){showToast('Abra o caixa antes de estornar um movimento em dinheiro.',true);return}if(active!=='finance')return;
   $('#modal').close();const id=crypto.randomUUID();
   modal('Estornar baixa','<p>Valor '+esc(money(s.amount_cents))+'. O saldo do título será reaberto. Somente confirme se o pagamento foi registrado incorretamente ou o valor foi efetivamente devolvido. '+(s.method==='cash'?'A contrapartida será lançada no caixa aberto.':'Este registro não executa reembolso ou transferência.')+'</p>'+
    form(label('Motivo',input('reason','text','','required maxlength="300"'))+label('Confirmação',input('confirm','text','','required placeholder="ESTORNAR"')),'Registrar estorno'),async f=>{
     if(f.get('confirm')!=='ESTORNAR')throw new Error('dados_invalidos');await rpc('wcb_fin_reverse',{p_id:id,p_settlement:s.id,p_reason:required(f.get('reason')),p_cash:cash});showToast('Estorno registrado, histórico preservado.');
    });
  }catch(e){showToast(errorText(e),true)}
 }
 function cancel(a){modal('Cancelar lançamento','<p>O registro continuará no histórico, sem saldo a pagar ou receber.</p>'+form(label('Motivo',input('reason','text','','required maxlength="300"')),'Confirmar cancelamento'),async f=>{await rpc('wcb_fin_cancel',{p_account:a.id,p_reason:required(f.get('reason'))});showToast('Lançamento cancelado.');});}
 async function suppliersView(){
  const gen=generation;
  try{const [suppliers,accounts]=await Promise.all([list('wcb_fin_suppliers?select=*&order=name,id'),list('rpc/wcb_fin_accounts_list?select=*&order=due_on,id')]);if(!guard('suppliers',gen))return;
   $('#screen').innerHTML=heading('Fornecedores','Cadastro de parceiros comerciais, contatos e saldo a pagar.','<button class="primary" id="supplier-new">+ Novo fornecedor</button>')+'<div class="stats">'+stat('Fornecedores ativos',suppliers.filter(s=>s.active).length)+stat('Total cadastrados',suppliers.length)+stat('A pagar a fornecedores',money(accounts.filter(a=>a.kind==='pay'&&a.supplier_id).reduce((n,a)=>n+Number(a.balance_cents),0)))+'</div>'+
    '<div class="card"><div class="toolbar"><label>Pesquisar<input id="supplier-search" value="'+esc(supplierQuery)+'" placeholder="Nome, contato ou telefone"></label><label>Situação'+select('supplier-state',[['active','Ativos'],['all','Todos'],['inactive','Inativos']],supplierState)+'</label></div><div id="supplier-list"></div></div>';
   const draw=()=>{const q=WCB.fold(supplierQuery),a=suppliers.filter(s=>(supplierState==='all'||s.active===(supplierState==='active'))&&(!q||WCB.fold([s.name,s.contact_name,s.phone,s.email].join(' ')).includes(q)));$('#supplier-list').innerHTML=table(['Fornecedor','Contato','Telefone','E-mail','Saldo a pagar','Status','Ação'],a.map(s=>[esc(s.name),esc(s.contact_name||'—'),esc(s.phone||'—'),esc(s.email||'—'),esc(money(accounts.filter(a=>a.supplier_id===s.id).reduce((n,a)=>n+Number(a.balance_cents),0))),pill(s.active?'Ativo':'Inativo',s.active?'':'gray'),btn('Editar','data-supplier="'+esc(s.id)+'"')]));$('#supplier-list').querySelectorAll('[data-supplier]').forEach(b=>b.onclick=()=>editSupplier(suppliers.find(s=>s.id===b.dataset.supplier)))};
   $('#supplier-search').oninput=e=>{supplierQuery=e.target.value;draw()};$('select[name=supplier-state]').onchange=e=>{supplierState=e.target.value;draw()};$('#supplier-new').onclick=()=>editSupplier(null);draw();
  }catch(e){sectionError('suppliers',e,gen)}
 }
 function editSupplier(s){
  const id=s?.id||crypto.randomUUID();
  modal(s?'Editar fornecedor':'Novo fornecedor',form(label('Nome / empresa',input('name','text',s?.name||'','required maxlength="200"'))+label('Contato',input('contact','text',s?.contact_name||'','maxlength="200"'))+label('Telefone',input('phone','tel',s?.phone||'','maxlength="40"'))+label('E-mail',input('email','email',s?.email||'','maxlength="254"'))+label('Situação',select('active',[['true','Ativo'],['false','Inativo']],String(s?.active??true)))+label('Observações',input('notes','text',s?.notes||'','maxlength="1000"')),'Salvar fornecedor'),async f=>{
   await rpc('wcb_save_supplier',{p_id:id,p_name:required(f.get('name')),p_contact:required(f.get('contact')),p_phone:required(f.get('phone')),p_email:required(f.get('email')),p_notes:required(f.get('notes')),p_active:f.get('active')==='true'});showToast('Fornecedor salvo.');
  });
 }
 return {show,suppliersView,flowCard,flowRows,cat};
})();
