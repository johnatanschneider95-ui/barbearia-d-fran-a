-- New PDV and cash accounting. No change to existing appointments/payments.
-- Install only after the previous two migrations and homologation. No actual
-- transfer, charge, or payment gateway is performed by these functions.
begin;
create table public.wcb_cash_sessions (
 id uuid primary key, status text not null default 'open' check(status in ('open','closed')),
 opening_cents bigint not null check(opening_cents>=0), opened_at timestamptz not null default now(), opened_by uuid not null,
 closed_at timestamptz, closed_by uuid, expected_cents bigint, counted_cents bigint check(counted_cents>=0),
 check((status='open' and closed_at is null and counted_cents is null) or (status='closed' and closed_at is not null and counted_cents is not null and expected_cents is not null))
);
alter table public.wcb_cash_sessions enable row level security;
create unique index wcb_one_open_cash on public.wcb_cash_sessions ((status)) where status='open';
create table public.wcb_commands (
 id uuid primary key, number bigint generated always as identity unique,
 client_id uuid, barber_id uuid not null, appointment_id uuid,
 status text not null default 'open' check(status in ('open','closed','cancelled')),
 opened_at timestamptz not null default now(), opened_by uuid not null,
 closed_at timestamptz, closed_by uuid, cash_id uuid references public.wcb_cash_sessions(id),
 final_total_cents bigint check(final_total_cents>=0), cancel_reason text,
 check((status='closed' and cash_id is not null and final_total_cents is not null and closed_at is not null) or
 (status='cancelled' and closed_at is not null and nullif(btrim(cancel_reason),'') is not null) or status='open')
);
alter table public.wcb_commands enable row level security;
create unique index wcb_command_active_appointment on public.wcb_commands(appointment_id) where appointment_id is not null and status<>'cancelled';
create table public.wcb_command_items (
 id uuid primary key, command_id uuid not null references public.wcb_commands(id), kind text not null check(kind in ('service','product')),
 item_id uuid not null, label text not null, barber_id uuid not null,
 quantity integer not null check(quantity between 1 and 1000), unit_price_cents bigint not null check(unit_price_cents between 0 and 1000000000),
 discount_cents bigint not null default 0 check(discount_cents>=0 and discount_cents<=quantity*unit_price_cents),
 commission_mode text check(commission_mode in ('pct','fixed')), commission_pct numeric(7,4) check(commission_pct between 0 and 100),
 commission_fixed_cents bigint check(commission_fixed_cents>=0), commission_source text,
 voided boolean not null default false, void_reason text, created_at timestamptz not null default now(), created_by uuid not null,
 check((commission_mode is null and commission_pct is null and commission_fixed_cents is null) or
 (commission_mode='pct' and commission_pct is not null and commission_fixed_cents is null) or
 (commission_mode='fixed' and commission_pct is null and commission_fixed_cents is not null))
);
alter table public.wcb_command_items enable row level security;
create index wcb_command_items_command on public.wcb_command_items(command_id);
create table public.wcb_command_payments (
 id uuid primary key default gen_random_uuid(), command_id uuid not null references public.wcb_commands(id), cash_id uuid not null references public.wcb_cash_sessions(id),
 method text not null check(method in ('cash','pix','credit_card','debit_card','transfer','other')),
 amount_cents bigint not null check(amount_cents>0), created_at timestamptz not null default now(), actor uuid not null
);
alter table public.wcb_command_payments enable row level security;
create index wcb_payments_cash on public.wcb_command_payments(cash_id);
create table public.wcb_cash_entries (
 id uuid primary key,cash_id uuid not null references public.wcb_cash_sessions(id), direction text not null check(direction in ('in','out')),
 amount_cents bigint not null check(amount_cents>0), note text not null check(length(btrim(note)) between 1 and 300), actor uuid not null, created_at timestamptz not null default now()
);
alter table public.wcb_cash_entries enable row level security;
create index wcb_cash_entries_cash on public.wcb_cash_entries(cash_id);
create table public.wcb_commission_payouts (
 id uuid primary key, barber_id uuid not null, total_cents bigint not null check(total_cents>=0), note text not null check(length(btrim(note)) between 1 and 300),
 actor uuid not null, recorded_at timestamptz not null default now()
);
alter table public.wcb_commission_payouts enable row level security;
create table public.wcb_commission_events (
 id uuid primary key default gen_random_uuid(), command_id uuid not null references public.wcb_commands(id), item_id uuid not null unique references public.wcb_command_items(id), barber_id uuid not null,
 base_cents bigint not null check(base_cents>=0), amount_cents bigint check(amount_cents>=0), source text,
 status text not null check(status in ('pending','unconfigured','paid')),
 payout_id uuid references public.wcb_commission_payouts(id), earned_at timestamptz not null default now(),
 check((status='unconfigured' and amount_cents is null and payout_id is null) or (status='pending' and amount_cents is not null and payout_id is null) or (status='paid' and amount_cents is not null and payout_id is not null))
);
alter table public.wcb_commission_events enable row level security;
create index wcb_commission_events_barber on public.wcb_commission_events(barber_id,status,earned_at);
-- No direct DML from API roles. All writes go through authenticated admin RPCs.
do $$ declare t text; begin
 foreach t in array array['wcb_cash_sessions','wcb_commands','wcb_command_items','wcb_command_payments','wcb_cash_entries','wcb_commission_events','wcb_commission_payouts'] loop
 execute format('alter table public.%I enable row level security',t);
 execute format('revoke all on public.%I from public, anon, authenticated',t);
 execute format('grant select on public.%I to authenticated',t);
 execute format('create policy wcb_admin_read on public.%I for select to authenticated using(public.wcb_is_admin())',t);
 end loop;
