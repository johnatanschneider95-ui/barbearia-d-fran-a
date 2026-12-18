-- AppBarber service commission percentages for new WebCore commands only.
-- Existing public service prices and legacy professional commissions remain untouched.
begin;
do $$
declare matches integer; added integer; conflicted integer; before_count integer;
begin
 perform pg_advisory_xact_lock(76417921);
 with source as (
  select id, payload, regexp_replace(lower(btrim(payload->>'name')),'[^[:alnum:]]','','g') as k
  from wcb_migration_private.appbarber_snapshot where dataset='services'
 ), target as (
  select id, regexp_replace(lower(btrim(name)),'[^[:alnum:]]','','g') as k
  from public.services where active
 ), mapped as (
  select s.id as source_id,t.id::text as item_ref,
   replace(replace(s.payload->>'commission','%',''),',','.')::numeric as percentage
  from source s join target t on s.k=t.k
  where s.payload->>'commission' ~ '^[0-9]{1,3}([.,][0-9]{1,4})?%$'
  and (select count(*) from source x where x.k=s.k)=1
  and (select count(*) from target x where x.k=t.k)=1
 ), eligible as (
  select * from mapped where percentage between 0 and 100
 ), existing as (
  select e.item_ref from eligible e join public.wcb_commission_rules r on r.scope='service' and r.item_ref=e.item_ref and r.barber_ref is null and r.active
  where r.mode<>'pct' or r.percentage<>e.percentage
 ), inserted as (
  insert into public.wcb_commission_rules(barber_ref,scope,item_ref,mode,percentage,effective_from)
  select null,'service',e.item_ref,'pct',e.percentage,(now() at time zone 'America/Sao_Paulo')::date
  from eligible e where not exists(select 1 from public.wcb_commission_rules r where r.scope='service' and r.item_ref=e.item_ref and r.barber_ref is null and r.active)
  on conflict do nothing returning id
 )
 select (select count(*) from eligible),(select count(*) from inserted),(select count(*) from existing) into matches,added,conflicted;
 select count(*) into before_count from wcb_migration_private.appbarber_snapshot where dataset='services';
 if matches<>before_count or conflicted<>0 or matches<>18 then raise exception 'conflito_comissao_servico';end if;
end $$;
commit;
