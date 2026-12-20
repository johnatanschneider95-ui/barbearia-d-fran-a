'use strict';
const WCB_EXTRA=(()=>{
 const day=s=>typeof s==='string'&&/^\d{4}-\d{2}-\d{2}$/.test(s)&&!isNaN(Date.parse(s))&&new Date(s+'T00:00:00Z').toISOString().slice(0,10)===s;
 const localDay=t=>new Date(t).toLocaleDateString('sv-SE',{timeZone:'America/Sao_Paulo'});
 const daysSince=(stamp,today)=>stamp&&day(today)&&!isNaN(Date.parse(stamp))?Math.max(0,Math.round((Date.parse(today)-Date.parse(localDay(stamp)))/86400000)):null;
 const birthdayValid=(m,d)=>Number.isInteger(m)&&Number.isInteger(d)&&m>=1&&m<=12&&d>=1&&d<=[31,29,31,30,31,30,31,31,30,31,30,31][m-1];
 const phone=p=>{const s=String(p||'').replace(/\D/g,'');return /^\d{10,11}$/.test(s)?'55'+s:/^55\d{10,11}$/.test(s)?s:null};
 const whatsapp=(p,msg)=>{const ph=phone(p);return ph?'https://wa.me/'+ph+'?text='+encodeURIComponent(msg):null};
 const percent=(actual,target)=>Number(target)>0?Math.round(Number(actual||0)*100/Number(target)):null;
 const first=(name)=>String(name||'').trim().split(/\s+/)[0]||'';
 const greeting=(name,kind)=>kind==='birthday'?'Olá, '+first(name)+'! Feliz aniversário! Desejamos um dia especial. Abraço da Barbearia D’França.':'Olá, '+first(name)+'! Tudo bem? Estamos à disposição para o seu próximo atendimento na Barbearia D’França. Se quiser, você pode agendar pelo nosso site.';
 const goalMonth=s=>/^\d{4}-\d{2}$/.test(s||'')&&day(s+'-01')?s+'-01':null;
 return {day,localDay,daysSince,birthdayValid,phone,whatsapp,percent,greeting,goalMonth};
})();
if(typeof module!=='undefined'&&module.exports)module.exports=WCB_EXTRA;