end $$;

create or replace function public.wcb_open_cash(p_id uuid,p_opening_cents bigint)
returns uuid language plpgsql security definer set search_path='' as $$
begin
 if not public.wcb_is_admin() then raise exception 'sem_permissao'; end if;
 if p_id is null or p_opening_cents is null or p_opening_cents<0 then raise exception 'dados_invalidos'; end if;
 perform pg_advisory_xact_lock(76417902);
 if exists(select 1 from public.wcb_cash_sessions where id=p_id) then return p_id; end if;
 if exists(select 1 from public.wcb_cash_sessions where status='open') then raise exception 'caixa_ja_aberto'; end if;
 insert into public.wcb_cash_sessions(id,opening_cents,opened_by) values(p_id,p_opening_cents,auth.uid()); return p_id;
end $$;

create or replace function public.wcb_open_command(p_id uuid,p_client_id uuid,p_barber_id uuid,p_appointment_id uuid default null)
returns uuid language plpgsql security definer set search_path='' as $$
declare a record;
begin
 if not public.wcb_is_admin() then raise exception 'sem_permissao'; end if;
 if p_id is null or p_barber_id is null or not exists(select 1 from public.barbers where id=p_barber_id and active) then raise exception 'dados_invalidos'; end if;
 if p_client_id is not null and not exists(select 1 from public.clients where id=p_client_id) then raise exception 'dados_invalidos'; end if;
 if p_appointment_id is not null then
 select client_id,barber_id into a from public.appointments where id=p_appointment_id;
 if not found or a.client_id is distinct from p_client_id or a.barber_id is distinct from p_barber_id then raise exception 'agendamento_invalido'; end if;
 end if;
 insert into public.wcb_commands(id,client_id,barber_id,appointment_id,opened_by)
 values(p_id,p_client_id,p_barber_id,p_appointment_id,auth.uid()) on conflict(id) do nothing; return p_id;
end $$;

