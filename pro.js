'use strict';
const $=s=>document.querySelector(s);
const esc=s=>String(s??'').replace(/[&<>"']/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));
const money=c=>c===null||c===undefined?'—':(Number(c)/100).toLocaleString('pt-BR',{style:'currency',currency:'BRL'});
const pct=p=>p===null||p===undefined?'—':Number(p).toLocaleString('pt-BR')+'%';
const today=()=>new Date().toLocaleDateString('sv-SE',{timeZone:'America/Sao_Paulo'});
const dateTime=s=>s?new Date(s).toLocaleString('pt-BR',{timeZone:'America/Sao_Paulo'}):'—';
const sessKey='dfranca_sess';
let sess,profile,active='overview',generation=0,refreshPromise=null,products=[],rules=[],batches=[],staff=[],services=[],migrationError='',legacyCommission=[],snapshotCounts=null;
const readSession=()=>{try{return JSON.parse(localStorage.getItem(sessKey))}catch{return null}};
function showToast(msg,bad=false){const t=$('#toast');t.hidden=false;t.textContent=msg;t.classList.toggle('error',bad);clearTimeout(showToast.timer);showToast.timer=setTimeout(()=>t.hidden=true,5500)}
function gate(msg){$('#app').hidden=true;$('#gate').hidden=false;$('#gate-message').textContent=msg;}
async function accessToken(){
 const latest=readSession();if(latest&&latest.uid===sess?.uid)sess=latest;
 if(!sess?.at||!sess?.rt)throw new Error('Sessão não encontrada.');
 if(Date.now()<sess.exp)return sess.at;
 if(!refreshPromise)refreshPromise=(async()=>{
   const r=await fetch(CFG.URL+'/auth/v1/token?grant_type=refresh_token',{method:'POST',headers:{apikey:CFG.KEY,'Content-Type':'application/json'},body:JSON.stringify({refresh_token:sess.rt})});
   const d=await r.json();if(!r.ok||!d.access_token||d.user?.id!==sess.uid)throw new Error('Sessão expirada.');
   sess={at:d.access_token,rt:d.refresh_token,exp:Date.now()+d.expires_in*1000-30000,uid:d.user.id,em:d.user.email};
   localStorage.setItem(sessKey,JSON.stringify(sess));return sess.at;
 })().finally(()=>refreshPromise=null);
 return refreshPromise;
}
async function db(path,opts={}){
 const token=await accessToken(),r=await fetch(CFG.URL+'/rest/v1/'+path,{...opts,headers:{apikey:CFG.KEY,Authorization:'Bearer '+token,'Content-Type':'application/json',...(opts.headers||{})}});
 const raw=await r.text();let data;try{data=raw?JSON.parse(raw):null}catch{data=null}
 if(!r.ok){const error=new Error(data?.message||'Não foi possível consultar o banco.');error.code=data?.code;error.status=r.status;throw error;}
 return data;
}
const rpc=(name,body)=>db('rpc/'+name,{method:'POST',body:JSON.stringify(body)});
async function list(path,max=5000){
 const all=[];for(let offset=0;offset<max;offset+=500){
  const chunk=await db(path+(path.includes('?')?'&':'?')+'limit=500&offset='+offset);
  if(!Array.isArray(chunk))throw new Error('Resposta inválida do banco.');
  all.push(...chunk);if(chunk.length<500)return all;
 }const extra=await db(path+(path.includes('?')?'&':'?')+'limit=1&offset='+max);if(Array.isArray(extra)&&extra.length===0)return all;throw new Error('A consulta excedeu 5.000 registros; refine o filtro antes de prosseguir.');
}
function errorText(e){if(e?.code==='PGRST205'||e?.code==='42P01'||e?.code==='PGRST202')return 'Módulo ainda não instalado no banco. Aplique a migração revisada primeiro.';
 if(e?.code==='23505')return 'Registro duplicado. Confira o código ou a regra existente.';
 if(e?.status===401||e?.status===403)return 'A sessão expirou ou este perfil não tem permissão.';
 const friendly={estoque_requer_contagem:'Registre a contagem inicial antes de movimentar o estoque.',estoque_insuficiente:'O saldo não é suficiente para essa saída.',coluna_restrita:'O arquivo possui uma coluna restrita que deve ser removida.',lote_invalido:'O lote está inválido, muito grande ou já foi processado.',dados_invalidos:'Confira os campos informados.',sem_permissao:'Esta operação é exclusiva do gestor.',caixa_fechado:'Abra o caixa antes de registrar a operação.',caixa_ja_aberto:'Já existe um caixa aberto.',comanda_invalida:'Comanda não encontrada.',comanda_nao_aberta:'A comanda não está mais aberta.',comanda_vazia:'Adicione ao menos um item.',pagamentos_invalidos:'Confira os valores e as formas de pagamento.',pagamento_divergente:'A soma dos pagamentos deve corresponder ao total.',preco_a_confirmar:'O preço deste serviço precisa ser confirmado no cadastro.',produto_invalido:'Produto indisponível para venda.',comissao_invalida:'Um dos lançamentos já foi acertado ou pertence a outro profissional.',plano_incompleto:'Complete os serviços e a validade antes de ativar o plano.',plano_precisa_cliente:'Selecione um cliente cadastrado para vender ou usar um plano.',credito_indisponivel:'O crédito está vencido, indisponível ou não tem saldo suficiente.',assinatura_ativa:'O cliente ainda possui um ciclo ativo dessa assinatura. Renove após o vencimento.',pontos_insuficientes:'O cliente não tem pontos suficientes.',servico_invalido:'Confira se os serviços estão ativos.',titulo_bloqueado:'Este lançamento tem baixa ou foi cancelado. Não pode ser editado.',titulo_invalido:'Lançamento não encontrado.',titulo_com_baixa:'Estorne as baixas antes de cancelar o título.',fornecedor_invalido:'Confira se o fornecedor está ativo.',valor_acima_saldo:'O valor informado excede o saldo em aberto.',caixa_data_invalida:'Pagamentos em espécie precisam ser registrados na data de hoje, com caixa aberto.',baixa_invalida:'Baixa não encontrada.',baixa_estornada:'Esta baixa já foi estornada.',profissional_sem_acesso:'Vincule um acesso válido da equipe antes de ativar o profissional.',profissional_com_agenda:'Existem agendamentos futuros ou comandas abertas. Resolva-os antes de desativar.',profissional_duplicado:'Já existe um profissional com esse nome.'};return friendly[e?.message]||'Não foi possível concluir. Confira a conexão e os dados, sem repetir lançamentos.';
}
function heading(title,desc,action=''){return '<div class="screen-header"><div><h1>'+esc(title)+'</h1><p>'+esc(desc)+'</p></div>'+action+'</div>'}
function warning(){return migrationError?'<div class="notice">Os módulos novos aguardam a migração no Supabase. O painel atual permanece disponível.</div>':'';}
const empty=msg=>'<div class="empty">'+esc(msg)+'</div>';
function table(head,rows){return rows.length?'<div class="table-wrap"><table><thead><tr>'+head.map(h=>'<th scope="col">'+esc(h)+'</th>').join('')+'</tr></thead><tbody>'+rows.map(row=>'<tr>'+row.map(c=>'<td>'+c+'</td>').join('')+'</tr>').join('')+'</tbody></table></div>':empty('Nenhum registro disponível.');}
function stat(label,value,note=''){return '<div class="stat"><small>'+esc(label)+'</small><b>'+esc(value)+'</b><p>'+esc(note)+'</p></div>'}
function pill(t,variant=''){return '<span class="pill '+esc(variant)+'">'+esc(t)+'</span>'}
function btn(label,attrs=''){return '<button class="secondary compact" '+attrs+'>'+esc(label)+'</button>'}
function label(name,control){return '<label>'+esc(name)+control+'</label>'}
const input=(name,type='text',v='',extra='')=>'<input name="'+esc(name)+'" type="'+esc(type)+'" value="'+esc(v)+'" '+extra+'>';
function select(name,opts,selected=''){return '<select name="'+esc(name)+'">'+opts.map(([val,lab])=>'<option value="'+esc(val)+'" '+(String(val)===String(selected)?'selected':'')+'>'+esc(lab)+'</option>').join('')+'</select>'}
function modal(title,html,onSubmit){$('#modal-body').innerHTML='<h2>'+esc(title)+'</h2>'+html;$('#modal').showModal();let form=$('#modal-body form');if(form&&onSubmit)form.onsubmit=async e=>{e.preventDefault();const b=form.querySelector('[type=submit]');b.disabled=true;try{await onSubmit(new FormData(form));$('#modal').close();await render();}catch(err){showToast(errorText(err),true);b.disabled=false}};}
function form(html,button='Salvar'){return '<form><div class="form-grid">'+html+'</div><div class="form-actions"><button type="button" class="secondary" data-close>Cancelar</button><button class="primary" type="submit">'+esc(button)+'</button></div></form>'}
function required(v){return String(v||'').trim()}
const validCents=(v,allowEmpty=false)=>{if(allowEmpty&&!required(v))return null;const c=WCB.cents(v);if(c===null||c<0)throw new Error('dados_invalidos');return c};
async function boot(){
 try{
  sess=readSession();if(!sess?.uid){gate('Entre com a conta de administrador da barbearia para acessar o Dashboard.');return}
  const p=await db('profiles?select=role,full_name&id=eq.'+encodeURIComponent(sess.uid));
  if(!p?.length||p[0].role!=='admin'){gate('Este módulo está disponível somente para o gestor autorizado. Os barbeiros continuam no painel da equipe.');return}
  profile=p[0];$('#pro-nav').innerHTML=WCB_NAV.navHtml('admin','pro','overview');$('#who').textContent=profile.full_name||'Gestor';$('#initial').textContent=(profile.full_name||'G')[0].toUpperCase();$('#today').textContent=new Date().toLocaleDateString('pt-BR',{weekday:'long',day:'numeric',month:'long',timeZone:'America/Sao_Paulo'});
  $('#gate').hidden=true;$('#app').hidden=false;startProAlerts();const q=new URLSearchParams(location.search),cmd=q.get('comanda');if(cmd&&/^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i.test(cmd)){OPS.openFocus(cmd);return}if(WCB_NAV.validPro(q.get('view'))&&q.get('view')!=='overview'){go(q.get('view'));return}await render();
 }catch(e){gate('Não foi possível validar a sessão. Entre novamente pelo painel atual.')}
}
async function loadLegacy(){
 const out=await Promise.allSettled([list('barbers?select=id,name,profile_id&active=eq.true&order=name'),list('services?select=id,name,price,price_on_request,price_from&active=eq.true&order=name'),list('barber_commission?select=barber_id,pct')]);
 staff=out[0].status==='fulfilled'?out[0].value:null;services=out[1].status==='fulfilled'?out[1].value:null;legacyCommission=out[2].status==='fulfilled'?out[2].value:null;
}
async function loadNew(){
 migrationError='';const out=await Promise.allSettled([list('wcb_products?select=*&order=name'),list('wcb_commission_rules?select=*&order=effective_from.desc'),list('wcb_import_batches?select=id,dataset,filename,state,record_count,created_at&order=created_at.desc'),rpc('wcb_snapshot_counts',{})]);
 products=out[0].status==='fulfilled'?out[0].value:null;rules=out[1].status==='fulfilled'?out[1].value:null;batches=out[2].status==='fulfilled'?out[2].value:null;snapshotCounts=out[3].status==='fulfilled'?out[3].value:null;
 if(out.slice(0,3).some(x=>x.status==='rejected'))migrationError='pending';
}
async function render(){
 const id=++generation,view=active;
 $('#screen').removeAttribute('aria-busy');
 $('#screen').innerHTML='<div class="card"><p>Consultando informações do banco…</p></div>';
 if(!['reports','overview','clients','loyalty','finance','suppliers','team','waiting','relationship','reviews','goals','permissions'].includes(view))await Promise.all([loadLegacy(),loadNew()]);if(id!==generation)return;
 await ({overview,catalog,stock,commissions,clients:CLIENTS.show,plans:PLANS.show,loyalty:PLANS.loyalty,finance:FINANCE.show,suppliers:FINANCE.suppliersView,team:TEAM.show,commands:OPS.commands,cash:OPS.cash,payouts:OPS.payouts,history:historyPage,reports:REPORTS.show,import:importPage,waiting:EXTRAS.waiting,relationship:EXTRAS.relationship,reviews:REVIEWS.show,goals:EXTRAS.goals,permissions:EXTRAS.permissions}[view])();
}
async function overview(){await DASHBOARD.show(true);}
function catalog(){
 $('#screen').innerHTML=heading('Produtos','Catálogo, valores, custos e comissões de venda.',products?'<button class="primary" id="new-product">+ Novo produto</button>':'')+warning()+'<div class="card"><div class="toolbar"><input id="product-search" placeholder="Buscar produto, categoria, marca ou código" aria-label="Buscar produto"><select id="product-filter" aria-label="Situação"><option value="all">Todos</option><option value="active">Ativos</option><option value="inactive">Inativos</option></select></div><div id="product-table"></div></div>';
 const update=()=>{let q=WCB.fold($('#product-search').value),f=$('#product-filter').value;let rows=(products||[]).filter(p=>(!q||WCB.fold([p.name,p.category,p.brand,p.sku].join(' ')).includes(q))&&(f==='all'||p.active===(f==='active')));
 $('#product-table').innerHTML=products?table(['Produto','Categoria','Marca','Tipo','Código','Valor','Custo','Comissão','Estoque','Situação','Ação'],rows.map(p=>[esc(p.name),esc(p.category||'—'),esc(p.brand||'—'),esc(p.kind==='internal'?'Uso interno':'Venda'),esc(p.sku||'—'),esc(money(p.price_cents)),esc(money(p.cost_cents)),esc(pct(p.commission_pct)),p.on_hand===null?pill('A conferir','warn'):esc(p.on_hand),pill(p.active?'Ativo':'Inativo',p.active?'':'gray'),btn('Editar','data-edit-product="'+esc(p.id)+'"')])):empty('Catálogo indisponível até a instalação da migração.');};
 $('#product-search').oninput=$('#product-filter').onchange=update;update();if($('#new-product'))$('#new-product').onclick=()=>productModal();
}
function productModal(p={}){
 modal(p.id?'Editar produto':'Novo produto',form(
 label('Nome',input('name','text',p.name,'required maxlength="200"'))+
 label('Categoria',input('category','text',p.category))+
 label('Marca',input('brand','text',p.brand))+
 label('Finalidade',select('kind',[['sale','Venda'],['internal','Uso interno']],p.kind||'sale'))+
 label('Código / SKU',input('sku','text',p.sku))+
 label('Preço de venda (R$)',input('price','text',p.price_cents==null?'':p.price_cents/100,'required inputmode="decimal"'))+
 label('Custo (R$), se conhecido',input('cost','text',p.cost_cents==null?'':p.cost_cents/100,'inputmode="decimal"'))+
 label('Comissão de venda (%), se conhecida',input('commission','text',p.commission_pct,'inputmode="decimal"'))+
 label('Situação',select('active',[['true','Ativo'],['false','Inativo']],String(p.active!==false)))),async f=>{
 const commission=required(f.get('commission'));const data={name:required(f.get('name')),category:required(f.get('category'))||null,brand:required(f.get('brand'))||null,kind:f.get('kind'),sku:required(f.get('sku'))||null,price_cents:validCents(f.get('price')),cost_cents:validCents(f.get('cost'),true),commission_pct:commission?WCB.percentage(commission):null,active:f.get('active')==='true'};
 if(!data.name||commission&&data.commission_pct===null)throw new Error('dados_invalidos');
 await db('wcb_products'+(p.id?'?id=eq.'+encodeURIComponent(p.id):''),{method:p.id?'PATCH':'POST',headers:{Prefer:'return=minimal'},body:JSON.stringify(data)});showToast('Produto salvo.');});
}
function stock(){
 $('#screen').innerHTML=heading('Estoque','Controle de saldo e histórico de movimentações.',products?.some(p=>p.active)?'<button class="primary" id="stock-new">+ Movimentar estoque</button>':'')+warning()+'<div class="stats">'+stat('Produtos ativos',products?.filter(p=>p.active).length??'—')+stat('A conferir',products?.filter(p=>p.on_hand===null).length??'—','Sem saldo inicial')+stat('Sem estoque',products?.filter(p=>p.on_hand===0).length??'—')+stat('Unidades conhecidas',products?products.reduce((n,p)=>n+Number(p.on_hand||0),0):'—','Não inclui saldos a conferir')+'</div><div class="card"><h2>Saldos por produto</h2>'+ (products?table(['Produto','Categoria','Saldo','Ação'],products.filter(p=>p.active).map(p=>[esc(p.name),esc(p.category||'—'),p.on_hand===null?pill('A conferir','warn'):esc(p.on_hand),btn('Movimentar','data-stock="'+esc(p.id)+'"')])):empty('Módulo ainda indisponível.'))+'</div><div class="card"><h2>Movimentações recentes</h2><div id="movements">Carregando…</div></div>';
 if($('#stock-new'))$('#stock-new').onclick=()=>stockModal();
 if(products)db('wcb_stock_movements?select=kind,quantity,previous_stock,resulting_stock,note,created_at,product_id&order=created_at.desc&limit=30').then(rows=>{if(active==='stock'&&$('#movements'))$('#movements').innerHTML=table(['Produto','Tipo','Quantidade','Saldo final','Motivo','Data'],rows.map(r=>[esc(products.find(p=>p.id===r.product_id)?.name||'Produto'),esc(({in:'Entrada',out:'Saída',count:'Contagem'})[r.kind]),esc(r.quantity),esc(r.resulting_stock),esc(r.note),esc(dateTime(r.created_at))]));}).catch(()=>{if($('#movements'))$('#movements').textContent='Consulta indisponível.';});
 else $('#movements').textContent='Módulo ainda indisponível.';
}
function stockModal(id){
 const items=products.filter(p=>p.active).map(p=>[p.id,p.name]);const requestId=crypto.randomUUID();
 modal('Registrar movimentação',form(label('Produto',select('product',items,id||items[0]?.[0]))+label('Tipo',select('kind',[['count','Contagem / ajuste de saldo'],['in','Entrada'],['out','Saída']]))+label('Quantidade',input('qty','number','','required min="0" step="1"'))+label('Motivo*',input('note','text','','required maxlength="500"')),'Registrar'),async f=>{
 const quantity=Number(f.get('qty'));if(!required(f.get('qty'))||!Number.isSafeInteger(quantity)||quantity<0||!required(f.get('note'))||f.get('kind')!=='count'&&quantity===0)throw new Error('dados_invalidos');
 await rpc('wcb_record_stock',{p_product_id:f.get('product'),p_kind:f.get('kind'),p_quantity:quantity,p_note:required(f.get('note')),p_request_id:requestId});showToast('Movimentação registrada.');});
}
function commissions(){
 $('#screen').innerHTML=heading('Comissões','Regras específicas de serviços, produtos e profissionais.',rules?'<button class="primary" id="rule-new">+ Nova regra</button>':'')+warning()+
 '<div class="card"><h2>Comissão geral do profissional</h2><p>Usada somente quando não existe regra específica para o item. As regras importadas por serviço prevalecem.</p>'+(legacyCommission?table(['Profissional','Percentual'],(staff||[]).map(s=>[esc(s.name),esc(pct(legacyCommission.find(x=>String(x.barber_id)===String(s.id))?.pct))])):empty('Consulta indisponível.'))+'</div>'+
 '<div class="card"><h2>Regras novas de comissão</h2><p>As regras são aplicadas às novas comandas e não recalculam atendimentos antigos. Os percentuais importados não alteram os preços dos serviços.</p>'+(rules?table(['Profissional','Aplicação','Item','Comissão','Vigência','Situação','Ação'],rules.map(r=>[esc(staff?.find(s=>String(s.id)===r.barber_ref)?.name||(!r.barber_ref?'Todos':'ID a conferir')),esc(({general:'Geral',service:'Serviço',product:'Produto',package:'Pacote',subscription:'Assinatura'})[r.scope]),esc(services?.find(s=>String(s.id)===r.item_ref)?.name||products?.find(p=>p.id===r.item_ref)?.name||r.item_ref||'—'),esc(r.mode==='pct'?pct(r.percentage):money(r.fixed_cents)),esc(r.effective_from),pill(r.active?'Ativa':'Inativa',r.active?'':'gray'),r.active?btn('Desativar','data-disable-rule="'+esc(r.id)+'"'):'—'])):empty('Módulo ainda indisponível.'))+'</div>';
 if($('#rule-new'))$('#rule-new').onclick=()=>ruleModal();
}
function ruleModal(){
 modal('Nova regra de comissão',form(label('Profissional',select('barber',[['','Todos'],...(staff||[]).map(s=>[String(s.id),s.name])]))+label('Aplicação',select('scope',[['general','Geral'],['service','Serviço'],['product','Produto']]))+
 '<div id="rule-item" class="wide" hidden></div>'+label('Tipo',select('mode',[['pct','Percentual (%)'],['fixed','Valor fixo (R$)']]))+label('Valor',input('value','text','','required inputmode="decimal"'))+label('Vigente desde',input('from','date',today(),'required')),'Registrar regra'),async f=>{
 const mode=f.get('mode'),v=required(f.get('value')),scope=f.get('scope');let pp=mode==='pct'?WCB.percentage(v):null,fc=mode==='fixed'?validCents(v):null;if(mode==='pct'&&pp===null||scope!=='general'&&!f.get('item'))throw new Error('dados_invalidos');
 await db('wcb_commission_rules',{method:'POST',headers:{Prefer:'return=minimal'},body:JSON.stringify({barber_ref:f.get('barber')||null,scope,item_ref:scope==='general'?null:f.get('item'),mode,percentage:pp,fixed_cents:fc,effective_from:f.get('from')})});showToast('Regra registrada; histórico preservado.');});
 const field=$('#modal-body select[name=scope]');field.onchange=()=>{const w=$('#rule-item');w.hidden=field.value==='general';const a=field.value==='product'?(products||[]):(services||[]);w.innerHTML=w.hidden?'':label('Item',select('item',[['','Selecione'],...a.map(s=>[String(s.id),s.name])]));};
}
let importState=null;
const snapshotLabels={...WCB.datasets,open_commands:'Comandas abertas',historical_commands:'Comandas históricas',historical_commissions:'Comissões históricas',historical_cash_sessions:'Caixas históricos',historical_finance:'Receitas e despesas históricas'};
let historyDataset='historical_commands',historyOffset=0;
const historyColumns={
 clients:[['name','Cliente'],['phone','Telefone'],['email','E-mail'],['points','Pontos']],
 products:[['name','Produto'],['category','Categoria'],['brand','Marca'],['kind','Finalidade'],['price','Valor'],['stock','Quantidade'],['commission','Comissão']],
 services:[['name','Serviço'],['category','Categoria'],['price','Preço'],['duration','Duração'],['commission','Comissão']],
 professionals:[['name','Profissional'],['alias','Apelido'],['manager','Gestor']],
 packages:[['name','Pacote'],['price','Valor'],['commission','Comissão'],['createdAt','Data'],['availability','Disponibilidade']],
 historical_commands:[['command','Comanda'],['status','Situação'],['date','Data'],['value','Valor'],['client','Cliente'],['professional','Profissional'],['cashDate','Data do caixa']],
 open_commands:[['command','Comanda'],['date','Data'],['value','Valor'],['client','Cliente'],['professional','Profissional']],
 historical_commissions:[['professional','Profissional'],['item','Serviço / produto'],['date','Data'],['commissionValue','Valor da comissão'],['itemValue','Valor do item'],['rate','Percentual'],['method','Pagamento'],['paid','Indicador pago na origem']],
 historical_cash_sessions:[['description','Descrição'],['status','Situação'],['balance','Saldo informado'],['opening','Valor inicial'],['cashDate','Data do caixa'],['started','Abertura'],['ended','Fechamento'],['professional','Profissional']],
 historical_finance:[['type','Tipo original'],['description','Descrição'],['value','Valor'],['due','Vencimento'],['settled','Baixa'],['category','Categoria']]
};
async function historyPage(){
 const gen=generation,available=(snapshotCounts||[]).filter(x=>historyColumns[x.dataset]);
 if(!available.length){$('#screen').innerHTML=heading('Histórico importado','Consulta dos registros do AppBarber.')+'<div class="notice">A área de consulta será disponibilizada após a instalação da ponte de migração. Os registros continuam protegidos no Supabase.</div>';return}
 if(!available.some(x=>x.dataset===historyDataset)){historyDataset=available[0].dataset;historyOffset=0;}
 const cols=historyColumns[historyDataset],total=Number(available.find(x=>x.dataset===historyDataset).record_count);let rows;
 try{rows=await rpc('wcb_snapshot_history',{p_dataset:historyDataset,p_offset:historyOffset,p_limit:50});}catch(e){if(active==='history'&&generation===gen)$('#screen').innerHTML=heading('Histórico importado','Consulta dos registros do AppBarber.')+'<div class="notice error">'+esc(errorText(e))+'</div>';return}
 if(active!=='history'||generation!==gen)return;
 const start=rows.length?historyOffset+1:0,end=historyOffset+rows.length;
 $('#screen').innerHTML=heading('Histórico importado','Registros originais do AppBarber preservados para consulta.')+'<div class="notice">Consulta somente leitura. Nenhum valor deste histórico é lançado de novo no caixa, no estoque ou nas comissões. Os indicadores são mantidos como na origem.</div><div class="card"><div class="toolbar">'+label('Módulo',select('history-dataset',available.map(x=>[x.dataset,snapshotLabels[x.dataset]||x.dataset]),historyDataset))+'<span class="muted">'+esc(start)+'–'+esc(end)+' de '+esc(total)+' registros</span></div>'+table(cols.map(c=>c[1]),rows.map(r=>cols.map(([key])=>esc(r.payload?.[key]??'—'))))+'<div class="form-actions"><button class="secondary" id="history-prev" '+(historyOffset===0?'disabled':'')+'>Anterior</button><button class="secondary" id="history-next" '+(end>=total?'disabled':'')+'>Próxima</button></div></div>';
 $('select[name=history-dataset]').onchange=e=>{historyDataset=e.target.value;historyOffset=0;render()};$('#history-prev').onclick=()=>{historyOffset=Math.max(0,historyOffset-50);render()};$('#history-next').onclick=()=>{historyOffset+=50;render()};
}
function snapshotSection(){
 if(!snapshotCounts)return '<div class="card"><h2>Registros coletados do AppBarber</h2><p>A consulta da área privada será disponibilizada após a instalação da ponte de migração.</p></div>';
 const count=snapshotCounts.reduce((n,r)=>n+Number(r.record_count),0),hasProducts=snapshotCounts.some(r=>r.dataset==='products'&&Number(r.record_count)>0);
 return '<div class="card"><div class="screen-header"><div><h2>Registros coletados do AppBarber</h2><p>'+esc(count)+' registros preservados na área privada. Nenhum registro existente foi substituído.</p></div>'+(hasProducts&&batches?'<button class="primary" id="stage-snapshot">Preparar produtos para revisão</button>':'')+'</div>'+table(['Módulo','Registros','Última coleta'],snapshotCounts.map(r=>[esc(snapshotLabels[r.dataset]||r.dataset),esc(r.record_count),esc(dateTime(r.last_capture))]))+'</div>';
}
function importPage(){
 $('#screen').innerHTML=heading('Importar AppBarber','Transfira os dados oficiais sem substituir registros existentes.')+warning()+snapshotSection()+
 '<div class="grid2"><div class="card"><h2>1. Selecionar arquivo</h2><p>Use uma exportação CSV do AppBarber, de até 5.000 linhas por lote. Não inclua senhas, documentos fiscais pessoais, cartões ou prontuários.</p><div class="file-panel">'+label('Módulo de origem',select('dataset',Object.entries(WCB.datasets),importState?.dataset||'products'))+label('Arquivo CSV','<input id="csv-file" type="file" accept=".csv,text/csv,.tsv,text/tab-separated-values">')+'</div><div id="import-preview"></div></div><div class="card"><h2>2. Conferência e aplicação</h2><p>Arquivos são armazenados de forma privada, com controle de duplicidade. Para produtos, é possível aplicar o mapeamento depois de revisar o lote. Demais conjuntos aguardam sua correspondência com tabelas existentes.</p><div class="notice">Não existem dados fictícios nesta ferramenta. Se preço, custo, quantidade ou comissão não estiverem disponíveis, não serão estimados. Os dados do AppBarber não são alterados.</div></div></div>'+
 '<div class="card"><h2>Histórico de importação</h2>'+(batches?table(['Módulo','Arquivo','Linhas','Situação','Data','Ações'],batches.map(b=>[esc(WCB.datasets[b.dataset]||b.dataset),esc(b.filename),esc(b.record_count),pill(({staged:'Em conferência',applied:'Aplicado',review:'Revisão necessária'})[b.state]||b.state,b.state==='applied'?'':'warn'),esc(dateTime(b.created_at)),'<div class="row-actions">'+btn('Conferir','data-review-batch="'+esc(b.id)+'"')+(b.dataset==='products'&&b.state==='staged'?btn('Aplicar produtos','data-apply-batch="'+esc(b.id)+'"'):'')+'</div>'])):empty('Importação indisponível até a instalação da migração.'))+'</div>';
 if($('#stage-snapshot'))$('#stage-snapshot').onclick=async()=>{const button=$('#stage-snapshot');button.disabled=true;try{await rpc('wcb_stage_private_products',{});showToast('Produtos coletados preparados para revisão. Nenhum produto operacional foi alterado.');await render()}catch(e){showToast(errorText(e),true);button.disabled=false}};
 const field=$('select[name=dataset]');field.onchange=()=>{importState=null;$('#csv-file').value='';$('#import-preview').innerHTML=''};
 $('#csv-file').onchange=async e=>{
  const file=e.target.files?.[0];if(!file)return;try{if(file.size>5000000)throw new Error('Arquivo acima de 5 MB. Divida em lotes menores.');if(!/\.(csv|tsv)$/i.test(file.name))throw new Error('Converta o arquivo para CSV antes de importar.');
   const buffer=await file.arrayBuffer(),sha=Array.from(new Uint8Array(await crypto.subtle.digest('SHA-256',buffer))).map(x=>x.toString(16).padStart(2,'0')).join('');
   const parsed=WCB.cleanImport(WCB.csv(new TextDecoder('utf-8',{fatal:true}).decode(buffer)));if(parsed.rows.length>5000)throw new Error('Máximo de 5.000 linhas por lote. Divida o arquivo.');if(!parsed.headers.length)throw new Error('Nenhuma coluna permitida.');
   const dataset=field.value,rows=parsed.rows.map(p=>{let normalized=null;if(dataset==='products'){try{normalized=WCB.productFromRow(p)}catch{}}return {payload:p,normalized}});
   importState={dataset,filename:file.name,sha,rows,excluded:parsed.excluded,headers:parsed.headers};
   previewImport();
  }catch(err){importState=null;$('#import-preview').innerHTML='<div class="notice error" role="alert">'+esc(err.message||'Não foi possível ler o CSV.')+'</div>';}
 };
 if(importState&&importState.dataset===field.value)previewImport();
}
function previewImport(){
 const st=importState;if(!st)return;const good=st.dataset==='products'?st.rows.filter(r=>r.normalized).length:null;
 $('#import-preview').innerHTML='<div class="card" style="margin:16px 0 0;padding:14px"><h2>Arquivo selecionado</h2><p>'+esc(st.filename)+'</p><p><strong>'+esc(st.rows.length)+'</strong> registros · '+esc(st.headers.length)+' colunas permitidas</p>'+(st.excluded.length?'<div class="notice">Colunas removidas: '+esc(st.excluded.join(', '))+'</div>':'')+(good!==null?'<p>'+esc(good)+' produtos mapeados automaticamente; '+esc(st.rows.length-good)+' precisam de revisão.</p>':'<p>Conjunto reservado para validar o mapeamento das tabelas existentes.</p>')+
 '<button class="primary" id="stage" '+(!batches?'disabled':'')+'>Enviar para conferência</button></div>';
 $('#stage').onclick=async()=>{const b=$('#stage');b.disabled=true;try{await rpc('wcb_stage_import',{p_dataset:st.dataset,p_filename:st.filename,p_sha:st.sha,p_rows:st.rows});importState=null;showToast('Lote recebido para conferência. Nenhum registro operacional foi sobrescrito.');await render()}catch(err){showToast(errorText(err),true);b.disabled=false}};
}
async function reviewBatch(id){
 try{const b=(batches||[]).find(x=>x.id===id);if(!b)return;const rows=await list('wcb_import_rows?select=row_number,state,resolution,normalized&batch_id=eq.'+encodeURIComponent(id)+'&order=row_number',5000);const product=b.dataset==='products';const cols=product?['Linha','Produto','Marca','Finalidade','Valor','Saldo','Comissão','Situação']:['Linha','Situação','Revisão'];
 const rr=rows.slice(0,150).map(r=>product?[esc(r.row_number),esc(r.normalized?.name||'A conferir'),esc(r.normalized?.brand||'—'),esc(r.normalized?.kind==='internal'?'Uso interno':r.normalized?.kind==='sale'?'Venda':'—'),esc(money(r.normalized?.price_cents)),esc(r.normalized?.initial_stock??'—'),esc(pct(r.normalized?.commission_pct)),esc(r.resolution||r.state)]:[esc(r.row_number),esc(r.state),esc(r.resolution||'Aguardando mapeamento')]);
 modal('Conferência do lote','<p>'+esc(b.filename)+' · '+esc(rows.length)+' registros. Exibindo até 150 linhas.</p>'+table(cols,rr)+'<div class="form-actions"><button class="secondary" type="button" data-close>Fechar</button></div>');
 }catch(e){showToast(errorText(e),true)}
}
function applyBatch(id){
 const b=(batches||[]).find(x=>x.id===id);if(!b)return;
 modal('Aplicar produtos revisados','<p>Serão adicionados somente produtos válidos deste lote de '+esc(b.record_count)+' registros. Duplicados não serão sobrescritos. Confira as quantidades com o estoque físico.</p>'+form('<label class="wide"><span>Digite APLICAR para confirmar</span>'+input('confirm','text','','required autocomplete="off"')+'</label>','Aplicar produtos'),async f=>{
 if(f.get('confirm')!=='APLICAR')throw new Error('dados_invalidos');const r=await rpc('wcb_apply_products',{p_batch:id});showToast('Produtos incluídos: '+r.applied+' · Revisão: '+r.review);});
}
let proAlertTimer=null,proLastSeen=null,proAlertOn=true,proAlertBusy=false,proAudio=null;
function startProAlerts(){
 const button=$('#pro-alert');if(!button)return;
 try{proAlertOn=localStorage.getItem('dfranca_alert')!=='off'}catch{}
 proLastSeen=new Date().toISOString();
 const paint=()=>{button.textContent='Avisos '+(proAlertOn?'ligados':'desligados');button.setAttribute('aria-pressed',String(proAlertOn))};paint();
 const beep=()=>{try{proAudio=proAudio||new (window.AudioContext||window.webkitAudioContext)();if(proAudio.state!=='running')return;const o=proAudio.createOscillator(),g=proAudio.createGain();o.connect(g);g.connect(proAudio.destination);o.frequency.value=880;g.gain.setValueAtTime(.16,proAudio.currentTime);g.gain.exponentialRampToValueAtTime(.001,proAudio.currentTime+.5);o.start();o.stop(proAudio.currentTime+.5)}catch{}};
 // Unlock audio only after an actual user gesture, preserving browser autoplay rules.
 document.addEventListener('pointerdown',()=>{try{if(proAlertOn){proAudio=proAudio||new (window.AudioContext||window.webkitAudioContext)();proAudio.resume().catch(()=>{})}}catch{}},{once:true});
 button.onclick=()=>{proAlertOn=!proAlertOn;try{localStorage.setItem('dfranca_alert',proAlertOn?'on':'off')}catch{}paint();if(proAlertOn){try{proAudio=proAudio||new (window.AudioContext||window.webkitAudioContext)();proAudio.resume().then(beep).catch(()=>{})}catch{}if('Notification' in window&&Notification.permission==='default')Notification.requestPermission().catch(()=>{});showToast('Avisos de novos agendamentos ativados.')}else proLastSeen=new Date().toISOString()};
 if(proAlertTimer)clearInterval(proAlertTimer);
 proAlertTimer=setInterval(async()=>{
  if(!sess||!proAlertOn||proAlertBusy||$('#app').hidden)return;proAlertBusy=true;
  try{
   const r=await db('appointments?select=id,created_at,starts_at,clients(name),services(name),barbers(name)&created_at=gt.'+encodeURIComponent(proLastSeen)+'&status=in.(pending,confirmed)&order=created_at');
   if(!r?.length)return;proLastSeen=r[r.length-1].created_at;const x=r[r.length-1],message=(r.length>1?r.length+' novos agendamentos · ':'Novo agendamento · ')+(x.clients?.name||'Cliente')+' · '+(x.services?.name||'Serviço')+' · '+dateTime(x.starts_at)+' · '+(x.barbers?.name||'Profissional');
   beep();showToast(message);if('Notification' in window&&Notification.permission==='granted')try{new Notification("D'França Barbearia",{body:message,icon:'img/icon-192.png'})}catch{}
   if(active==='overview'&&!$('#modal').open)render();
  }catch{}finally{proAlertBusy=false}
 },20000);
}
function go(view){
 if(!WCB_NAV.validPro(view))return;active=view;
 if(view!=='commands'||!new URLSearchParams(location.search).has('comanda'))history.replaceState(null,'',WCB_NAV.href(view,'pro'));
 document.querySelectorAll('[data-view]').forEach(b=>{if(b.dataset.view===active)b.setAttribute('aria-current','page');else b.removeAttribute('aria-current')});
 $('.side').classList.remove('open');$('#mobile-menu').setAttribute('aria-expanded','false');render();
}
document.addEventListener('click',e=>{
 const b=e.target.closest('button');if(!b)return;
 if(b.dataset.view)go(b.dataset.view);
 if(b.dataset.go)go(b.dataset.go);
 if(b.dataset.editProduct){const p=products?.find(x=>x.id===b.dataset.editProduct);if(p)productModal(p)}
 if(b.dataset.stock)stockModal(b.dataset.stock);
 if(b.dataset.disableRule){const rule=rules?.find(r=>r.id===b.dataset.disableRule);if(rule)modal('Desativar regra','<p>Esta regra será desativada. O registro e a vigência original serão mantidos.</p>'+form('','Desativar'),async()=>{await db('wcb_commission_rules?id=eq.'+encodeURIComponent(rule.id),{method:'PATCH',headers:{Prefer:'return=minimal'},body:JSON.stringify({active:false})});showToast('Regra desativada.');})}
 if(b.dataset.reviewBatch)reviewBatch(b.dataset.reviewBatch);
 if(b.dataset.applyBatch)applyBatch(b.dataset.applyBatch);
 if(b.hasAttribute('data-close')||b.classList.contains('modal-x'))$('#modal').close();
});
$('#refresh').onclick=()=>render();
$('#pro-logout').onclick=()=>{
 const latest=readSession()||sess;
 // Revoke only this application's session; local logout works even offline.
 if(latest?.at)fetch(CFG.URL+'/auth/v1/logout',{method:'POST',headers:{apikey:CFG.KEY,Authorization:'Bearer '+latest.at},keepalive:true}).catch(()=>{});
 generation++;sess=null;try{localStorage.removeItem(sessKey)}catch{}location.replace('painel.html');
};
window.addEventListener('storage',e=>{
 if(e.key!==sessKey||$('#app').hidden)return;
 const latest=readSession();if(!latest||latest.uid!==sess?.uid){generation++;sess=null;gate('A sessão foi encerrada ou alterada. Entre novamente.');}
});
$('#mobile-menu').onclick=()=>{const open=$('.side').classList.toggle('open');$('#mobile-menu').setAttribute('aria-expanded',String(open))};
boot();
