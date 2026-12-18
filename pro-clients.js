'use strict';
const CLIENTS=(()=>{
 const reasons={telefone_invalido:'Telefone inválido ou incompleto',nome_invalido:'Nome inválido',conflito_origem:'Mesmo telefone, nomes diferentes no AppBarber',conflito_base:'Telefone já associado a outro cadastro'};
 let query='',page=0,review=false,reviewPage=0;
 const pageSize=50;
 async function show(){
  const gen=generation;
  try{
   const [clients,summary]=await Promise.all([list('clients?select=id,name,phone,whatsapp_opt_in,created_at&order=name,id'),rpc('wcb_client_import_summary',{})]);
   if(gen!==generation||active!=='clients')return;
   const s=$('#screen');
   s.innerHTML=heading('Clientes','Cadastros para agenda e atendimento. Confira as pendências sem perder os registros de origem.')+
    '<div class="stats">'+stat('Clientes ativos',summary.active_clients)+stat('Importados',summary.inserted)+stat('Já vinculados',summary.linked)+stat('Para revisar',summary.review)+'</div>'+
    '<div class="card"><div class="toolbar"><button id="clients-list" class="'+(!review?'primary':'secondary')+'">Cadastrados</button><button id="clients-review" class="'+(review?'primary':'secondary')+'">Pendências ('+esc(summary.review)+')</button></div><div id="client-content"></div></div>'+
    '<p class="muted">A importação não enviou mensagens nem presumiu autorização de WhatsApp. E-mails e pontos originais continuam preservados no histórico privado.</p>';
   $('#clients-list').onclick=()=>{review=false;show()};$('#clients-review').onclick=()=>{review=true;show()};
   if(review){
    const rows=await rpc('wcb_client_import_review',{p_offset:reviewPage*pageSize,p_limit:pageSize});
    if(gen!==generation||active!=='clients'||!review)return;
    $('#client-content').innerHTML=table(['Nome na origem','Telefone na origem','Motivo'],rows.map(c=>[esc(c.name),esc(c.phone||'—'),esc(reasons[c.reason]||'Revisar')]))+
     '<div class="toolbar"><button id="cl-prev" class="secondary" '+(!reviewPage?'disabled':'')+'>Anterior</button><span>Página '+(reviewPage+1)+'</span><button id="cl-next" class="secondary" '+((reviewPage+1)*pageSize>=summary.review?'disabled':'')+'>Próxima</button></div><p class="muted">Confira os dados com o cliente antes de criar ou vincular um cadastro. Nenhum cadastro conflitante foi sobrescrito.</p>';
    $('#cl-prev').onclick=()=>{reviewPage--;show()};$('#cl-next').onclick=()=>{reviewPage++;show()};
   }else{
    $('#client-content').innerHTML='<div class="toolbar"><label>Pesquisar cliente<input id="client-query" placeholder="Nome ou telefone" value="'+esc(query)+'" autocomplete="off"></label></div><div id="client-results"></div>';
    const draw=()=>{
     const q=WCB.fold(query),digits=query.replace(/\D/g,'');
     const filtered=clients.filter(c=>!q||WCB.fold(c.name).includes(q)||(digits&&String(c.phone).replace(/\D/g,'').includes(digits)));
     const pages=Math.max(1,Math.ceil(filtered.length/pageSize));page=Math.min(page,pages-1);
     $('#client-results').innerHTML='<p class="muted">'+esc(filtered.length)+' clientes encontrados</p>'+table(['Nome','Telefone','Autorização WhatsApp'],filtered.slice(page*pageSize,(page+1)*pageSize).map(c=>[esc(c.name),esc(c.phone),pill(c.whatsapp_opt_in?'Registrada':'Não registrada',c.whatsapp_opt_in?'':'warn')]))+'<div class="toolbar"><button id="cl-prev" class="secondary" '+(!page?'disabled':'')+'>Anterior</button><span>Página '+(page+1)+' de '+pages+'</span><button id="cl-next" class="secondary" '+(page+1>=pages?'disabled':'')+'>Próxima</button></div>';
     $('#cl-prev').onclick=()=>{page--;draw()};$('#cl-next').onclick=()=>{page++;draw()};
    };
    $('#client-query').oninput=e=>{query=e.target.value;page=0;draw()};draw();
   }
  }catch(e){if(gen===generation&&active==='clients')$('#screen').innerHTML=heading('Clientes','Cadastro e migração')+'<div class="notice error">'+esc(errorText(e))+'</div>';}
 }
 return {show};
})();