create or replace function public.wcb_add_command_item(p_id uuid,p_command uuid,p_kind text,p_item uuid,p_barber uuid,p_quantity integer,p_discount_cents bigint default 0)
returns uuid language plpgsql security definer set search_path='' as $$
declare c record; x record; r record; nm text; price bigint; prod_pct numeric; m text; pp numeric; fc bigint; src text;
begin
 if not public.wcb_is_admin() then raise exception 'sem_permissao'; end if;
 if p_id is null or p_item is null or p_kind is null or p_kind not in ('service','product') or p_quantity is null or p_quantity not between 1 and 1000 or p_discount_cents is null or p_discount_cents<0 then raise exception 'dados_invalidos'; end if;
 select * into c from public.wcb_commands where id=p_command for update;
 if not found then raise exception 'comanda_invalida'; end if;
 if exists(select 1 from public.wcb_command_items where id=p_id and command_id=p_command) then return p_id; end if;
 if c.status<>'open' then raise exception 'comanda_nao_aberta'; end if;
 if p_barber is null or not exists(select 1 from public.barbers where id=p_barber and active) then raise exception 'dados_invalidos'; end if;
 if p_kind='service' then
 select name,price,price_on_request,price_from into x from public.services where id=p_item and active;
 if not found or x.price is null or x.price<0 or coalesce(x.price_on_request,false) or coalesce(x.price_from,false) then raise exception 'preco_a_confirmar'; end if;
 nm:=x.name;price:=round(x.price*100)::bigint;
 else
 select name,price_cents,commission_pct,on_hand,kind into x from public.wcb_products where id=p_item and active;
 if not found or x.kind<>'sale' then raise exception 'produto_invalido'; end if;
 if x.on_hand is null then raise exception 'estoque_requer_contagem'; end if;
 if x.on_hand<p_quantity then raise exception 'estoque_insuficiente'; end if;
 nm:=x.name;price:=x.price_cents;prod_pct:=x.commission_pct;
 end if;
 if price>1000000000 or p_discount_cents>price*p_quantity then raise exception 'dados_invalidos'; end if;
 -- Explicit item rules override general rules. Within each scope, professional
 -- overrides global; the most recent effective rule wins. Item snapshot is kept.
 select mode,percentage,fixed_cents,id into r from public.wcb_commission_rules
 where active and effective_from<=(now() at time zone 'America/Sao_Paulo')::date
 and (barber_ref=p_barber::text or barber_ref is null)
 and ((scope=p_kind and item_ref=p_item::text) or scope='general')
 order by (scope=p_kind) desc, (barber_ref is not null) desc, effective_from desc, id limit 1;
 if found then m:=r.mode;pp:=r.percentage;fc:=r.fixed_cents;src:='rule:'||r.id::text;
 elsif p_kind='product' and prod_pct is not null then m:='pct';pp:=prod_pct;src:='product_default';
 elsif p_kind='service' then
 select pct into pp from public.barber_commission where barber_id=p_barber;
 if found and pp between 0 and 100 then m:='pct';src:='legacy_barber_default'; else pp:=null; end if;
 end if;
 insert into public.wcb_command_items(id,command_id,kind,item_id,label,barber_id,quantity,unit_price_cents,discount_cents,commission_mode,commission_pct,commission_fixed_cents,commission_source,created_by)
 values(p_id,p_command,p_kind,p_item,nm,p_barber,p_quantity,price,p_discount_cents,m,pp,fc,src,auth.uid()); return p_id;
end $$;

create or replace function public.wcb_void_command_item(p_command uuid,p_item uuid,p_reason text)
returns void language plpgsql security definer set search_path='' as $$
declare c record;
begin
 if not public.wcb_is_admin() then raise exception 'sem_permissao'; end if;
 if nullif(btrim(p_reason),'') is null or length(p_reason)>300 then raise exception 'dados_invalidos'; end if;
 select status into c from public.wcb_commands where id=p_command for update;
 if not found or c.status<>'open' then raise exception 'comanda_nao_aberta'; end if;
 update public.wcb_command_items set voided=true,void_reason=btrim(p_reason) where id=p_item and command_id=p_command and not voided;
end $$;
create or replace function public.wcb_cancel_command(p_command uuid,p_reason text)
returns void language plpgsql security definer set search_path='' as $$
declare c record;
begin
 if not public.wcb_is_admin() then raise exception 'sem_permissao'; end if;
 if nullif(btrim(p_reason),'') is null or length(p_reason)>300 then raise exception 'dados_invalidos'; end if;
 select status into c from public.wcb_commands where id=p_command for update;
 if not found then raise exception 'comanda_invalida'; end if;
 if c.status='cancelled' then return; end if;
 if c.status<>'open' then raise exception 'comanda_nao_aberta'; end if;
 update public.wcb_commands set status='cancelled',cancel_reason=btrim(p_reason),closed_at=now(),closed_by=auth.uid() where id=p_command;
end $$;

