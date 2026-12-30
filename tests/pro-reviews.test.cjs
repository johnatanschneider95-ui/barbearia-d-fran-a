const test=require('node:test'),assert=require('node:assert/strict'),review=require('../pro-reviews-core.js'),nav=require('../pro-nav.js');
test('aceita somente formatos de link de avaliação do Google',()=>{
 assert.ok(review.validLink('https://search.google.com/local/writereview?placeid=ChIJ05v6tSHd3JQR_dVapm0amZs'));
 assert.ok(review.validLink('https://g.page/r/abc-def/review'));
 assert.equal(review.validLink('https://search.google.com.evil.com/local/writereview?placeid=ABC'),false);
 assert.equal(review.validLink('https://www.google.com/search?q=barber'),false);
 assert.equal(review.validLink('javascript:alert(1)'),false);
});
test('a mensagem agradece e solicita opinião livre, incluindo link e saída',()=>{
 const link='https://search.google.com/local/writereview?placeid=ABC';
 const s=review.message('João Silva',link);
 assert.match(s,/Olá, João!/);assert.match(s,/Obrigado/);assert.ok(s.includes(link));assert.match(s,/não receber novos convites/);assert.doesNotMatch(s,/5 estrelas|desconto|nota positiva/);
});
test('fila não fica disponível antecipadamente ou após expiração',()=>{
 const now=Date.parse('2026-12-30T18:00:00Z');
 assert.equal(review.due('2026-12-30T18:01:00Z',now),false);
 assert.equal(review.due('2026-12-30T18:00:00Z',now),true);
 assert.equal(review.due('2026-12-28T17:59:59Z',now),false);
 assert.equal(review.due('invalid',now),false);
 assert.equal(review.status({status:'accepted'},now),'Aceito pelo WhatsApp');
});
test('menu de avaliação exclusivo do administrador',()=>{
 assert.equal(nav.validPro('reviews'),true);
 assert.match(nav.navHtml('admin','pro','reviews'),/Pós-atendimento/);
 assert.doesNotMatch(nav.navHtml('barber','team','agenda'),/Pós-atendimento|reviews/);
});
