-- Private landing zone was created separately, without touching existing D'França tables.
-- Reproduce it idempotently for a test database. No private data is embedded here.
begin;
create schema if not exists wcb_migration_private;
revoke all on schema wcb_migration_private from public, anon, authenticated;
create table if not exists wcb_migration_private.appbarber_snapshot (
 id bigint generated always as identity primary key,
 dataset text not null,
 payload jsonb not null check(jsonb_typeof(payload)='object'),
 captured_at timestamptz not null default now()
);
alter table wcb_migration_private.appbarber_snapshot enable row level security;
revoke all on all tables in schema wcb_migration_private from public,anon,authenticated;
revoke all on all sequences in schema wcb_migration_private from public,anon,authenticated;

-- Admin-only counts; no customer names, phones, financial detail or raw JSON.
create or replace function public.wcb_snapshot_counts()
returns table(dataset text,record_count bigint,first_capture timestamptz,last_capture timestamptz)
language plpgsql stable security definer set search_path='' as $$
begin
 if not public.wcb_is_admin() then raise exception 'sem_permissao'; end if;
 return query select s.dataset,count(*),min(s.captured_at),max(s.captured_at)
 from wcb_migration_private.appbarber_snapshot s group by s.dataset order by s.dataset;
end $$;
revoke all on function public.wcb_snapshot_counts() from public,anon;
grant execute on function public.wcb_snapshot_counts() to authenticated;

-- Build a reviewed import batch for products only. Internal use and sale remain
-- distinct. No existing products or stock are modified until explicit application.
-- This handles the observed source's Brazilian-formatted price/percent/stock fields.
create or replace function public.wcb_stage_private_products()
returns uuid language plpgsql security definer set search_path='' as $$
declare records jsonb; digest_hex text;
begin
 if not public.wcb_is_admin() then raise exception 'sem_permissao'; end if;
 select jsonb_agg(jsonb_build_object('payload',p.payload,'normalized',
   case when nullif(btrim(p.payload->>'name'),'') is not null
     and p.payload->>'price' ~ '^[0-9]+(\.[0-9]{3})*(,[0-9]{1,2})?$'
     and p.payload->>'stock' ~ '^[0-9]{1,10}$'
     and p.payload->>'commission' ~ '^[0-9]{1,3}([.,][0-9]{1,4})?%$'
     and p.payload->>'kind' in ('sale','internal')
   then jsonb_build_object(
     'source_id','appbarber-snapshot:'||p.id::text,
     'name',btrim(p.payload->>'name'),
     'category',nullif(btrim(p.payload->>'category'),''),
     'brand',nullif(btrim(p.payload->>'brand'),''),
     'sku',null,'kind',p.payload->>'kind',
     'price_cents',round(replace(replace(p.payload->>'price','.',''),',','.')::numeric*100),
     'cost_cents',null,'initial_stock',(p.payload->>'stock')::bigint,
     'commission_pct',replace(replace(p.payload->>'commission','%',''),',','.')::numeric
   ) else null end) order by p.id) into records
 from wcb_migration_private.appbarber_snapshot p where p.dataset='products';
 if records is null then raise exception 'lote_invalido'; end if;
 -- sha256 is a built-in PostgreSQL function; no extension or external calls.
 digest_hex:=encode(sha256(convert_to(records::text,'UTF8')),'hex');
 return public.wcb_stage_import('products','Snapshot AppBarber – produtos (revisão)',digest_hex,records);
end $$;
revoke all on function public.wcb_stage_private_products() from public,anon;
grant execute on function public.wcb_stage_private_products() to authenticated;
-- Paginated, read-only historical records are intentionally separated from PDV.
-- Only the existing administrator can read the captured operational fields.
create or replace function public.wcb_snapshot_history(p_dataset text,p_offset integer default 0,p_limit integer default 50)
returns table(snapshot_id bigint,payload jsonb,captured_at timestamptz)
language plpgsql stable security definer set search_path='' as $$
begin
 if not public.wcb_is_admin() then raise exception 'sem_permissao'; end if;
 if p_dataset is null or p_dataset not in ('clients','products','services','professionals','packages','historical_commands','open_commands','historical_commissions','historical_cash_sessions','historical_finance') or p_offset is null or p_offset<0 or p_limit is null or p_limit not between 1 and 100 then raise exception 'dados_invalidos'; end if;
 return query select s.id,s.payload,s.captured_at from wcb_migration_private.appbarber_snapshot s
 where s.dataset=p_dataset order by s.id offset p_offset limit p_limit;
end $$;
revoke all on function public.wcb_snapshot_history(text,integer,integer) from public,anon,authenticated;
grant execute on function public.wcb_snapshot_history(text,integer,integer) to authenticated;
commit;