create or replace function public.wcb_close_command(p_command uuid,p_cash uuid,p_payments jsonb)
returns bigint language plpgsql security definer set search_path='' as $$
declare c record; cash record; x record; prod record; total bigint; paid bigint; units bigint; total_items bigint;
begin
 if not public.wcb_is_admin() then raise exception 'sem_permissao'; end if;
 select * into c from public.wcb_commands where id=p_command for update;
 if not found then raise exception 'comanda_invalida'; end if;
 if c.status='closed' then return c.final_total_cents; end if;
 if c.status<>'open' then raise exception 'comanda_nao_aberta'; end if;
 select * into cash from public.wcb_cash_sessions where id=p_cash for update;
 if not found or cash.status<>'open' then raise exception 'caixa_fechado'; end if;
 select count(*),coalesce(sum(quantity*unit_price_cents-discount_cents),0) into total_items,total from public.wcb_command_items where command_id=p_command and not voided;
 if total_items=0 then raise exception 'comanda_vazia'; end if;
 if jsonb_typeof(p_payments) is distinct from 'array' or jsonb_array_length(p_payments)>12 then raise exception 'pagamentos_invalidos'; end if;
 if exists(select 1 from jsonb_array_elements(p_payments) e where jsonb_typeof(e) is distinct from 'object'
 or coalesce(e->>'method','') not in ('cash','pix','credit_card','debit_card','transfer','other')
 or coalesce(e->>'amount_cents','') !~ '^[1-9][0-9]{0,12}$') then raise exception 'pagamentos_invalidos'; end if;
 select coalesce(sum((e->>'amount_cents')::bigint),0) into paid from jsonb_array_elements(p_payments) e;
 if paid<>total then raise exception 'pagamento_divergente'; end if;
 -- Lock every affected product in stable order; decrement only at finalization.
 for x in select item_id,sum(quantity)::bigint as qty from public.wcb_command_items where command_id=p_command and not voided and kind='product' group by item_id order by item_id loop
 select * into prod from public.wcb_products where id=x.item_id for update;
 if not found or not prod.active or prod.kind<>'sale' then raise exception 'produto_invalido'; end if;
 if prod.on_hand is null then raise exception 'estoque_requer_contagem'; end if;
 if prod.on_hand<x.qty then raise exception 'estoque_insuficiente'; end if;
 units:=prod.on_hand-x.qty;
 insert into public.wcb_stock_movements(request_id,product_id,kind,quantity,previous_stock,resulting_stock,note,actor)
 values(gen_random_uuid(),prod.id,'out',x.qty,prod.on_hand,units,'Venda na comanda #'||c.number,auth.uid());
 update public.wcb_products set on_hand=units where id=prod.id;
 end loop;
 insert into public.wcb_command_payments(command_id,cash_id,method,amount_cents,actor)
 select p_command,p_cash,e->>'method',(e->>'amount_cents')::bigint,auth.uid() from jsonb_array_elements(p_payments) e;
 insert into public.wcb_commission_events(command_id,item_id,barber_id,base_cents,amount_cents,source,status)
 select p_command,id,barber_id,quantity*unit_price_cents-discount_cents,
 case when commission_mode='pct' then round((quantity*unit_price_cents-discount_cents)*commission_pct/100)::bigint
 when commission_mode='fixed' then quantity*commission_fixed_cents else null end,commission_source,
 case when commission_mode is null then 'unconfigured' else 'pending' end from public.wcb_command_items where command_id=p_command and not voided;
 update public.wcb_commands set status='closed',closed_at=now(),closed_by=auth.uid(),cash_id=p_cash,final_total_cents=total where id=p_command;
 return total;
end $$;

create or replace function public.wcb_record_cash_entry(p_id uuid,p_cash uuid,p_direction text,p_amount_cents bigint,p_note text)
returns uuid language plpgsql security definer set search_path='' as $$
declare c record;
begin
 if not public.wcb_is_admin() then raise exception 'sem_permissao'; end if;
 if p_id is null or coalesce(p_direction,'') not in ('in','out') or p_amount_cents is null or p_amount_cents<=0 or nullif(btrim(p_note),'') is null or length(p_note)>300 then raise exception 'dados_invalidos'; end if;
 select status into c from public.wcb_cash_sessions where id=p_cash for update;
 if not found then raise exception 'caixa_fechado'; end if;
 if exists(select 1 from public.wcb_cash_entries where id=p_id and cash_id=p_cash) then return p_id; end if;
 if c.status<>'open' then raise exception 'caixa_fechado'; end if;
 insert into public.wcb_cash_entries(id,cash_id,direction,amount_cents,note,actor) values(p_id,p_cash,p_direction,p_amount_cents,btrim(p_note),auth.uid()); return p_id;
end $$;

