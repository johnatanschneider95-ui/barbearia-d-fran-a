-- Financial accounts, suppliers and professional directory. No historical finance
-- import, no external payment/transfer, no authentication provisioning.
begin;
create table public.wcb_fin_suppliers (
 id uuid primary key, name text not null check(length(btrim(name)) between 1 and 200),
 contact_name text check(length(contact_name)<=200),phone text check(length(phone)<=40),
 email text check(length(email)<=254),notes text check(length(notes)<=1000),
 active boolean not null default true,created_at timestamptz not null default now(),updated_at timestamptz not null default now()
);
create table public.wcb_fin_accounts (
 id uuid primary key,kind text not null check(kind in ('pay','receive')),
 description text not null check(length(btrim(description)) between 1 and 200),
 category text not null check(category in ('rent','utilities','inventory','supplies','taxes','marketing','payroll','maintenance','services','other_expense','other_receipt')),
 supplier_id uuid references public.wcb_fin_suppliers(id),client_id uuid,
 amount_cents bigint not null check(amount_cents between 1 and 1000000000000),
 issue_on date not null,due_on date not null,reference text check(length(reference)<=200),
 status text not null default 'open' check(status in ('open','cancelled')),cancel_reason text,
 created_at timestamptz not null default now(),created_by uuid not null,updated_at timestamptz not null default now(),
 check(due_on>=issue_on),
 check((kind='pay' and client_id is null and category<>'other_receipt') or (kind='receive' and supplier_id is null and category='other_receipt')),
 check((status='cancelled' and length(btrim(coalesce(cancel_reason,'')))>0) or status='open')
);
create index wcb_fin_accounts_due_idx on public.wcb_fin_accounts(due_on,kind,status);
create table public.wcb_fin_settlements (
 id uuid primary key,account_id uuid not null references public.wcb_fin_accounts(id),amount_cents bigint not null check(amount_cents between 1 and 1000000000000),
 method text not null check(method in ('cash','pix','credit_card','debit_card','transfer','other')),paid_on date not null,
 cash_entry_id uuid unique references public.wcb_cash_entries(id),note text check(length(note)<=300),
 actor uuid not null,created_at timestamptz not null default now(),
 check((method='cash')=(cash_entry_id is not null))
);
create index wcb_fin_settlements_account_idx on public.wcb_fin_settlements(account_id,paid_on);
create index wcb_fin_settlements_period_idx on public.wcb_fin_settlements(paid_on);
create table public.wcb_fin_reversals (
 id uuid primary key,settlement_id uuid not null unique references public.wcb_fin_settlements(id),
 reversed_on date not null,reason text not null check(length(btrim(reason)) between 1 and 300),
 cash_entry_id uuid unique references public.wcb_cash_entries(id),actor uuid not null,created_at timestamptz not null default now()
);
create index wcb_fin_reversals_period_idx on public.wcb_fin_reversals(reversed_on);
do $$ declare t text;begin
 foreach t in array array['wcb_fin_suppliers','wcb_fin_accounts','wcb_fin_settlements','wcb_fin_reversals'] loop
 execute format('alter table public.%I enable row level security',t);
 execute format('revoke all on public.%I from public,anon,authenticated',t);
 execute format('grant select on public.%I to authenticated',t);
 execute format('create policy wcb_admin_read on public.%I for select to authenticated using(public.wcb_is_admin())',t);
 end loop;
end $$;

create or replace function public.wcb_save_supplier(p_id uuid,p_name text,p_contact text,p_phone text,p_email text,p_notes text,p_active boolean)
returns uuid language plpgsql security definer set search_path='' as $$
begin
 if not public.wcb_is_admin() then raise exception 'sem_permissao';end if;
 if p_id is null or length(btrim(coalesce(p_name,''))) not between 1 and 200 or length(coalesce(p_contact,''))>200 or length(coalesce(p_phone,''))>40 or length(coalesce(p_email,''))>254 or length(coalesce(p_notes,''))>1000 or p_active is null then raise exception 'dados_invalidos';end if;
 insert into public.wcb_fin_suppliers(id,name,contact_name,phone,email,notes,active)
 values(p_id,btrim(p_name),nullif(btrim(p_contact),''),nullif(btrim(p_phone),''),nullif(btrim(p_email),''),nullif(btrim(p_notes),''),p_active)
 on conflict(id) do update set name=excluded.name,contact_name=excluded.contact_name,phone=excluded.phone,email=excluded.email,notes=excluded.notes,active=excluded.active,updated_at=now();
 return p_id;
