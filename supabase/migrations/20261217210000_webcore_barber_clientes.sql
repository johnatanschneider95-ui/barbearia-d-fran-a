-- Private reconciliation of AppBarber client records. Never overwrite existing clients.
begin;
create table if not exists wcb_migration_private.client_import_map (
 snapshot_id bigint primary key references wcb_migration_private.appbarber_snapshot(id),
 client_id uuid,
 outcome text not null check(outcome in ('inserted','linked','review')),
 reason text not null,
 recorded_at timestamptz not null default now(),
 check((outcome='review')=(client_id is null))
);
alter table wcb_migration_private.client_import_map enable row level security;
revoke all on wcb_migration_private.client_import_map from public,anon,authenticated;

create or replace function wcb_migration_private.client_phone(v text)
returns text language sql immutable set search_path='' as $$
 with a as (select regexp_replace(coalesce(v,''),'[^0-9]','','g') as d),
 b as (select case when length(d) in (12,13) and left(d,2)='55' then substring(d from 3) else d end as d from a)
 select case when d ~ '^[1-9][0-9](9[0-9]{8}|[2-5][0-9]{7})$' then d else null end from b;
$$;
create or replace function wcb_migration_private.client_name_norm(v text)
returns text language sql immutable set search_path='' as $$
 select lower(regexp_replace(btrim(coalesce(v,'')),'[[:space:]]+',' ','g'));
$$;
revoke all on function wcb_migration_private.client_phone(text),wcb_migration_private.client_name_norm(text) from public,anon,authenticated;

create or replace function public.wcb_client_import_summary()
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare result jsonb;
begin
 if not public.wcb_is_admin() then raise exception 'sem_permissao'; end if;
 select jsonb_build_object('source_total',count(s.id),'inserted',count(*) filter(where m.outcome='inserted'),
 'linked',count(*) filter(where m.outcome='linked'),'review',count(*) filter(where m.outcome='review'),
 'not_processed',count(*) filter(where m.snapshot_id is null))
 into result from wcb_migration_private.appbarber_snapshot s left join wcb_migration_private.client_import_map m on m.snapshot_id=s.id where s.dataset='clients';
 return result||jsonb_build_object('active_clients',(select count(*) from public.clients));
end $$;

create or replace function public.wcb_import_private_clients()
returns jsonb language plpgsql security definer set search_path='' as $$
begin
 if not public.wcb_is_admin() then raise exception 'sem_permissao'; end if;
 perform pg_advisory_xact_lock(76417919);
 -- Normalize each source / current record once. Bulk insert and reconcile atomically.
 with source as materialized (
  select s.id,btrim(coalesce(s.payload->>'name','')) as name,
  wcb_migration_private.client_name_norm(s.payload->>'name') as normalized_name,
  wcb_migration_private.client_phone(s.payload->>'phone') as phone
  from wcb_migration_private.appbarber_snapshot s where s.dataset='clients'
 ), conflicts as materialized (
  select phone,count(distinct normalized_name) as names from source group by phone
 ), current_clients as materialized (
  select c.id,wcb_migration_private.client_phone(c.phone) as phone,
  wcb_migration_private.client_name_norm(c.name) as normalized_name from public.clients c
 ), existing as materialized (
  select phone,count(*) as matches,(array_agg(id order by id))[1] as client_id,
  min(normalized_name) as normalized_name from current_clients where phone is not null group by phone
 ), candidates as materialized (
  select s.*,e.client_id,
  case when length(s.name) not between 1 and 200 then 'nome_invalido'
  when s.phone is null then 'telefone_invalido'
  when g.names>1 then 'conflito_origem'
  when coalesce(e.matches,0)=0 then 'new'
  when e.matches=1 and e.normalized_name=s.normalized_name then 'cadastro_existente'
  else 'conflito_base' end as disposition
  from source s left join conflicts g on g.phone=s.phone left join existing e on e.phone=s.phone
  left join wcb_migration_private.client_import_map m on m.snapshot_id=s.id where m.snapshot_id is null
 ), new_rows as materialized (
  select distinct on(phone) id,phone,name from candidates where disposition='new' order by phone,id
 ), inserted as (
  insert into public.clients(name,phone,whatsapp_opt_in)
  select name,phone,false from new_rows on conflict(phone) do nothing returning id,phone
 )
 insert into wcb_migration_private.client_import_map(snapshot_id,client_id,outcome,reason)
 select c.id,
 case when c.disposition='cadastro_existente' then c.client_id when c.disposition='new' then i.id else null end,
 case when c.disposition='cadastro_existente' then 'linked'
 when c.disposition='new' and i.id is not null then case when c.id=n.id then 'inserted' else 'linked' end
 else 'review' end,
 case when c.disposition='new' and i.id is null then 'conflito_base'
 when c.disposition='new' then case when c.id=n.id then 'novo_sem_consentimento' else 'cadastro_existente' end
 else c.disposition end
 from candidates c left join new_rows n on c.phone=n.phone and c.disposition='new'
 left join inserted i on c.phone=i.phone and c.disposition='new';
 return public.wcb_client_import_summary();
end $$;

create or replace function public.wcb_client_import_review(p_offset integer default 0,p_limit integer default 50)
returns table(snapshot_id bigint,name text,phone text,reason text)
language plpgsql stable security definer set search_path='' as $$
begin
 if not public.wcb_is_admin() then raise exception 'sem_permissao'; end if;
 if p_offset is null or p_offset<0 or p_limit is null or p_limit not between 1 and 100 then raise exception 'dados_invalidos';end if;
 return query select s.id,s.payload->>'name',s.payload->>'phone',m.reason
 from wcb_migration_private.client_import_map m join wcb_migration_private.appbarber_snapshot s on s.id=m.snapshot_id
 where m.outcome='review' order by s.id offset p_offset limit p_limit;
end $$;
revoke all on function public.wcb_client_import_summary(),public.wcb_import_private_clients(),public.wcb_client_import_review(integer,integer) from public,anon,authenticated;
grant execute on function public.wcb_client_import_summary(),public.wcb_import_private_clients(),public.wcb_client_import_review(integer,integer) to authenticated;
commit;
