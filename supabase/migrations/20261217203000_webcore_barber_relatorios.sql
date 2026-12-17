-- Manager-only reports, no mutations of records. Historical and new operation
-- are deliberately separate. Reapply safely; no operational tables required.
begin;
create or replace function wcb_migration_private.report_date(v text)
returns date language plpgsql immutable set search_path='' as $$
declare x text:=btrim(v);
begin
 if x ~ '^\d{2}/\d{2}/\d{4}([[:space:]]|$)' then
  return make_date(substring(x,7,4)::int,substring(x,4,2)::int,substring(x,1,2)::int);
 elsif x ~ '^\d{4}-\d{2}-\d{2}([T[:space:]]|$)' then
  return make_date(substring(x,1,4)::int,substring(x,6,2)::int,substring(x,9,2)::int);
 end if; return null;
exception when datetime_field_overflow or invalid_text_representation or numeric_value_out_of_range then return null;
end $$;
create or replace function wcb_migration_private.report_cents(v text)
returns bigint language plpgsql immutable set search_path='' as $$
declare x text:=regexp_replace(btrim(replace(v,'R$','')),'[[:space:]]','','g');
begin
 if x ~ '^-?([0-9]+|[0-9]{1,3}(\.[0-9]{3})+),[0-9]{2}$' then
  return (replace(replace(x,'.',''),',','.')::numeric*100)::bigint;
 elsif x ~ '^-?[0-9]+(\.[0-9]{1,2})?$' then
  return (x::numeric*100)::bigint;
 end if; return null;
exception when numeric_value_out_of_range or invalid_text_representation then return null;
end $$;
revoke all on function wcb_migration_private.report_date(text),wcb_migration_private.report_cents(text) from public,anon,authenticated;

create or replace function public.wcb_report_period(p_year integer,p_month integer default null)
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare
 start_d date; end_d date; granularity text;
 -- Documented filter used when the historical command screen was collected.
 -- Do not infer full-year or continuous coverage merely from record dates.
 coverage_start date:=date '2026-11-18'; coverage_end date:=date '2026-12-17';
 historical jsonb; live jsonb:=jsonb_build_object('available',false);
