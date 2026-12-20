-- Operational plans and loyalty. No charges are sent to a gateway, and no legacy
-- transactions, appointments, source data or prices are modified.
begin;
create table public.wcb_plans (
 id uuid primary key default gen_random_uuid(), source_snapshot_id bigint unique,
 name text not null check(length(btrim(name)) between 1 and 200),
 kind text not null check(kind in ('package','subscription')),
 price_cents bigint not null check(price_cents between 1 and 1000000000),
 commission_pct numeric(7,4) not null check(commission_pct between 0 and 100),
 valid_days integer check(valid_days between 0 and 3660),
 services jsonb not null default '[]' check(jsonb_typeof(services)='array'),
 active boolean not null default false, updated_at timestamptz not null default now(),
 check(not active or (valid_days is not null and jsonb_array_length(services)>0 and (kind='package' or valid_days>0)))
);
create table public.wcb_plan_item_snapshots (
 command_item_id uuid primary key references public.wcb_command_items(id),plan_id uuid not null references public.wcb_plans(id),
 kind text not null check(kind in ('package','subscription')),plan_name text not null,
 valid_days integer not null check(valid_days between 0 and 3660),services jsonb not null check(jsonb_typeof(services)='array' and jsonb_array_length(services)>0)
);
create table public.wcb_plan_sales (
 id uuid primary key references public.wcb_command_items(id), plan_id uuid not null references public.wcb_plans(id),client_id uuid not null,
 kind text not null check(kind in ('package','subscription')),plan_name text not null,
 starts_on date not null,expires_on date,created_at timestamptz not null default now(),
 check(expires_on is null or expires_on>starts_on)
);
create index wcb_plan_sales_client_idx on public.wcb_plan_sales(client_id,plan_id);
create table public.wcb_plan_credits (
 sale_id uuid not null references public.wcb_plan_sales(id),service_id uuid not null,service_name text not null,
 total integer not null check(total between 1 and 1000),remaining integer not null check(remaining between 0 and total),
 primary key(sale_id,service_id)
);
create table public.wcb_plan_redemptions (
 command_item_id uuid primary key references public.wcb_command_items(id),sale_id uuid not null,service_id uuid not null,
 quantity integer not null check(quantity between 1 and 1000),
 foreign key(sale_id,service_id) references public.wcb_plan_credits(sale_id,service_id)
);
create table public.wcb_loyalty_entries (
 id uuid primary key default gen_random_uuid(),client_id uuid not null,
 source_snapshot_id bigint unique,kind text not null check(kind in ('import','earn','redeem','adjust')),
 delta bigint not null check(delta between -1000000000 and 1000000000),
 note text not null check(length(btrim(note)) between 1 and 300),actor uuid,created_at timestamptz not null default now(),
 check((kind='import' and source_snapshot_id is not null and delta>=0) or (kind<>'import' and source_snapshot_id is null and actor is not null and delta<>0)),
 check((kind<>'earn' or delta>0) and (kind<>'redeem' or delta<0))
);
create index wcb_loyalty_client_idx on public.wcb_loyalty_entries(client_id,created_at);
do $$ declare t text; begin
 foreach t in array array['wcb_plans','wcb_plan_item_snapshots','wcb_plan_sales','wcb_plan_credits','wcb_plan_redemptions','wcb_loyalty_entries'] loop
 execute format('alter table public.%I enable row level security',t);
 execute format('revoke all on public.%I from public,anon,authenticated',t);
 execute format('grant select on public.%I to authenticated',t);
 execute format('create policy wcb_admin_read on public.%I for select to authenticated using(public.wcb_is_admin())',t);
 end loop;
end $$;
alter table public.wcb_command_items drop constraint wcb_command_items_kind_check;
alter table public.wcb_command_items add constraint wcb_command_items_kind_check check(kind in ('service','product','package','subscription'));

-- Drafts: availability is not evidence of current contract status or validity.
-- Build service configuration only from unambiguous matches in the snapshot.
insert into public.wcb_plans(source_snapshot_id,name,kind,price_cents,commission_pct,services,active)
select s.id,btrim(s.payload->>'name'),'package',
 round(replace(regexp_replace(s.payload->>'price','[^0-9,]','','g'),',','.')::numeric*100)::bigint,
 replace((regexp_match(s.payload->>'commission','([0-9]+[.,]?[0-9]*)%'))[1],',','.')::numeric,
 coalesce((select jsonb_agg(jsonb_build_object('service_id',c.id,'service_name',c.name,'quantity',(i->>2)::integer))
 from jsonb_array_elements(case when jsonb_typeof(s.payload->'items')='array' then s.payload->'items' else '[]'::jsonb end) i
 join public.services c on c.active and regexp_replace(lower(btrim(c.name)),'[^[:alnum:]]','','g')=regexp_replace(lower(btrim(i->>1)),'[^[:alnum:]]','','g')
 where coalesce(i->>2,'')~'^[1-9][0-9]{0,2}$' and (select count(*) from public.services q where q.active and regexp_replace(lower(btrim(q.name)),'[^[:alnum:]]','','g')=regexp_replace(lower(btrim(i->>1)),'[^[:alnum:]]','','g'))=1),'[]'::jsonb),
 false
