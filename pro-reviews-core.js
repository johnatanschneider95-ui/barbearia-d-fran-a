'use strict';
const WCB_REVIEWS=(()=>{
 const validLink=url=>typeof url==='string'&&url.length<=1000&&/^https:\/\/(search\.google\.com\/local\/writereview\?placeid=[A-Za-z0-9_-]+|g\.page\/r\/[A-Za-z0-9_-]+\/review|maps\.app\.goo\.gl\/[A-Za-z0-9_-]+)(\?[A-Za-z0-9_=&%-]+)?$/.test(url);
 const message=(name,link)=>'Olá, '+(String(name||'').trim().split(/\s+/)[0]||'cliente')+'! Obrigado por escolher a Barbearia D’França. Sua opinião é muito importante para nós. Se quiser, conte como foi sua experiência no Google: '+link+'\n\nSe preferir não receber novos convites, avise nossa equipe.';
 const due=(stamp,now=Date.now())=>Number.isFinite(Date.parse(stamp))&&Date.parse(stamp)<=now&&Date.parse(stamp)>=now-48*3600000;
 const statuses={pending:'Aguardando',manual_opened:'Preparado para envio',manual_sent:'Envio manual registrado',submitted:'Enviado à API',accepted:'Aceito pelo WhatsApp',failed:'Falhou',uncertain:'Envio não confirmado',cancelled:'Cancelado',expired:'Expirado'};
 const status=(row,now=Date.now())=>row.status==='pending'&&due(row.due_at,now)?'Pronto para envio':statuses[row.status]||'—';
 return {validLink,message,due,status};
})();
if(typeof module!=='undefined'&&module.exports)module.exports=WCB_REVIEWS;