end $$;

create or replace function public.wcb_save_fin_account(p_id uuid,p_kind text,p_description text,p_category text,p_supplier uuid,p_client uuid,p_amount_cents bigint,p_issue date,p_due date,p_reference text)
returns uuid language plpgsql security definer set search_path='' as $$
declare a record; d date:=(now() at time zone 'America/Sao_Paulo')::date;
begin
 if not public.wcb_is_admin() then raise exception 'sem_permissao';end if;
 if p_id is null or p_kind is null or p_kind not in ('pay','receive') or length(btrim(coalesce(p_description,''))) not between 1 and 200 or p_category is null or p_category not in ('rent','utilities','inventory','supplies','taxes','marketing','payroll','maintenance','services','other_expense','other_receipt') or p_amount_cents is null or p_amount_cents not between 1 and 1000000000000 or p_issue is null or p_due is null or p_issue>d or p_due<p_issue or length(coalesce(p_reference,''))>200 or (p_kind='pay' and (p_client is not null or p_category='other_receipt')) or (p_kind='receive' and (p_supplier is not null or p_category<>'other_receipt')) then raise exception 'dados_invalidos';end if;
 select * into a from public.wcb_fin_accounts where id=p_id for update;
 if found and (a.status<>'open' or exists(select 1 from public.wcb_fin_settlements where account_id=p_id)) then raise exception 'titulo_bloqueado';end if;
 if p_supplier is not null and not exists(select 1 from public.wcb_fin_suppliers where id=p_supplier and (active or (a.supplier_id is not null and id=a.supplier_id))) then raise exception 'fornecedor_invalido';end if;
 if p_client is not null and not exists(select 1 from public.clients where id=p_client) then raise exception 'dados_invalidos';end if;
 insert into public.wcb_fin_accounts(id,kind,description,category,supplier_id,client_id,amount_cents,issue_on,due_on,reference,created_by)
 values(p_id,p_kind,btrim(p_description),p_category,p_supplier,p_client,p_amount_cents,p_issue,p_due,nullif(btrim(p_reference),''),auth.uid())
 on conflict(id) do update set kind=excluded.kind,description=excluded.description,category=excluded.category,supplier_id=excluded.supplier_id,client_id=excluded.client_id,amount_cents=excluded.amount_cents,issue_on=excluded.issue_on,due_on=excluded.due_on,reference=excluded.reference,updated_at=now()
 where wcb_fin_accounts.status='open' and not exists(select 1 from public.wcb_fin_settlements where account_id=p_id);
 if not found then raise exception 'titulo_bloqueado';end if;
 return p_id;
end $$;

create or replace function public.wcb_fin_accounts_list()
returns table(id uuid,kind text,description text,category text,supplier_id uuid,client_id uuid,amount_cents bigint,issue_on date,due_on date,reference text,status text,paid_cents bigint,balance_cents bigint,settlement_count bigint)
language plpgsql stable security definer set search_path='' as $$
begin
 if not public.wcb_is_admin() then raise exception 'sem_permissao';end if;
 return query
 with paid as (select s.account_id,coalesce(sum(s.amount_cents) filter(where r.id is null),0)::bigint as total,count(*) as n from public.wcb_fin_settlements s left join public.wcb_fin_reversals r on r.settlement_id=s.id group by s.account_id)
 select a.id,a.kind,a.description,a.category,a.supplier_id,a.client_id,a.amount_cents,a.issue_on,a.due_on,a.reference,a.status,coalesce(p.total,0),case when a.status='cancelled' then 0 else a.amount_cents-coalesce(p.total,0) end,coalesce(p.n,0)
 from public.wcb_fin_accounts a left join paid p on p.account_id=a.id order by a.due_on,a.id;