from wcb_migration_private.appbarber_snapshot s where s.dataset='packages'
and s.payload->>'price' ~ '^R\$ [0-9]+(\.[0-9]{3})*,[0-9]{2}$'
and s.payload->>'commission' ~ '^Sim: [0-9]{1,3}([.,][0-9]{1,4})?%$'
on conflict(source_snapshot_id) do nothing;
-- Only valid, uniquely mapped clients. Entries are an opening points balance,
-- not sales, cash, an inferred rewards policy or automatic accrual.
insert into public.wcb_loyalty_entries(client_id,source_snapshot_id,kind,delta,note)
select m.client_id,s.id,'import',(s.payload->>'points')::bigint,'Saldo de pontos importado do AppBarber'
from wcb_migration_private.appbarber_snapshot s join wcb_migration_private.client_import_map m on m.snapshot_id=s.id
where s.dataset='clients' and m.outcome='inserted' and s.payload->>'points' ~ '^[0-9]{1,9}$'
on conflict(source_snapshot_id) do nothing;

create or replace function public.wcb_save_plan(p_id uuid,p_name text,p_kind text,p_price_cents bigint,p_commission_pct numeric,p_valid_days integer,p_active boolean,p_services jsonb)
returns uuid language plpgsql security definer set search_path='' as $$
declare x jsonb; svc record; item_id uuid; qty integer; clean jsonb:='[]'; seen uuid[]:='{}';
begin
 if not public.wcb_is_admin() then raise exception 'sem_permissao';end if;
 if p_id is null or length(btrim(coalesce(p_name,''))) not between 1 and 200 or p_kind is null or p_kind not in ('package','subscription') or p_price_cents is null or p_price_cents not between 1 and 1000000000 or p_commission_pct is null or p_commission_pct not between 0 and 100 or p_active is null or (p_valid_days is not null and p_valid_days not between 0 and 3660) or jsonb_typeof(p_services) is distinct from 'array' or jsonb_array_length(p_services)>100 then raise exception 'dados_invalidos';end if;
 if p_active and (p_valid_days is null or jsonb_array_length(p_services)=0 or (p_kind='subscription' and p_valid_days=0)) then raise exception 'plano_incompleto';end if;
 for x in select value from jsonb_array_elements(p_services) loop
  if jsonb_typeof(x) is distinct from 'object' or coalesce(x->>'service_id','') !~ '^[a-fA-F0-9]{8}-[a-fA-F0-9]{4}-[a-fA-F0-9]{4}-[a-fA-F0-9]{4}-[a-fA-F0-9]{12}$' or coalesce(x->>'quantity','') !~ '^[1-9][0-9]{0,3}$' then raise exception 'dados_invalidos';end if;
  item_id:=(x->>'service_id')::uuid;qty:=(x->>'quantity')::integer;
  if qty>1000 or item_id=any(seen) then raise exception 'dados_invalidos';end if;
  select id,name,active into svc from public.services where id=item_id;
  if not found or (p_active and not svc.active) then raise exception 'servico_invalido';end if;
  seen:=array_append(seen,item_id);clean:=clean||jsonb_build_array(jsonb_build_object('service_id',item_id,'service_name',svc.name,'quantity',qty));
 end loop;
 insert into public.wcb_plans(id,name,kind,price_cents,commission_pct,valid_days,services,active)
 values(p_id,btrim(p_name),p_kind,p_price_cents,p_commission_pct,p_valid_days,clean,p_active)
 on conflict(id) do update set name=excluded.name,kind=excluded.kind,price_cents=excluded.price_cents,commission_pct=excluded.commission_pct,valid_days=excluded.valid_days,services=excluded.services,active=excluded.active,updated_at=now();
 return p_id;
end $$;

