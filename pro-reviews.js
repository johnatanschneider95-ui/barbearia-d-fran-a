'use strict';
const REVIEWS=(()=>{
 let filter='all';
 const modeLabel={off:'Desativado',manual:'Manual pelo WhatsApp',automatic:'Automático'};
 const nice=e=>({api_whatsapp_pendente:'A API oficial do WhatsApp ainda não está configurada.',convite_indisponivel:'Convite indisponível: confira o horário, a autorização e a situação do atendimento.'})[e?.message]||errorText(e);
 async function show(){
  const gen=generation;
  try{
   const [cfg,rows]=await Promise.all([rpc('wcb_review_settings_get',{}),rpc('wcb_review_queue_list',{})]);
   if(active!=='reviews'||gen!==generation)return;
   const ready=rows.filter(r=>r.status==='pending'&&WCB_REVIEWS.due(r.due_at)).length,received=rows.filter(r=>['accepted','manual_sent'].includes(r.status)).length;
   $('#screen').innerHTML=heading('Pós-atendimento','Agradecimento e convite para avaliar a D’França no Google, 60 minutos após concluir o serviço.')+
    '<div class="stats">'+stat('Modo atual',modeLabel[cfg.mode])+stat('Prontos na fila',ready)+stat('Aceitos ou registrados',received,'Últimos 200 convites; não são avaliações recebidas')+'</div>'+
    '<div class="grid2"><section class="card"><h2>Configuração</h2><div class="notice">'+(cfg.api_ready?'Credenciais presentes. Antes de ativar o automático, confirme se o modelo wcb_avaliacao_pos_atendimento foi aprovado na Meta e se o número está conectado.':'API oficial do WhatsApp ainda não conectada. Use o modo manual enquanto isso.')+'</div><form id="review-settings"><div class="form-grid">'+
    label('Modo de envio','<select name="mode"><option value="off" '+(cfg.mode==='off'?'selected':'')+'>Desativado</option><option value="manual" '+(cfg.mode==='manual'?'selected':'')+'>Manual · preparar após 60 minutos</option><option value="automatic" '+(cfg.mode==='automatic'?'selected':'')+' '+(!cfg.api_ready?'disabled':'')+'>Automático · API oficial</option></select>')+
    label('Link direto de avaliação do Google',input('review_url','url',cfg.review_url,'required maxlength="1000"'))+'</div><p class="muted">Apenas atendimentos futuros com autorização de pós-atendimento. No máximo um convite por cliente em 24 horas. Alterar o modo cancela os pendentes do modo anterior.</p><div class="form-actions"><a href="'+esc(cfg.review_url)+'" target="_blank" rel="noopener noreferrer" class="secondary">Testar link de avaliação</a><button class="primary" type="submit">Salvar configuração</button></div></form></section>'+
    '<section class="card"><h2>Prévia da mensagem</h2><div class="notice" id="review-preview">'+esc(WCB_REVIEWS.message('Cliente',cfg.review_url))+'</div><p class="muted">Convite voluntário para uma avaliação honesta, sem exigir nota positiva. O envio automático usa um modelo aprovado da Meta. Nenhuma mensagem é enviada ao abrir esta tela.</p></section></div>'+
    '<section class="card"><h2>Autorizações dos clientes</h2><p>Registre somente se o cliente autorizou especificamente receber o agradecimento e o convite de avaliação pelo WhatsApp. Retire a autorização quando solicitado.</p><form class="toolbar" id="review-consent-search"><input name="query" type="search" placeholder="Nome ou telefone do cliente" aria-label="Buscar cliente" minlength="2" maxlength="100" required><button class="secondary" type="submit">Buscar</button></form><div id="review-consent-results"><p class="muted">Busque um cliente para consultar ou registrar sua autorização.</p></div></section>'+
    '<section class="card"><h2>Fila e histórico</h2><div class="toolbar">'+label('Situação',select('review-filter',[['all','Todas'],['pending','Aguardando'],['manual_opened','Preparados'],['done','Aceitos ou registrados'],['issues','Falhas e não confirmados'],['cancelled','Cancelados e expirados']],filter))+'<button type="button" class="secondary" id="review-refresh">Atualizar</button></div><div id="review-list"></div></section>';
   $('#review-settings').addEventListener('submit',async e=>{
    e.preventDefault();const f=new FormData(e.target),mode=f.get('mode'),url=required(f.get('review_url')),b=e.target.querySelector('[type=submit]');
    if(!WCB_REVIEWS.validLink(url)){showToast('Cole um link direto de avaliação do Google.',true);return}
    if(mode==='automatic'&&!confirm('Ativar os envios automáticos de convites a clientes que autorizaram este contato? Confirme antes que o modelo da Meta foi aprovado. A Meta poderá cobrar por mensagem.'))return;
    if(mode!==cfg.mode&&mode!=='automatic'&&!confirm('Alterar o modo? Os convites pendentes do modo anterior serão cancelados.'))return;
    b.disabled=true;try{await rpc('wcb_review_settings_set',{p_mode:mode,p_url:url});showToast('Configuração salva.');render()}catch(e){showToast(nice(e),true);b.disabled=false}
   });
   $('input[name=review_url]').oninput=e=>{$('#review-preview').textContent=WCB_REVIEWS.message('Cliente',e.target.value)};
   $('#review-refresh').onclick=()=>render();
   const draw=()=>{
    const selected=rows.filter(r=>filter==='all'||r.status===filter||filter==='done'&&['accepted','manual_sent'].includes(r.status)||filter==='issues'&&['failed','uncertain'].includes(r.status)||filter==='cancelled'&&['cancelled','expired'].includes(r.status));
    $('#review-list').innerHTML=table(['Cliente','Conclusão','Liberado em','Modo','Situação','Ação'],selected.map(r=>[
     esc(r.client_name),esc(dateTime(r.completed_at)),esc(dateTime(r.due_at)),esc(modeLabel[r.mode]),pill(WCB_REVIEWS.status(r),['failed','uncertain'].includes(r.status)?'warn':''),
     cfg.mode==='manual'&&r.mode==='manual'&&['pending','manual_opened'].includes(r.status)&&WCB_REVIEWS.due(r.due_at)?btn(r.status==='manual_opened'?'Ver mensagem':'Preparar WhatsApp','data-review-open="'+esc(r.id)+'"')+(r.status==='manual_opened'?' '+btn('Confirmar envio','data-review-confirm="'+esc(r.id)+'"'):''):'—'
    ]));
    $('#review-list').querySelectorAll('[data-review-open]').forEach(b=>b.onclick=async()=>{
     b.disabled=true;try{
      const item=await rpc('wcb_review_manual_open',{p_id:b.dataset.reviewOpen});
      const url=WCB_EXTRA.whatsapp(item.phone,WCB_REVIEWS.message(item.name,item.review_url));if(!url)throw Error('convite_indisponivel');
      modal('Mensagem de agradecimento','<p>'+esc(WCB_REVIEWS.message(item.name,item.review_url))+'</p><div class="form-actions"><a class="primary" href="'+esc(url)+'" target="_blank" rel="noopener noreferrer">Abrir WhatsApp</a><button type="button" class="secondary" id="review-close-message">Voltar à fila</button></div><p class="muted">Confira o destinatário e envie somente se ainda não enviou. Depois confirme o envio na fila.</p>');
      $('#modal').addEventListener('close',()=>{if(active==='reviews')render()},{once:true});
      $('#review-close-message').onclick=()=>$('#modal').close();
     }catch(e){showToast(nice(e),true);b.disabled=false}
    });
    $('#review-list').querySelectorAll('[data-review-confirm]').forEach(b=>b.onclick=async()=>{if(!confirm('Confirma que você enviou a mensagem pelo WhatsApp?'))return;b.disabled=true;try{await rpc('wcb_review_manual_confirm',{p_id:b.dataset.reviewConfirm});showToast('Envio manual registrado.');render()}catch(e){showToast(nice(e),true);b.disabled=false}});
   };
   $('select[name=review-filter]').onchange=e=>{filter=e.target.value;draw()};draw();
   const search=$('#review-consent-search');
   search.onsubmit=async e=>{
    e.preventDefault();const q=required(new FormData(search).get('query')),box=$('#review-consent-results');
    box.innerHTML='<p class="muted">Buscando…</p>';
    try{
     const matches=await rpc('wcb_review_client_search',{p_query:q});if(active!=='reviews'||gen!==generation||!box.isConnected)return;
     box.innerHTML=table(['Cliente','Telefone final','Autorização','Ação'],matches.map(c=>[esc(c.name),esc(c.phone_end?'•••• '+c.phone_end:'—'),pill(c.authorized?'Autorizado':'Não autorizado',c.authorized?'':'warn'),btn(c.authorized?'Revogar':'Registrar autorização','data-review-consent="'+esc(c.id)+'"')]));
     box.querySelectorAll('[data-review-consent]').forEach(b=>b.onclick=async()=>{
      const c=matches.find(x=>x.id===b.dataset.reviewConsent);
      if(!confirm(c.authorized?'Revogar a autorização de '+c.name+' e cancelar os convites pendentes?':'Confirma que '+c.name+' autorizou receber o agradecimento e o pedido de avaliação pelo WhatsApp?'))return;
      b.disabled=true;try{await rpc('wcb_review_consent_set',{p_client:c.id,p_authorized:!c.authorized});showToast(c.authorized?'Autorização revogada.':'Autorização registrada.');search.requestSubmit()}catch(e){showToast(nice(e),true);b.disabled=false}
     });
    }catch(e){if(box.isConnected)box.innerHTML='<div class="notice error">'+esc(nice(e))+'</div>'}
   };
  }catch(e){if(active==='reviews'&&gen===generation)$('#screen').innerHTML=heading('Pós-atendimento','')+'<div class="notice error">'+esc(nice(e))+'</div>'}
 }
 return {show};
})();