end $$;
create or replace function public.wcb_fin_settle(p_id uuid,p_account uuid,p_amount_cents bigint,p_method text,p_paid_on date,p_cash uuid,p_note text)
returns uuid language plpgsql security definer set search_path='' as $$
declare a record;previous record; paid bigint;entry_id uuid; d date:=(now() at time zone 'America/Sao_Paulo')::date;
begin
 if not public.wcb_is_admin() then raise exception 'sem_permissao';end if;
 if p_id is null or p_account is null or p_amount_cents is null or p_amount_cents not between 1 and 1000000000000 or p_method is null or p_method not in ('cash','pix','credit_card','debit_card','transfer','other') or p_paid_on is null or p_paid_on>d or length(coalesce(p_note,''))>300 or ((p_method='cash')<>(p_cash is not null)) then raise exception 'dados_invalidos';end if;
 select * into a from public.wcb_fin_accounts where id=p_account for update;
 if not found then raise exception 'titulo_invalido';end if;
 select * into previous from public.wcb_fin_settlements where id=p_id;
 if found then if previous.account_id=p_account and previous.amount_cents=p_amount_cents and previous.method=p_method and previous.paid_on=p_paid_on then return p_id;else raise exception 'dados_invalidos';end if;end if;
 if a.status<>'open' or p_paid_on<a.issue_on then raise exception 'titulo_bloqueado';end if;
 select coalesce(sum(s.amount_cents),0) into paid from public.wcb_fin_settlements s left join public.wcb_fin_reversals r on r.settlement_id=s.id where s.account_id=p_account and r.id is null;
 if p_amount_cents>a.amount_cents-paid then raise exception 'valor_acima_saldo';end if;
 if p_method='cash' then
  if p_paid_on<>d then raise exception 'caixa_data_invalida';end if;
  entry_id:=gen_random_uuid();
  perform public.wcb_record_cash_entry(entry_id,p_cash,case when a.kind='pay' then 'out' else 'in' end,p_amount_cents,left('Financeiro: '||a.description,300));
 end if;
 insert into public.wcb_fin_settlements(id,account_id,amount_cents,method,paid_on,cash_entry_id,note,actor)
 values(p_id,p_account,p_amount_cents,p_method,p_paid_on,entry_id,nullif(btrim(p_note),''),auth.uid());
 return p_id;
end $$;
create or replace function public.wcb_fin_reverse(p_id uuid,p_settlement uuid,p_reason text,p_cash uuid)
returns uuid language plpgsql security definer set search_path='' as $$
declare s record;a record;prev uuid;entry_id uuid;d date:=(now() at time zone 'America/Sao_Paulo')::date;
begin
 if not public.wcb_is_admin() then raise exception 'sem_permissao';end if;
 if p_id is null or p_settlement is null or length(btrim(coalesce(p_reason,''))) not between 1 and 300 then raise exception 'dados_invalidos';end if;
 select * into s from public.wcb_fin_settlements where id=p_settlement;
 if not found then raise exception 'baixa_invalida';end if;
 select * into a from public.wcb_fin_accounts where id=s.account_id for update;
 select id into prev from public.wcb_fin_reversals where settlement_id=p_settlement;
 if found then if prev=p_id then return p_id;else raise exception 'baixa_estornada';end if;end if;
 if a.status<>'open' or ((s.method='cash')<>(p_cash is not null)) then raise exception 'dados_invalidos';end if;
 if s.method='cash' then
  entry_id:=gen_random_uuid();
  perform public.wcb_record_cash_entry(entry_id,p_cash,case when a.kind='pay' then 'in' else 'out' end,s.amount_cents,left('Estorno financeiro: '||a.description,300));
 end if;
 insert into public.wcb_fin_reversals(id,settlement_id,reversed_on,reason,cash_entry_id,actor)
 values(p_id,p_settlement,d,btrim(p_reason),entry_id,auth.uid());
 return p_id;
