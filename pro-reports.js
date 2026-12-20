'use strict';
// Report exports contain aggregate business figures, never customer records.
const REPORTS=(()=>{
 const months=['Janeiro','Fevereiro','Março','Abril','Maio','Junho','Julho','Agosto','Setembro','Outubro','Novembro','Dezembro'];
 const local=new Date().toLocaleDateString('sv-SE',{timeZone:'America/Sao_Paulo'}).split('-');
 let year=Number(local[0]),month=Number(local[1]),mode='monthly',source='live',request=0;
 const count=n=>n==null?'—':Number(n).toLocaleString('pt-BR');
 const date=s=>s?s.slice(0,10).split('-').reverse().join('/'):'—';
 const currency=v=>v==null?'':(Number(v)/100).toFixed(2).replace('.',',');
 const coverageLabel=c=>({none:'Sem dados importados',partial:'Cobertura parcial',covered:'Período coletado'})[c]||'Registros disponíveis';
 const csvCell=v=>'"'+String(v??'').replace(/^[\s]*[=+@\t\r]/,m=>"'"+m).replace(/^-(?!\d+(?:,\d+)?$)/,"'-").replace(/"/g,'""')+'"';
 const csv=rows=>'\ufeff'+rows.map(r=>r.map(csvCell).join(';')).join('\r\n');
 const avg=c=>Number(c.valued_count)>0?Math.round(Number(c.revenue_cents)/Number(c.valued_count)):null;
 const periodLabel=r=>r.month?months[r.month-1]+' de '+r.year:'Ano de '+r.year;
 function csvRows(r,key){
  const d=r[key],hist=key==='historical',absent=hist&&d.coverage==='none',c=d.commands||{},m=d.commissions||{},f=d.finance||{},k=d.cash||{},n=v=>absent?'':v,v=x=>absent?'':currency(x);
  const rows=[['D’França · Gestão PRO','Relatório '+periodLabel(r)],['Origem',hist?'Histórico AppBarber':'Operação Gestão PRO'],['Período',date(r.start)+' a '+date(r.end)],['Fuso horário',r.timezone]];
  if(hist)rows.push(['Cobertura',coverageLabel(d.coverage)],['Coleta disponível',date(d.coverage_start)+' a '+date(d.coverage_end)],['Critério','Data da comanda; somente fechadas no faturamento. Financeiro por vencimento.']);
  else rows.push(['Critério','Data de fechamento (ou abertura se não fechada); somente fechadas no faturamento.']);
  rows.push(['Indicador','Valor'],['Faturamento das comandas fechadas',v(c.revenue_cents)],['Comandas fechadas',n(c.closed_count)],['Comandas abertas',n(c.open_count)],['Comandas canceladas',n(c.cancelled_count)],['Ticket médio com valor informado',v(avg(c))],['Comandas sem valor',n(c.missing_amounts)],['Comissão registrada',v(m.total_cents)],['Comissão marcada como paga',v(m.paid_cents)],['Comissão pendente',v(m.pending_cents)],['Comissões sem valor',n(m.missing_amounts)],['Caixas fechados',n(k.closed_count)],['Caixas abertos',n(k.open_count)]);
  if(hist)rows.push(['Créditos financeiros por vencimento (C)',v(f.credit_cents)],['Débitos financeiros por vencimento (D)',v(f.debit_cents)],['Lançamentos com data de baixa',n(f.settled_count)],['Lançamentos sem valor',n(f.missing_amounts)],['Registros de origem sem data ou ID',Object.values(d.quality||{}).reduce((a,b)=>a+Number(b||0),0)]);
  else rows.push(['Entradas manuais de caixa',v(d.manual_entries?.in_cents)],['Saídas manuais de caixa',v(d.manual_entries?.out_cents)],['Acertos de comissão pagos no período',v(d.payouts_cents)],['Diferença de caixa',v(k.difference_cents)]);
  rows.push([],['Data','Faturamento (R$)','Comandas fechadas','Cobertura','Sem valor']);
  for(const s of d.series||[])rows.push([date(s.period),currency(s.revenue_cents),s.closed_count,s.coverage?coverageLabel(s.coverage):'Registrado',s.missing_amounts]);
  rows.push([],['Profissional','Lançamentos de comissão','Comissão total (R$)','Paga (R$)','Pendente (R$)','Sem valor']);
  for(const p of d.professionals||[])rows.push([p.professional,p.count,currency(p.total_cents),currency(p.paid_cents),currency(p.pending_cents),p.missing_amounts]);
  rows.push([],hist?['Item','Lançamentos de comissão','Comissão (R$)','Sem valor']:['Item','Tipo','Quantidade','Faturamento (R$)']);
  for(const i of d.items||[])rows.push(hist?[i.item,i.count,currency(i.commission_cents),i.missing_amounts]:[i.item,({service:'Serviço',product:'Produto',package:'Pacote',subscription:'Assinatura'})[i.kind]||i.kind,i.quantity,currency(i.revenue_cents)]);
  if(!hist&&d.finance_flow){const ff=d.finance_flow;rows.push([],['Fluxo financeiro registrado','Valor (R$)'],['Vendas recebidas',currency(ff.sales_cents)],['Outras receitas recebidas',currency(ff.other_receipts_cents)],['Despesas pagas',currency(ff.expenses_cents)],['Comissões pagas',currency(ff.payouts_cents)],['Fluxo líquido registrado',currency(ff.net_cents)],['A pagar: saldo atual de vencimentos no período',currency(ff.pending_pay_cents)],['A receber: saldo atual de vencimentos no período',currency(ff.pending_receive_cents)]);}
  if(!hist){rows.push([],['Forma de pagamento','Valor (R$)']);for(const p of d.payments||[])rows.push([p.method,currency(p.cents)]);}
  return rows;
 }
 function download(r,key){
  const content=csv(csvRows(r,key)),blob=new Blob([content],{type:'text/csv;charset=utf-8'}),url=URL.createObjectURL(blob),a=document.createElement('a');
  a.href=url;a.download='dfranca-relatorio-'+r.year+(r.month?'-'+String(r.month).padStart(2,'0'):'')+'-'+key+'.csv';document.body.appendChild(a);a.click();a.remove();setTimeout(()=>URL.revokeObjectURL(url),1000);
 }
 function chart(series,monthly,hist){
  if(!series.length)return empty('Nenhuma comanda fechada registrada neste período.');
  const max=Math.max(1,...series.map(s=>Math.abs(Number(s.revenue_cents||0))));
  return '<div class="report-trend">'+series.map(s=>{
   const label=monthly?s.period.slice(8,10):months[Number(s.period.slice(5,7))-1].slice(0,3);
   const w=s.revenue_cents===null?0:Math.min(100,Math.abs(Number(s.revenue_cents))/max*100);
   const text=s.revenue_cents===null?'Não importado':money(s.revenue_cents);
   const marks=s.coverage==='partial'?' · Parcial':s.missing_amounts?' · Valor incompleto':'';
   return '<div class="report-trend-row"><span>'+esc(label)+'</span><div class="report-track '+(s.coverage==='none'?'uncovered':'')+'" aria-hidden="true"><span style="width:'+w+'%"></span></div><span class="report-value">'+esc(text+marks)+'</span></div>';
  }).join('')+'</div>';
 }
 const card=(title,desc,inner)=>'<div class="card report-card"><h2>'+esc(title)+'</h2>'+(desc?'<p>'+esc(desc)+'</p>':'')+inner+'</div>';
 function body(r,key){
  const d=r[key],hist=key==='historical';
  if(!d?.available)return '<div class="notice">O relatório da operação nova ficará disponível quando os módulos de caixa e comandas forem instalados. Nenhum valor do sistema anterior foi incorporado a esta operação.</div>';
  const c=d.commands,m=d.commissions,k=d.cash,f=d.finance,missing=hist&&d.coverage==='none',qm=Object.values(d.quality||{}).reduce((a,b)=>a+Number(b||0),0);
  let html='<div class="report-meta"><div><strong>'+esc(periodLabel(r))+'</strong><span>'+esc(date(r.start)+' – '+date(r.end))+'</span></div>'+pill(hist?coverageLabel(d.coverage):'Registros Gestão PRO',hist&&d.coverage!=='covered'?'warn':'')+'</div>';
  if(hist)html+='<div class="notice">Histórico coletado de <strong>'+esc(date(d.coverage_start))+' a '+esc(date(d.coverage_end))+'</strong>. '+(missing?'Nenhum dado importado para este período; não é ausência de faturamento.':'Faturamento pela data da comanda, somente fechadas. O histórico não é somado à nova operação.')+'</div>';
  else html+='<div class="notice">Somente registros novos deste módulo. Comandas fechadas pela data de fechamento. O painel antigo, o AppBarber e os saldos de abertura ficam fora do faturamento.</div>';
  if(missing)return html;
  if(qm||c.missing_amounts||m.missing_amounts||m.unknown_status||f?.missing_amounts||f?.unknown_type)html+='<div class="notice">Conferência necessária: '+esc([qm?qm+' registros históricos sem data ou identificação':null,c.missing_amounts?c.missing_amounts+' comandas sem valor':null,m.missing_amounts?m.missing_amounts+' comissões sem valor':null,m.unknown_status?m.unknown_status+' comissões sem situação':null,f?.missing_amounts?f.missing_amounts+' lançamentos sem valor':null,f?.unknown_type?f.unknown_type+' lançamentos sem tipo':null].filter(Boolean).join(' · '))+'. Totais representam somente valores informados.</div>';
  html+='<div class="stats">'+stat('Faturamento registrado',money(c.revenue_cents),'Somente comandas fechadas')+stat('Comandas fechadas',count(c.closed_count),count(c.open_count)+' abertas · '+count(c.cancelled_count)+' canceladas')+stat('Ticket médio',money(avg(c)),'Por comanda com valor informado')+stat('Comissão registrada',money(m.total_cents),count(m.count)+' lançamentos')+'</div>';
  html+=card(r.month?'Evolução diária':'Evolução mensal','Faturamento das comandas fechadas. '+(hist?'Dias e meses fora da coleta não recebem valor zero.':'Exibe os períodos com venda registrada.'),chart(d.series||[],!!r.month,hist));
  html+='<div class="grid2">'+card('Comissões','Situação atual dos lançamentos associados ao período.','<div class="list-row"><span>Marcadas como pagas</span><b>'+esc(money(m.paid_cents))+'</b></div><div class="list-row"><span>Pendentes</span><b>'+esc(money(m.pending_cents))+'</b></div>'+(hist?'':'<div class="list-row"><span>Acertos pagos no período</span><b>'+esc(money(d.payouts_cents))+'</b></div>'))+
  card('Caixa e financeiro',hist?'Financeiro da origem por vencimento. Valores mantêm o sinal original; não representam lucro nem são somados ao faturamento.':'Movimentações manuais não são vendas.','<div class="list-row"><span>Caixas fechados</span><b>'+esc(count(k.closed_count))+'</b></div><div class="list-row"><span>Caixas abertos</span><b>'+esc(count(k.open_count))+'</b></div>'+(hist?'<div class="list-row"><span>Créditos (C)</span><b>'+esc(money(f.credit_cents))+'</b></div><div class="list-row"><span>Débitos (D)</span><b>'+esc(money(f.debit_cents))+'</b></div><div class="list-row"><span>Lançamentos com baixa informada</span><b>'+esc(count(f.settled_count))+'</b></div>':'<div class="list-row"><span>Entradas manuais</span><b>'+esc(money(d.manual_entries.in_cents))+'</b></div><div class="list-row"><span>Saídas manuais</span><b>'+esc(money(d.manual_entries.out_cents))+'</b></div><div class="list-row"><span>Diferença caixa fechado</span><b>'+esc(money(k.difference_cents))+'</b></div>'))+'</div>';
  html+=card('Comissões por profissional','Valores de cada lançamento na origem; não recalculados pela taxa atual.',table(['Profissional','Lançamentos','Total','Pagas','Pendentes','Sem valor'],(d.professionals||[]).map(p=>[esc(p.professional),esc(count(p.count)),esc(money(p.total_cents)),esc(money(p.paid_cents)),esc(money(p.pending_cents)),esc(count(p.missing_amounts))])));
  html+=card(hist?'Itens no relatório de comissões':'Itens mais vendidos',hist?'Até 20 itens por número de lançamentos de comissão; não equivale à quantidade vendida.':'Até 20 itens por quantidade registrada nas comandas fechadas.',table(hist?['Item','Lançamentos','Comissão','Sem valor']:['Item','Tipo','Qtd.','Faturamento'],(d.items||[]).map(i=>hist?[esc(i.item),esc(count(i.count)),esc(money(i.commission_cents)),esc(count(i.missing_amounts))]:[esc(i.item),esc(({service:'Serviço',product:'Produto',package:'Pacote',subscription:'Assinatura'})[i.kind]||i.kind),esc(count(i.quantity)),esc(money(i.revenue_cents))])));
  if(!hist&&d.finance_flow)html+=FINANCE.flowCard(d.finance_flow);
  if(!hist)html+=card('Formas de pagamento','Pagamentos das comandas fechadas no período.',table(['Forma','Total'],(d.payments||[]).map(p=>[esc(({cash:'Dinheiro',pix:'Pix',credit_card:'Crédito',debit_card:'Débito',transfer:'Transferência',other:'Outros'})[p.method]||p.method),esc(money(p.cents))])));
  return html;
 }
 async function show(){
  const screen=$('#screen'),id=++request,gen=generation;
  screen.innerHTML=heading('Relatórios','Acompanhe o desempenho mensal e anual da barbearia.')+
  '<div class="card report-controls"><form id="report-filter" class="toolbar">'+label('Tipo de relatório',select('report-mode',[['monthly','Mensal'],['annual','Anual']],mode))+label('Ano',input('report-year','number',year,'min="2000" max="2100" required'))+'<label id="report-month-label" '+(mode==='annual'?'hidden':'')+'>Mês'+select('report-month',months.map((m,i)=>[i+1,m]),month)+'</label>'+label('Origem',select('report-source',[['historical','Histórico AppBarber'],['live','Gestão PRO']],source))+'<button class="primary" type="submit">Consultar</button></form><div class="row-actions"><button class="secondary" id="report-csv" disabled>Baixar CSV</button><button class="secondary" id="report-print" disabled>Imprimir / PDF</button></div></div><div id="report-result" role="status">'+empty('Consultando relatório…')+'</div>';
  const filter=$('#report-filter');
  filter.elements['report-mode'].onchange=e=>{$('#report-month-label').hidden=e.target.value==='annual'};
  filter.onsubmit=e=>{e.preventDefault();mode=filter.elements['report-mode'].value;year=Number(filter.elements['report-year'].value);month=Number(filter.elements['report-month'].value);source=filter.elements['report-source'].value;show()};
  try{
   const params={p_year:year,p_month:mode==='annual'?null:month};
   const [r,flow]=await Promise.all([rpc('wcb_report_period',params),source==='live'?rpc('wcb_fin_report',params).catch(()=>null):Promise.resolve(null)]);if(flow&&r?.live)r.live.finance_flow=flow;
   if(id!==request||gen!==generation||active!=='reports')return;
   if(!r||!r[source])throw new Error('dados_invalidos');
   $('#report-result').innerHTML=body(r,source);
   const ready=r[source].available;
   $('#report-csv').disabled=!ready;$('#report-print').disabled=!ready;
   const key=source;$('#report-csv').onclick=()=>download(r,key);$('#report-print').onclick=()=>window.print();
  }catch(e){
   if(id!==request||gen!==generation||active!=='reports')return;
   $('#report-result').innerHTML='<div class="notice error" role="alert">'+esc(errorText(e))+'</div>';
  }
 }
 return {show,csvRows,csv,avg,periodLabel,coverageLabel};
})();
if(typeof module!=='undefined'&&module.exports)module.exports=REPORTS;