create or replace function public.wcb_add_plan_sale(p_id uuid,p_command uuid,p_plan uuid,p_barber uuid,p_discount_cents bigint default 0)
returns uuid language plpgsql security definer set search_path='' as $$
declare c record;p record;
begin
 if not public.wcb_is_admin() then raise exception 'sem_permissao';end if;
 select * into c from public.wcb_commands where id=p_command for update;
 if not found then raise exception 'comanda_invalida';end if;
 if exists(select 1 from public.wcb_command_items where id=p_id and command_id=p_command) then return p_id;end if;
 if c.status<>'open' then raise exception 'comanda_nao_aberta';end if;
 if c.client_id is null then raise exception 'plano_precisa_cliente';end if;
 select * into p from public.wcb_plans where id=p_plan and active for share;
 if not found then raise exception 'plano_incompleto';end if;
 if p_id is null or p_discount_cents is null or p_discount_cents<0 or p_discount_cents>=p.price_cents or not exists(select 1 from public.barbers where id=p_barber and active) then raise exception 'dados_invalidos';end if;
 insert into public.wcb_command_items(id,command_id,kind,item_id,label,barber_id,quantity,unit_price_cents,discount_cents,commission_mode,commission_pct,commission_source,created_by)
 values(p_id,p_command,p.kind,p_plan,p.name,p_barber,1,p.price_cents,p_discount_cents,'pct',p.commission_pct,'plan_default',auth.uid());
 insert into public.wcb_plan_item_snapshots(command_item_id,plan_id,kind,plan_name,valid_days,services) values(p_id,p_plan,p.kind,p.name,p.valid_days,p.services);
 return p_id;
end $$;
create or replace function public.wcb_available_plan_credits(p_client uuid)
returns table(sale_id uuid,service_id uuid,service_name text,plan_name text,remaining integer,expires_on date)
language plpgsql stable security definer set search_path='' as $$
begin
 if not public.wcb_is_admin() then raise exception 'sem_permissao';end if;
 return query select s.id,c.service_id,c.service_name,s.plan_name,c.remaining,s.expires_on
 from public.wcb_plan_sales s join public.wcb_plan_credits c on c.sale_id=s.id
 where s.client_id=p_client and c.remaining>0 and s.starts_on<=(now() at time zone 'America/Sao_Paulo')::date
 and (s.expires_on is null or s.expires_on>(now() at time zone 'America/Sao_Paulo')::date) order by s.expires_on nulls last,s.created_at,c.service_name;
end $$;
create or replace function public.wcb_add_plan_use(p_id uuid,p_command uuid,p_sale uuid,p_service uuid,p_barber uuid,p_quantity integer)
returns uuid language plpgsql security definer set search_path='' as $$
declare c record; cr record; pending integer;
begin
 if not public.wcb_is_admin() then raise exception 'sem_permissao';end if;
 select * into c from public.wcb_commands where id=p_command for update;
 if not found then raise exception 'comanda_invalida';end if;
 if exists(select 1 from public.wcb_command_items where id=p_id and command_id=p_command) then return p_id;end if;
 if c.status<>'open' then raise exception 'comanda_nao_aberta';end if;
 if p_id is null or p_quantity is null or p_quantity not between 1 and 1000 or not exists(select 1 from public.barbers where id=p_barber and active) then raise exception 'dados_invalidos';end if;
 select * into cr from public.wcb_available_plan_credits(c.client_id) where sale_id=p_sale and service_id=p_service;
 if not found then raise exception 'credito_indisponivel';end if;
 select coalesce(sum(r.quantity),0) into pending from public.wcb_plan_redemptions r join public.wcb_command_items i on i.id=r.command_item_id where i.command_id=p_command and not i.voided and r.sale_id=p_sale and r.service_id=p_service;
 if cr.remaining<p_quantity+pending then raise exception 'credito_indisponivel';end if;
 insert into public.wcb_command_items(id,command_id,kind,item_id,label,barber_id,quantity,unit_price_cents,discount_cents,commission_mode,commission_pct,commission_source,created_by)
 values(p_id,p_command,'service',p_service,cr.service_name||' · '||cr.plan_name||' (crédito)',p_barber,p_quantity,0,0,'pct',0,'plan_credit',auth.uid());
 insert into public.wcb_plan_redemptions(command_item_id,sale_id,service_id,quantity) values(p_id,p_sale,p_service,p_quantity);
 return p_id;
end $$;