create or replace function public.wcb_cash_summary(p_cash uuid)
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare c record; sales bigint; cash_sales bigint; ins bigint; outs bigint; methods jsonb;
begin
 if not public.wcb_is_admin() then raise exception 'sem_permissao'; end if;
 select * into c from public.wcb_cash_sessions where id=p_cash;
 if not found then raise exception 'caixa_fechado'; end if;
 select coalesce(sum(amount_cents),0),coalesce(sum(amount_cents) filter(where method='cash'),0) into sales,cash_sales from public.wcb_command_payments where cash_id=p_cash;
 select coalesce(sum(amount_cents) filter(where direction='in'),0),coalesce(sum(amount_cents) filter(where direction='out'),0) into ins,outs from public.wcb_cash_entries where cash_id=p_cash;
 select coalesce(jsonb_object_agg(method,total),'{}'::jsonb) into methods from (select method,sum(amount_cents) total from public.wcb_command_payments where cash_id=p_cash group by method) q;
 return jsonb_build_object('opening_cents',c.opening_cents,'sales_cents',sales,'cash_sales_cents',cash_sales,'in_cents',ins,'out_cents',outs,'expected_cents',coalesce(c.expected_cents,c.opening_cents+cash_sales+ins-outs),'counted_cents',c.counted_cents,'methods',methods);
end $$;
create or replace function public.wcb_close_cash(p_cash uuid,p_counted_cents bigint)
returns bigint language plpgsql security definer set search_path='' as $$
declare c record; expected bigint;
begin
 if not public.wcb_is_admin() then raise exception 'sem_permissao'; end if;
 if p_counted_cents is null or p_counted_cents<0 then raise exception 'dados_invalidos'; end if;
 select * into c from public.wcb_cash_sessions where id=p_cash for update;
 if not found then raise exception 'caixa_fechado'; end if;
 if c.status='closed' then return c.counted_cents-c.expected_cents; end if;
 expected:=(public.wcb_cash_summary(p_cash)->>'expected_cents')::bigint;
 update public.wcb_cash_sessions set status='closed',expected_cents=expected,counted_cents=p_counted_cents,closed_at=now(),closed_by=auth.uid() where id=p_cash;
 return p_counted_cents-expected;
end $$;

-- Record a settlement already performed externally; does not send money and
-- does not create a cash entry automatically. Explicitly selected events only.
create or replace function public.wcb_record_commission_payout(p_id uuid,p_barber uuid,p_events uuid[],p_note text)
returns bigint language plpgsql security definer set search_path='' as $$
declare e record; n integer; total bigint:=0; found_n integer:=0;
begin
 if not public.wcb_is_admin() then raise exception 'sem_permissao'; end if;
 n:=coalesce(cardinality(p_events),0);
 if p_id is null or p_barber is null or n not between 1 and 1000 or nullif(btrim(p_note),'') is null or length(p_note)>300 then raise exception 'dados_invalidos'; end if;
 perform pg_advisory_xact_lock(76417903);
 select total_cents into total from public.wcb_commission_payouts where id=p_id;
 if found then return total; end if;
 total:=0;
 for e in select * from public.wcb_commission_events where id=any(p_events) order by id for update loop
 if e.status<>'pending' or e.barber_id<>p_barber then raise exception 'comissao_invalida'; end if;
 total:=total+e.amount_cents; found_n:=found_n+1;
 end loop;
 if found_n<>n then raise exception 'comissao_invalida'; end if;
 insert into public.wcb_commission_payouts(id,barber_id,total_cents,note,actor) values(p_id,p_barber,total,btrim(p_note),auth.uid());
 update public.wcb_commission_events set status='paid',payout_id=p_id where id=any(p_events); return total;
end $$;

-- Explicit grants for only the audited endpoints.
do $$ declare f text; begin
 foreach f in array array['wcb_open_cash(uuid,bigint)','wcb_open_command(uuid,uuid,uuid,uuid)','wcb_add_command_item(uuid,uuid,text,uuid,uuid,integer,bigint)','wcb_void_command_item(uuid,uuid,text)','wcb_cancel_command(uuid,text)','wcb_close_command(uuid,uuid,jsonb)','wcb_record_cash_entry(uuid,uuid,text,bigint,text)','wcb_cash_summary(uuid)','wcb_close_cash(uuid,bigint)','wcb_record_commission_payout(uuid,uuid,uuid[],text)'] loop
 execute 'revoke all on function public.'||f||' from public, anon, authenticated';
 execute 'grant execute on function public.'||f||' to authenticated';
 end loop;
end $$;
commit;