end $$;
create or replace function public.wcb_fin_cancel(p_account uuid,p_reason text)
returns void language plpgsql security definer set search_path='' as $$
declare a record;
begin
 if not public.wcb_is_admin() then raise exception 'sem_permissao';end if;
 if length(btrim(coalesce(p_reason,''))) not between 1 and 300 then raise exception 'dados_invalidos';end if;
 select * into a from public.wcb_fin_accounts where id=p_account for update;
 if not found then raise exception 'titulo_invalido';end if;
 if a.status='cancelled' then return;end if;
 if exists(select 1 from public.wcb_fin_settlements s where s.account_id=p_account and not exists(select 1 from public.wcb_fin_reversals r where r.settlement_id=s.id)) then raise exception 'titulo_com_baixa';end if;
 update public.wcb_fin_accounts set status='cancelled',cancel_reason=btrim(p_reason),updated_at=now() where id=p_account;
end $$;

-- Period statement: no AppBarber history, opening balances, cash float,
-- duplicated cash entries or unpaid commissions in the net flow.
create or replace function public.wcb_fin_report(p_year integer,p_month integer default null)
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare start_d date;end_d date;d date:=(now() at time zone 'America/Sao_Paulo')::date;result jsonb;
begin
 if not public.wcb_is_admin() then raise exception 'sem_permissao';end if;
 if p_year is null or p_year not between 2000 and 2100 or (p_month is not null and p_month not between 1 and 12) then raise exception 'dados_invalidos';end if;
 start_d:=make_date(p_year,coalesce(p_month,1),1);
 end_d:=(start_d+case when p_month is null then interval '1 year' else interval '1 month' end)::date;
 with movements as materialized (
  select a.kind,a.category,s.amount_cents as cents,s.paid_on as movement_on,s.method from public.wcb_fin_settlements s join public.wcb_fin_accounts a on a.id=s.account_id where s.paid_on>=start_d and s.paid_on<end_d
  union all
  select a.kind,a.category,-s.amount_cents,r.reversed_on,s.method from public.wcb_fin_reversals r join public.wcb_fin_settlements s on s.id=r.settlement_id join public.wcb_fin_accounts a on a.id=s.account_id where r.reversed_on>=start_d and r.reversed_on<end_d
 ), due as materialized (select * from public.wcb_fin_accounts_list() where status='open' and due_on>=start_d and due_on<end_d),
 totals as (
  select (select coalesce(sum(p.amount_cents),0) from public.wcb_command_payments p join public.wcb_commands c on c.id=p.command_id and c.status='closed' where (c.closed_at at time zone 'America/Sao_Paulo')::date>=start_d and (c.closed_at at time zone 'America/Sao_Paulo')::date<end_d) as sales,
  coalesce(sum(cents) filter(where kind='receive'),0) as receipts,coalesce(sum(cents) filter(where kind='pay'),0) as expenses,
  (select coalesce(sum(total_cents),0) from public.wcb_commission_payouts where (recorded_at at time zone 'America/Sao_Paulo')::date>=start_d and (recorded_at at time zone 'America/Sao_Paulo')::date<end_d) as payouts
  from movements
 )
 select jsonb_build_object('start',start_d,'end',end_d-1,'sales_cents',sales,'other_receipts_cents',receipts,'expenses_cents',expenses,'payouts_cents',payouts,'net_cents',sales+receipts-expenses-payouts,
 'pending_pay_cents',(select coalesce(sum(balance_cents),0) from due where kind='pay'),'pending_receive_cents',(select coalesce(sum(balance_cents),0) from due where kind='receive'),
 'overdue_pay_cents',(select coalesce(sum(balance_cents),0) from due where kind='pay' and due_on<d),'overdue_receive_cents',(select coalesce(sum(balance_cents),0) from due where kind='receive' and due_on<d),
 'categories',(select coalesce(jsonb_agg(to_jsonb(x) order by x.kind,x.category),'[]') from (select kind,category,sum(cents) as cents from movements group by kind,category) x))
 into result from totals;
 return result;
