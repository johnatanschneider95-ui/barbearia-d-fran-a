'use strict';
const WCB_PROF=(()=>{
 const dayPattern=/^\d{4}-\d{2}-\d{2}$/;
 function validDay(x){return dayPattern.test(x)&&!Number.isNaN(Date.parse(x))&&new Date(x+'T00:00:00Z').toISOString().slice(0,10)===x}
 function validPeriod(from,to){return validDay(from)&&validDay(to)&&from<=to&&(Date.parse(to)-Date.parse(from))/86400000<=366}
 function period(type,today){if(!validDay(today))throw Error('data_invalida');return{from:type==='year'?today.slice(0,4)+'-01-01':type==='month'?today.slice(0,7)+'-01':today,to:today}}
 const money=n=>Number(n/100).toLocaleString('pt-BR',{style:'currency',currency:'BRL'});
 const ruleLabel=i=>i.commission_mode==='pct'?Number(i.commission_pct).toLocaleString('pt-BR')+'%':i.commission_mode==='fixed'?money(i.commission_fixed_cents)+' por unidade':'A definir';
 const commandStatus=x=>({open:'Em aberto · caixa',closed:'Finalizada',cancelled:'Cancelada'})[x]||'Desconhecido';
 const commissionStatus=x=>({pending:'A receber',paid:'Acertada',unconfigured:'A definir'})[x]||'Desconhecido';
 const commandTotal=items=>items.reduce((sum,i)=>sum+Number(i.unit_price_cents)*Number(i.quantity)-Number(i.discount_cents),0);
 return {period,validPeriod,ruleLabel,commandStatus,commissionStatus,commandTotal};
})();
if(typeof module!=='undefined'&&module.exports)module.exports=WCB_PROF;
