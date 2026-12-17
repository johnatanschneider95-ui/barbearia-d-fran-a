const test=require('node:test'),assert=require('node:assert/strict'),D=require('../pro-dashboard.js');
const sample=[
 {id:'a',client_id:'x',barber_id:'b',starts_at:'2026-12-17T12:00:00Z',ends_at:'2026-12-17T12:45:00Z',status:'completed',payments:[{amount:'49.90'},{amount:10}]},
 {id:'b',client_id:'x',barber_id:'b',starts_at:'2026-12-17T12:15:00Z',ends_at:'2026-12-17T13:00:00Z',status:'confirmed',payments:[{amount:'14.00'}]},
 {id:'c',client_id:'y',barber_id:'b',starts_at:'2026-12-17T13:00:00Z',ends_at:'2026-12-17T13:20:00Z',status:'completed',payments:{amount:'50.10'}},
 {id:'d',client_id:'z',barber_id:'c',starts_at:'2026-12-17T13:00:00Z',ends_at:'2026-12-17T13:20:00Z',status:'cancelled',payments:[{amount:100}]},
 {id:'e',client_id:null,barber_id:'c',starts_at:'2026-12-17T15:00:00Z',ends_at:'2026-12-17T15:30:00Z',status:'completed',payments:[{amount:null}]},
 {id:'f',client_id:'x',barber_id:'c',starts_at:'2026-12-22T15:00:00Z',ends_at:'2026-12-22T15:30:00Z',status:'completed',payments:[]}
];
test('indicadores usam clientes únicos dos concluídos e pagamentos registrados somente dos concluídos',()=>{
 const s=D.summarize(sample);
 assert.equal(s.appointments,5);assert.equal(s.completed,4);assert.equal(s.open,1);
 assert.equal(s.clients,2);assert.equal(s.missingClients,1);assert.equal(s.cancelled,1);
 assert.equal(s.paid,11000);assert.equal(s.paymentRecords,3);assert.equal(s.missingPaymentAmounts,1);
});
test('limites de data civil de São Paulo e virada de mês',()=>{
 assert.equal(D.isoDay('2026-12-18T01:15:00Z'),'2026-12-17');
 assert.equal(D.boundary('2026-12-17'),'2026-12-17T03:00:00.000Z');
 assert.equal(D.dayPlus('2026-12-31',1),'2027-01-01');
 assert.deepEqual(D.monthBounds('2026-12-17'),{start:'2026-12-01',end:'2027-01-01'});
});
test('gráfico por períodos concilia com o mês',()=>{
 const w=D.weeks(sample,'2026-12-17');
 assert.equal(w.length,5);assert.equal(w.reduce((n,s)=>n+s.appointments,0),5);
 assert.equal(w.reduce((n,s)=>n+s.paid,0),11000);
 assert.equal(w.at(-1).end,'2026-12-31');
});
test('agenda funciona com profissionais vazios e sobreposição de horários',()=>{
 const t=D.timeline(sample.slice(0,5),[{id:'b',name:'Teste B'},{id:'c',name:'Teste C'}],'2026-12-17');
 assert.equal(t.records.length,4);assert.equal(t.columns[0].lanes,2);
 assert.equal(t.columns[0].events[1].lane,1);assert.equal(t.columns[0].events[2].lane,0);
 assert.equal(t.columns[1].events.length,1);
 assert.equal(D.timeline([],[],'2026-12-17').records.length,0);
});