-- Closing a command remains one transaction: plan sale, credit consumption,
-- payments/stock/commission either all succeed or all roll back. One client lock
-- serializes renewals and credit use, including different open commands.
create or replace function public.wcb_finalize_plan_items()
returns trigger language plpgsql security definer set search_path='' as $$
declare a record; x jsonb; d date:=(now() at time zone 'America/Sao_Paulo')::date;
begin
 if old.status<>'open' or new.status<>'closed' then return new;end if;
 if not exists(select 1 from public.wcb_command_items i where i.command_id=new.id and not i.voided and (i.kind in ('package','subscription') or i.commission_source='plan_credit')) then return new;end if;
 if new.client_id is null then raise exception 'plano_precisa_cliente';end if;
 perform 1 from public.clients where id=new.client_id for update;
 if not found then raise exception 'plano_precisa_cliente';end if;
 for a in select r.*,i.id as item_id from public.wcb_plan_item_snapshots r join public.wcb_command_items i on i.id=r.command_item_id where i.command_id=new.id and not i.voided order by i.id loop
  if a.kind='subscription' and exists(select 1 from public.wcb_plan_sales s where s.client_id=new.client_id and s.plan_id=a.plan_id and s.expires_on>d) then raise exception 'assinatura_ativa';end if;
  insert into public.wcb_plan_sales(id,plan_id,client_id,kind,plan_name,starts_on,expires_on)
  values(a.item_id,a.plan_id,new.client_id,a.kind,a.plan_name,d,case when a.valid_days=0 then null else d+a.valid_days end);
  for x in select value from jsonb_array_elements(a.services) loop
   insert into public.wcb_plan_credits(sale_id,service_id,service_name,total,remaining) values(a.item_id,(x->>'service_id')::uuid,x->>'service_name',(x->>'quantity')::integer,(x->>'quantity')::integer);
  end loop;
 end loop;
 for a in select r.sale_id,r.service_id,sum(r.quantity)::integer as quantity from public.wcb_plan_redemptions r join public.wcb_command_items i on i.id=r.command_item_id where i.command_id=new.id and not i.voided group by r.sale_id,r.service_id order by r.sale_id,r.service_id loop
  update public.wcb_plan_credits c set remaining=c.remaining-a.quantity from public.wcb_plan_sales s where c.sale_id=a.sale_id and c.service_id=a.service_id and s.id=c.sale_id and s.client_id=new.client_id and s.starts_on<=d and (s.expires_on is null or s.expires_on>d) and c.remaining>=a.quantity;
  if not found then raise exception 'credito_indisponivel';end if;
 end loop;
 return new;
end $$;
revoke all on function public.wcb_finalize_plan_items() from public,anon,authenticated;
create trigger wcb_finalize_plan_items_trigger after update of status on public.wcb_commands for each row execute function public.wcb_finalize_plan_items();

create or replace function public.wcb_loyalty_balances()
returns table(client_id uuid,name text,balance bigint,imported bigint)
language plpgsql stable security definer set search_path='' as $$
begin
 if not public.wcb_is_admin() then raise exception 'sem_permissao';end if;
 return query select c.id,c.name,coalesce(sum(e.delta),0)::bigint,coalesce(sum(e.delta) filter(where e.kind='import'),0)::bigint
 from public.clients c left join public.wcb_loyalty_entries e on e.client_id=c.id group by c.id,c.name order by c.name,c.id;
end $$;
create or replace function public.wcb_loyalty_move(p_id uuid,p_client uuid,p_kind text,p_delta bigint,p_note text)
returns bigint language plpgsql security definer set search_path='' as $$
declare b bigint;
begin
 if not public.wcb_is_admin() then raise exception 'sem_permissao';end if;
 if p_id is null or p_client is null or p_kind is null or p_kind not in ('earn','redeem','adjust') or p_delta is null or p_delta=0 or abs(p_delta)>1000000000 or (p_kind='earn' and p_delta<0) or (p_kind='redeem' and p_delta>0) or length(btrim(coalesce(p_note,''))) not between 1 and 300 then raise exception 'dados_invalidos';end if;
 perform 1 from public.clients where id=p_client for update;
 if not found then raise exception 'dados_invalidos';end if;
 select coalesce(sum(delta),0) into b from public.wcb_loyalty_entries where client_id=p_client;
 if exists(select 1 from public.wcb_loyalty_entries where id=p_id and client_id=p_client) then return b;end if;
 if b+p_delta<0 then raise exception 'pontos_insuficientes';end if;
 insert into public.wcb_loyalty_entries(id,client_id,kind,delta,note,actor) values(p_id,p_client,p_kind,p_delta,btrim(p_note),auth.uid());
 return b+p_delta;
end $$;
do $$ declare f text;begin
 foreach f in array array['wcb_save_plan(uuid,text,text,bigint,numeric,integer,boolean,jsonb)','wcb_add_plan_sale(uuid,uuid,uuid,uuid,bigint)','wcb_available_plan_credits(uuid)','wcb_add_plan_use(uuid,uuid,uuid,uuid,uuid,integer)','wcb_loyalty_balances()','wcb_loyalty_move(uuid,uuid,text,bigint,text)'] loop
 execute 'revoke all on function public.'||f||' from public,anon,authenticated';
 execute 'grant execute on function public.'||f||' to authenticated';
 end loop;
end $$;
notify pgrst,'reload schema';
commit;