end $$;

-- Existing professional accounts remain linked. A new record is a non-public
-- inactive draft until account creation/linking is performed explicitly by
-- the owner through trusted authentication administration.
create or replace function public.wcb_professionals_list()
returns table(id uuid,name text,bio text,color text,active boolean,profile_linked boolean,commission_pct numeric)
language plpgsql stable security definer set search_path='' as $$
begin
 if not public.wcb_is_admin() then raise exception 'sem_permissao';end if;
 return query select b.id,b.name,b.bio,b.color,b.active,(p.id is not null and p.role::text='barber'),c.pct
 from public.barbers b left join public.profiles p on p.id=b.profile_id left join public.barber_commission c on c.barber_id=b.id order by b.active desc,b.name,b.id;
end $$;
create or replace function public.wcb_save_professional(p_id uuid,p_name text,p_bio text,p_color text,p_active boolean,p_pct numeric)
returns uuid language plpgsql security definer set search_path='' as $$
declare b record;
begin
 if not public.wcb_is_admin() then raise exception 'sem_permissao';end if;
 if p_id is null or length(btrim(coalesce(p_name,''))) not between 1 and 150 or length(coalesce(p_bio,''))>1000 or coalesce(p_color,'') !~ '^#[0-9a-fA-F]{6}$' or p_active is null or (p_pct is not null and p_pct not between 0 and 100) then raise exception 'dados_invalidos';end if;
 perform pg_advisory_xact_lock(76417926);
 if exists(select 1 from public.barbers x where x.id<>p_id and lower(btrim(x.name))=lower(btrim(p_name))) then raise exception 'profissional_duplicado';end if;
 select * into b from public.barbers where id=p_id for update;
 if not found then
  if p_active then raise exception 'profissional_sem_acesso';end if;
  insert into public.barbers(id,name,bio,color,active) values(p_id,btrim(p_name),nullif(btrim(p_bio),''),p_color,false);
 else
  if p_active and not b.active and not exists(select 1 from public.profiles p where p.id=b.profile_id and p.role::text='barber') then raise exception 'profissional_sem_acesso';end if;
  if b.active and not p_active and (exists(select 1 from public.appointments a where a.barber_id=p_id and a.status in ('pending','confirmed') and a.ends_at>now()) or exists(select 1 from public.wcb_commands c where c.barber_id=p_id and c.status='open')) then raise exception 'profissional_com_agenda';end if;
  -- No profile_id, role or password mutation.
  update public.barbers set name=btrim(p_name),bio=nullif(btrim(p_bio),''),color=p_color,active=p_active where id=p_id;
 end if;
 if p_pct is not null then insert into public.barber_commission(barber_id,pct) values(p_id,p_pct) on conflict(barber_id) do update set pct=excluded.pct;end if;
 return p_id;
end $$;

do $$ declare f text;begin
 foreach f in array array['wcb_save_supplier(uuid,text,text,text,text,text,boolean)','wcb_save_fin_account(uuid,text,text,text,uuid,uuid,bigint,date,date,text)','wcb_fin_accounts_list()','wcb_fin_settle(uuid,uuid,bigint,text,date,uuid,text)','wcb_fin_reverse(uuid,uuid,text,uuid)','wcb_fin_cancel(uuid,text)','wcb_fin_report(integer,integer)','wcb_professionals_list()','wcb_save_professional(uuid,text,text,text,boolean,numeric)'] loop
 execute 'revoke all on function public.'||f||' from public,anon,authenticated';
 execute 'grant execute on function public.'||f||' to authenticated';
 end loop;
end $$;
-- Qualify the service price column so it cannot conflict with the PL/pgSQL price variable.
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
 select s.name,s.price,s.price_on_request,s.price_from into x from public.services s where s.id=p_item and s.active;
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

notify pgrst,'reload schema';
commit;
