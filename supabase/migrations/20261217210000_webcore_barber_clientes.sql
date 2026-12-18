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
declare r record; n text; p text; matched uuid; matches bigint; same_name boolean; result text; reason_text text;
begin
 if not public.wcb_is_admin() then raise exception 'sem_permissao'; end if;
 perform pg_advisory_xact_lock(76417919);
 for r in select s.id,s.payload,wcb_migration_private.client_phone(s.payload->>'phone') as phone,
 (select count(distinct wcb_migration_private.client_name_norm(x.payload->>'name'))
 from wcb_migration_private.appbarber_snapshot x where x.dataset='clients'
 and wcb_migration_private.client_phone(x.payload->>'phone')=wcb_migration_private.client_phone(s.payload->>'phone')) as distinct_names
 from wcb_migration_private.appbarber_snapshot s
 left join wcb_migration_private.client_import_map m on m.snapshot_id=s.id
 where s.dataset='clients' and m.snapshot_id is null order by s.id
 loop
  n:=btrim(coalesce(r.payload->>'name',''));p:=r.phone;matched:=null;result:='review';
  if length(n) not between 1 and 200 then reason_text:='nome_invalido';
  elsif p is null then reason_text:='telefone_invalido';
  elsif r.distinct_names>1 then reason_text:='conflito_origem';
  else
   select count(*),bool_and(wcb_migration_private.client_name_norm(c.name)=wcb_migration_private.client_name_norm(n))
   into matches,same_name from public.clients c where wcb_migration_private.client_phone(c.phone)=p;
   if matches=0 then
    insert into public.clients(name,phone,whatsapp_opt_in) values(n,p,false)
    on conflict(phone) do nothing returning id into matched;
    if matched is not null then result:='inserted';reason_text:='novo_sem_consentimento';
    else reason_text:='conflito_base'; end if;
   elsif matches=1 and same_name then
    select c.id into matched from public.clients c where wcb_migration_private.client_phone(c.phone)=p;
    result:='linked';reason_text:='cadastro_existente';
   else reason_text:='conflito_base'; end if;
  end if;
  insert into wcb_migration_private.client_import_map(snapshot_id,client_id,outcome,reason)
  values(r.id,matched,result,reason_text);
 end loop;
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