begin
 if auth.uid() is null or not exists(select 1 from public.profiles where id=auth.uid() and role='admin') then
  raise exception 'sem_permissao' using errcode='42501';
 end if;
 if p_year is null or p_year not between 2000 and 2100 or (p_month is not null and p_month not between 1 and 12) then
  raise exception 'dados_invalidos' using errcode='22023';
 end if;
 start_d:=make_date(p_year,coalesce(p_month,1),1);
 end_d:=case when p_month is null then (start_d+interval '1 year')::date else (start_d+interval '1 month')::date end;
 granularity:=case when p_month is null then 'month' else 'day' end;

 with
 cmd_all as materialized(
  select distinct on (payload->>'command') payload from wcb_migration_private.appbarber_snapshot
  where dataset='historical_commands' and nullif(payload->>'command','') is not null
  order by payload->>'command',captured_at desc,id desc
 ), cmd as materialized(
  select wcb_migration_private.report_date(payload->>'date') d,
   payload->>'status' status,
   wcb_migration_private.report_cents(payload->>'value') cents,
   coalesce(nullif(btrim(payload->>'professional'),''),'Não informado') professional
  from cmd_all
 ), cm as materialized(
  select * from cmd where d>=start_d and d<end_d and d between coverage_start and coverage_end
 ), com_all as materialized(
  select wcb_migration_private.report_date(payload->>'date') d,
   wcb_migration_private.report_cents(payload->>'commissionValue') cents,
   coalesce(nullif(btrim(payload->>'professional'),''),'Não informado') professional,
   coalesce(nullif(btrim(payload->>'item'),''),'Não informado') item,
   payload->>'paid' paid
  from wcb_migration_private.appbarber_snapshot where dataset='historical_commissions'
 ), com as materialized(select * from com_all where d>=start_d and d<end_d and d between coverage_start and coverage_end),
 fin_all as materialized(
  select wcb_migration_private.report_date(payload->>'due') d,
   wcb_migration_private.report_date(payload->>'settled') settled,
   wcb_migration_private.report_cents(payload->>'value') cents,
   payload->>'type' type
  from wcb_migration_private.appbarber_snapshot where dataset='historical_finance'
 ), fin as materialized(select * from fin_all where d>=start_d and d<end_d and d between coverage_start and coverage_end),
 cash_all as materialized(
  select wcb_migration_private.report_date(payload->>'cashDate') d,payload->>'status' status
  from wcb_migration_private.appbarber_snapshot where dataset='historical_cash_sessions'
 ), cash as materialized(select * from cash_all where d>=start_d and d<end_d and d between coverage_start and coverage_end),
 periods as(
  select g::date d,(g+case when p_month is null then interval '1 month' else interval '1 day' end)::date next_d
  from generate_series(start_d::timestamp,(end_d-1)::timestamp,case when p_month is null then interval '1 month' else interval '1 day' end) g
 ), trend as(
  select p.d as period,
   case when p.d>coverage_end or p.next_d<=coverage_start then 'none'
        when p.d<coverage_start or p.next_d-1>coverage_end then 'partial' else 'covered' end coverage,
   case when p.d>coverage_end or p.next_d<=coverage_start then null else
    coalesce((select sum(cents) from cm where status='Fechada' and d>=p.d and d<p.next_d),0) end revenue_cents,
   case when p.d>coverage_end or p.next_d<=coverage_start then null else
    (select count(*) from cm where status='Fechada' and d>=p.d and d<p.next_d) end closed_count,
   (select count(*) from cm where status='Fechada' and cents is null and d>=p.d and d<p.next_d) missing_amounts
  from periods p
 )
 select jsonb_build_object(
  'available',true,
  'coverage_start',coverage_start,'coverage_end',coverage_end,
  'coverage',case when start_d>coverage_end or end_d<=coverage_start then 'none' when start_d<coverage_start or end_d-1>coverage_end then 'partial' else 'covered' end,
  'commands',(select jsonb_build_object('closed_count',count(*) filter(where status='Fechada'),'open_count',count(*) filter(where status='Aberta'),
   'cancelled_count',count(*) filter(where status='Cancelada'),'revenue_cents',coalesce(sum(cents) filter(where status='Fechada'),0),
   'valued_count',count(*) filter(where status='Fechada' and cents is not null),'missing_amounts',count(*) filter(where status='Fechada' and cents is null)) from cm),
  'commissions',(select jsonb_build_object('count',count(*),'total_cents',coalesce(sum(cents),0),'paid_cents',coalesce(sum(cents) filter(where paid='1'),0),
   'pending_cents',coalesce(sum(cents) filter(where paid='0'),0),'missing_amounts',count(*) filter(where cents is null),'unknown_status',count(*) filter(where paid is null or paid not in ('0','1'))) from com),
  'finance',(select jsonb_build_object('count',count(*),'credit_cents',coalesce(sum(cents) filter(where type='C'),0),
   'debit_cents',coalesce(sum(cents) filter(where type='D'),0),'settled_count',count(*) filter(where settled is not null),
   'missing_amounts',count(*) filter(where cents is null),'unknown_type',count(*) filter(where type is null or type not in ('C','D'))) from fin),
  'cash',(select jsonb_build_object('closed_count',count(*) filter(where status='Fechado'),'open_count',count(*) filter(where status='Aberto')) from cash),
  'quality',jsonb_build_object('undated_commands',(select count(*) from cmd where d is null),'undated_commissions',(select count(*) from com_all where d is null),
   'undated_finance',(select count(*) from fin_all where d is null),'undated_cash',(select count(*) from cash_all where d is null),
   'missing_command_id',(select count(*) from wcb_migration_private.appbarber_snapshot where dataset='historical_commands' and nullif(payload->>'command','') is null)),
  'series',(select coalesce(jsonb_agg(to_jsonb(s) order by period),'[]'::jsonb) from trend s),
  'professionals',(select coalesce(jsonb_agg(to_jsonb(s) order by total_cents desc,professional),'[]'::jsonb) from
   (select professional,count(*) as count,coalesce(sum(cents),0) total_cents,coalesce(sum(cents) filter(where paid='1'),0) paid_cents,
    coalesce(sum(cents) filter(where paid='0'),0) pending_cents,count(*) filter(where cents is null) missing_amounts from com group by professional) s),
  'items',(select coalesce(jsonb_agg(to_jsonb(s) order by count desc,item),'[]'::jsonb) from
   (select item,count(*) as count,coalesce(sum(cents),0) commission_cents,count(*) filter(where cents is null) missing_amounts from com group by item order by count desc,item limit 20) s)
 ) into historical;

 -- These relations may not yet have been installed. Only execute this query
 -- once the entire new operation exists. Never mix legacy appointments,
 -- legacy payments, cash floats or commissions into closed-command revenue.
 if to_regclass('public.wcb_commands') is not null
    and to_regclass('public.wcb_command_items') is not null
    and to_regclass('public.wcb_command_payments') is not null
    and to_regclass('public.wcb_cash_sessions') is not null
    and to_regclass('public.wcb_cash_entries') is not null
    and to_regclass('public.wcb_commission_events') is not null
    and to_regclass('public.wcb_commission_payouts') is not null then
  with
  cmd as materialized(
   select id,barber_id,status,final_total_cents cents,
    (coalesce(closed_at,opened_at) at time zone 'America/Sao_Paulo')::date d
   from public.wcb_commands
  ), cm as materialized(select * from cmd where d>=start_d and d<end_d),
  com as materialized(
   select barber_id,amount_cents cents,status
   from public.wcb_commission_events where earned_at>=start_d::timestamp at time zone 'America/Sao_Paulo' and earned_at<end_d::timestamp at time zone 'America/Sao_Paulo'
  ), items as materialized(
   select i.label,i.kind,i.quantity,i.quantity*i.unit_price_cents-i.discount_cents cents
   from public.wcb_command_items i join cm c on c.id=i.command_id and c.status='closed' where not i.voided
  ), pay as materialized(
   select p.method,p.amount_cents cents from public.wcb_command_payments p join cm c on c.id=p.command_id and c.status='closed'
  ), cash as materialized(
   select status,expected_cents,counted_cents from public.wcb_cash_sessions
   where (coalesce(closed_at,opened_at) at time zone 'America/Sao_Paulo')::date>=start_d
   and (coalesce(closed_at,opened_at) at time zone 'America/Sao_Paulo')::date<end_d
  ), entries as materialized(
   select direction,amount_cents cents from public.wcb_cash_entries
   where (created_at at time zone 'America/Sao_Paulo')::date>=start_d and (created_at at time zone 'America/Sao_Paulo')::date<end_d
  )
  select jsonb_build_object('available',true,
   'commands',(select jsonb_build_object('closed_count',count(*) filter(where status='closed'),'open_count',count(*) filter(where status='open'),
    'cancelled_count',count(*) filter(where status='cancelled'),'revenue_cents',coalesce(sum(cents) filter(where status='closed'),0),
    'valued_count',count(*) filter(where status='closed' and cents is not null),'missing_amounts',count(*) filter(where status='closed' and cents is null)) from cm),
   'commissions',(select jsonb_build_object('count',count(*),'total_cents',coalesce(sum(cents),0),'paid_cents',coalesce(sum(cents) filter(where status='paid'),0),
    'pending_cents',coalesce(sum(cents) filter(where status='pending'),0),'missing_amounts',count(*) filter(where cents is null)) from com),
   'cash',(select jsonb_build_object('closed_count',count(*) filter(where status='closed'),'open_count',count(*) filter(where status='open'),
    'difference_cents',coalesce(sum(counted_cents-expected_cents) filter(where status='closed'),0)) from cash),
   'manual_entries',(select jsonb_build_object('in_cents',coalesce(sum(cents) filter(where direction='in'),0),'out_cents',coalesce(sum(cents) filter(where direction='out'),0)) from entries),
   'payouts_cents',(select coalesce(sum(total_cents),0) from public.wcb_commission_payouts where (recorded_at at time zone 'America/Sao_Paulo')::date>=start_d and (recorded_at at time zone 'America/Sao_Paulo')::date<end_d),
   'series',(select coalesce(jsonb_agg(to_jsonb(s) order by period),'[]'::jsonb) from
    (select date_trunc(granularity,d::timestamp)::date period,count(*) closed_count,sum(cents) revenue_cents from cm where status='closed' group by 1) s),
   'professionals',(select coalesce(jsonb_agg(to_jsonb(s) order by total_cents desc,professional),'[]'::jsonb) from
    (select coalesce(b.name,'Profissional não identificado') professional,count(*) as count,coalesce(sum(c.cents),0) total_cents,
     coalesce(sum(c.cents) filter(where c.status='paid'),0) paid_cents,coalesce(sum(c.cents) filter(where c.status='pending'),0) pending_cents,count(*) filter(where c.cents is null) missing_amounts
     from com c left join public.barbers b on b.id=c.barber_id group by c.barber_id,b.name) s),
   'items',(select coalesce(jsonb_agg(to_jsonb(s) order by quantity desc,item),'[]'::jsonb) from
    (select label item,kind,sum(quantity) quantity,sum(cents) revenue_cents from items group by label,kind order by sum(quantity) desc,label limit 20) s),
   'payments',(select coalesce(jsonb_agg(to_jsonb(s) order by cents desc,method),'[]'::jsonb) from (select method,sum(cents) cents from pay group by method) s)
  ) into live;
 end if;
 return jsonb_build_object('year',p_year,'month',p_month,'start',start_d,'end',end_d-1,
  'timezone','America/Sao_Paulo','historical',historical,'live',live);
end $$;
revoke all on function public.wcb_report_period(integer,integer) from public,anon,authenticated;
grant execute on function public.wcb_report_period(integer,integer) to authenticated;
notify pgrst,'reload schema';
commit;
