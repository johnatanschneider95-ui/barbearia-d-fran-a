/* Pure utilities shared by the management UI and automated tests. */
(function (root, factory) {
  const api = factory();
  if (typeof module !== 'undefined' && module.exports) module.exports = api;
  else root.WCB = api;
})(typeof window !== 'undefined' ? window : globalThis, function () {
  const fold = value => String(value ?? '').normalize('NFD').replace(/[\u0300-\u036f]/g,'').trim().toLowerCase().replace(/[^a-z0-9]+/g,'_').replace(/^_|_$/g,'');
  function csv(text) {
    text = String(text).replace(/^\uFEFF/, '');
    if (!text.trim()) throw new Error('Arquivo vazio.');
    const counts = {',':0,';':0,'\t':0}; let quoted = false;
    for (let i=0; i<text.length; i++) { const c=text[i]; if(c==='"'){ if(quoted&&text[i+1]==='"') i++; else quoted=!quoted; } else if(!quoted){ if(c==='\n'||c==='\r')break; if(c in counts)counts[c]++; }}
    const sep=Object.keys(counts).sort((a,b)=>counts[b]-counts[a])[0];
    let data=[], row=[], cell='', inQuote=false;
    for(let i=0;i<text.length;i++){const c=text[i];if(c==='"'){if(inQuote&&text[i+1]==='"'){cell+='"';i++;}else if(inQuote||cell===''){inQuote=!inQuote;}else{throw new Error('Aspas inválidas no CSV.');}}
      else if(!inQuote&&c===sep){row.push(cell);cell='';}
      else if(!inQuote&&(c==='\n'||c==='\r')){if(c==='\r'&&text[i+1]==='\n')i++;row.push(cell);if(row.some(x=>x.trim()))data.push(row);row=[];cell='';}
      else cell+=c;
    }
    if(inQuote)throw new Error('Aspas não fechadas no CSV.');
    row.push(cell);if(row.some(x=>x.trim()))data.push(row);
    const headers=(data.shift()||[]).map(x=>x.trim());
    if(!headers.length||headers.some(x=>!x)||new Set(headers.map(fold)).size!==headers.length) throw new Error('Cabeçalhos vazios ou duplicados.');
    if(data.some(r=>r.length!==headers.length))throw new Error('Há linhas com quantidade de colunas diferente do cabeçalho.');
    if(!data.length)throw new Error('Nenhum registro encontrado.');
    return {headers,rows:data.map(r=>Object.fromEntries(headers.map((h,i)=>[h,r[i].trim()])))};
  }
  function cents(v) {
    let t=String(v??'').trim().replace(/R\$\s*/gi,'').replace(/\s/g,'');
    if(!t)return null;
    if(t.includes(',')){if(!/^[+-]?(?:\d{1,3}(?:\.\d{3})+|\d+),\d{1,2}$/.test(t))return null;t=t.replace(/\./g,'').replace(',','.');}
    if(!/^[+-]?\d+(?:\.\d{1,2})?$/.test(t))return null;
    const n=Math.round(Number(t)*100);return Number.isSafeInteger(n)?n:null;
  }
  function percentage(v){const t=String(v??'').trim().replace(/%$/,'').trim().replace(',','.');return /^\d+(?:\.\d{1,4})?$/.test(t)&&+t<=100?Number(t):null;}
  const datasets={products:'Produtos e estoque',services:'Serviços e preços',professionals:'Profissionais',commissions:'Comissões e regras',clients:'Clientes',appointments:'Agendamentos',commands:'Comandas e itens',cash:'Caixa e pagamentos',finance:'Receitas e despesas',packages:'Pacotes',subscriptions:'Assinaturas',loyalty:'Fidelidade',suppliers:'Fornecedores',settings:'Configurações'};
  const excluded = /(?:^|_)(senha|password|token|secret|cpf|rg|passaporte|passport|cvv|cvc|cartao_numero|numero_cartao|numero_do_cartao|card_number|dados_cartao|dados_do_cartao|nascimento|birthdate|anamnese|saude|health|chave_api)(?:_|$)/i;
  function cleanImport(parsed){const skip=parsed.headers.filter(h=>excluded.test(fold(h)));return {headers:parsed.headers.filter(h=>!skip.includes(h)),excluded:skip,rows:parsed.rows.map(row=>Object.fromEntries(Object.entries(row).filter(([h])=>!skip.includes(h))))};}
  function productFromRow(row){const m=Object.fromEntries(Object.entries(row).map(([k,v])=>[fold(k),v]));const first=(...keys)=>keys.map(k=>m[k]).find(v=>v!==undefined&&v!=='');
    const name=first('descricao','produto','nome','nome_do_produto','name');const price=cents(first('valor','valor_r','preco','valor_venda','valor_de_venda','preco_venda','price'));
    const costRaw=first('custo','preco_custo','valor_de_custo','valor_custo');const cost=costRaw?cents(costRaw):null;
    const qtyRaw=first('estoque','quantidade','saldo','qtd','qtde','saldo_estoque');const qty=qtyRaw===undefined?null:/^\d+$/.test(qtyRaw)?Number(qtyRaw):NaN;
    const id=first('id','codigo','codigo_produto','sku');const kindRaw=first('tipo','finalidade','kind');const kind=kindRaw&&/^(internal|uso|uso_interno|apenas_para_uso)$/.test(fold(kindRaw))?'internal':'sale';const commissionRaw=first('comissao','comissao_percentual','percentual_comissao');const commission=commissionRaw===undefined?null:percentage(commissionRaw);
    if(!name||price===null||price<0||costRaw&&(cost===null||cost<0)||qtyRaw!==undefined&&!Number.isSafeInteger(qty)||commissionRaw!==undefined&&commission===null)throw new Error('Nome, valor ou outro campo numérico inválido.');
    return {source_id:id||null,name,category:first('categoria','category')||null,brand:first('marca','brand')||null,kind,sku:first('sku','codigo_barras','codigo')||null,price_cents:price,cost_cents:cost,initial_stock:qty,commission_pct:commission};
  }
  function paymentBreakdown(rows,total){
    const allowed=new Set(['cash','pix','credit_card','debit_card','transfer','other']);
    if(!Number.isSafeInteger(total)||total<0||!Array.isArray(rows)||rows.length>12)throw new Error('pagamentos_invalidos');
    const result=[];for(const row of rows){if(!allowed.has(row.method))throw new Error('pagamentos_invalidos');const raw=String(row.value??'').trim();if(!raw)continue;const value=cents(raw);if(value===null||value<0||value>9999999999999)throw new Error('pagamentos_invalidos');if(value)result.push({method:row.method,amount_cents:value});}
    if(result.reduce((sum,row)=>sum+row.amount_cents,0)!==total)throw new Error('pagamento_divergente');return result;
  }
  return {fold,csv,cents,percentage,datasets,cleanImport,productFromRow,paymentBreakdown};
});
