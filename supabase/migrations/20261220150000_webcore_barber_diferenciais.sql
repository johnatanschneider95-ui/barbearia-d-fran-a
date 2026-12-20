begin;
-- New data stays in the existing shop and is accessible only to its admin.
create table if not exists public.wcb_waitlist (
 id uuid primary key default gen_random_uuid(), client_id uuid not null references public.clients(id),
 service_id uuid not null references public.services(id), barber_id uuid references public.barbers(id),
 requested_date date not null, status text not null default 'waiting' check(status in ('waiting','offered','booked','cancelled')),
 note text check(length(note)<=300), appointment_id uuid references public.appointments(id),
 created_at timestamptz not null default now(), created_by uuid not null default auth.uid(),
 check((status='booked')=(appointment_id is not null))
);
create unique index if not exists wcb_waitlist_active_request on public.wcb_waitlist(client_id,service_id,requested_date) where status in ('waiting','offered');
create table if not exists public.wcb_contact_preferences (
 client_id uuid primary key references public.clients(id) on delete cascade,
 birthday_month smallint, birthday_day smallint,
 marketing_opt_in boolean not null default false, updated_at timestamptz not null default now(),
 check((birthday_month is null and birthday_day is null) or
       (birthday_month is not null and birthday_day is not null and birthday_month between 1 and 12 and birthday_day between 1 and
       case when birthday_month=2 then 29 when birthday_month in (4,6,9,11) then 30 else 31 end))
);
create table if not exists public.wcb_reminder_log (
 appointment_id uuid not null references public.appointments(id) on delete cascade,
 starts_at timestamptz not null, recorded_at timestamptz not null default now(),
 recorded_by uuid not null default auth.uid(), primary key(appointment_id,starts_at)
);
create table if not exists public.wcb_monthly_goals (
 barber_id uuid not null references public.barbers(id), month date not null check(extract(day from month)=1),
 target_commands integer not null check(target_commands between 0 and 100000),
 target_sales_cents bigint not null check(target_sales_cents between 0 and 100000000000),
 primary key(barber_id,month)
);
create table if not exists public.wcb_staff_controls (
 barber_id uuid primary key references public.barbers(id) on delete cascade,
 can_book boolean not null default true, can_reschedule boolean not null default true,
 can_start boolean not null default true, can_add_items boolean not null default true,
 updated_at timestamptz not null default now()
);
do $$ declare t text; begin
 foreach t in array array['wcb_waitlist','wcb_contact_preferences','wcb_reminder_log','wcb_monthly_goals','wcb_staff_controls'] loop
 execute format('alter table public.%I enable row level security',t);
 execute format('revoke all on public.%I from public,anon,authenticated',t);
 execute format('grant select,insert,update on public.%I to authenticated',t);
 execute format('create policy wcb_admin_only on public.%I for all to authenticated using(public.wcb_is_admin()) with check(public.wcb_is_admin())',t);
 end loop;
end $$;
-- Only the waitlist booking RPC can set booked, after creating an actual slot.
revoke insert,update on public.wcb_waitlist from authenticated;
grant insert(client_id,service_id,barber_id,requested_date,note),update(status,note) on public.wcb_waitlist to authenticated;
create or replace function public.wcb_guard_waitlist()
returns trigger language plpgsql security definer set search_path='' as $$
begin
 if tg_op='INSERT' then
  if new.requested_date<(now() at time zone 'America/Sao_Paulo')::date or new.requested_date>(now() at time zone 'America/Sao_Paulo')::date+60 then raise exception 'data_invalida';end if;
  if not exists(select 1 from public.services s where s.id=new.service_id and s.active) or (new.barber_id is not null and not exists(select 1 from public.barbers b where b.id=new.barber_id and b.active)) then raise exception 'dados_invalidos';end if;
 else
  if old.status in ('booked','cancelled') and new.status<>old.status then raise exception 'status_invalido';end if;
 end if;
 return new;
end $$;
create trigger wcb_guard_waitlist before insert or update on public.wcb_waitlist for each row execute function public.wcb_guard_waitlist();

create or replace function public.wcb_waitlist_book(p_id uuid,p_barber uuid,p_start timestamptz,p_appointment uuid)
returns uuid language plpgsql security definer set search_path='' as $$
declare w record; c record; a uuid;
begin
 if not public.wcb_is_admin() then raise exception 'sem_permissao';end if;
 select * into w from public.wcb_waitlist where id=p_id for update;
 if not found then raise exception 'dados_invalidos';end if;
 if w.status='booked' then return w.appointment_id;end if;
 if w.status not in ('waiting','offered') or p_start is null or (p_start at time zone 'America/Sao_Paulo')::date<>w.requested_date or (w.barber_id is not null and w.barber_id<>p_barber) then raise exception 'dados_invalidos';end if;
 select name,phone into c from public.clients where id=w.client_id;
 a:=public.wcb_book_team_appointment(p_appointment,p_barber,w.service_id,p_start,c.name,c.phone);
 update public.wcb_waitlist set status='booked',appointment_id=a where id=p_id;
 return a;
end $$;

-- Last real completed visit only. Unknown history is kept distinct from inactivity.
create or replace function public.wcb_relationship_clients()
returns table(id uuid,name text,phone text,whatsapp_opt_in boolean,last_visit timestamptz,birthday_month smallint,birthday_day smallint,marketing_opt_in boolean)
language sql stable security definer set search_path='' as $$
 with visits as (
  select a.client_id,max(a.starts_at) visited from public.appointments a where a.status='completed' group by a.client_id
  union all select c.client_id,max(c.closed_at) from public.wcb_commands c where c.status='closed' and c.client_id is not null group by c.client_id
 ), latest as (select client_id,max(visited) visited from visits group by client_id)
 select c.id,c.name,c.phone,coalesce(c.whatsapp_opt_in,false),v.visited,p.birthday_month,p.birthday_day,coalesce(p.marketing_opt_in,false)
 from public.clients c left join latest v on v.client_id=c.id left join public.wcb_contact_preferences p on p.client_id=c.id
 where public.wcb_is_admin() order by c.name,c.id
$$;
-- Appointment reminders are generated from the upcoming agenda, not sent.
create or replace function public.wcb_due_reminders(p_hours integer default 48)
returns table(id uuid,starts_at timestamptz,client_name text,phone text,service_name text,barber_name text,authorized boolean,recorded_at timestamptz)
language sql stable security definer set search_path='' as $$
 select a.id,a.starts_at,c.name,c.phone,s.name,b.name,coalesce(c.whatsapp_opt_in,false),r.recorded_at
 from public.appointments a join public.clients c on c.id=a.client_id join public.services s on s.id=a.service_id join public.barbers b on b.id=a.barber_id
 left join public.wcb_reminder_log r on r.appointment_id=a.id and r.starts_at=a.starts_at
 where public.wcb_is_admin() and p_hours between 1 and 72 and a.status in ('pending','confirmed')
 and a.starts_at>now() and a.starts_at<=now()+make_interval(hours=>p_hours) order by a.starts_at
$$;
-- The manual log records the operator's confirmation, not delivery by WhatsApp.
create or replace function public.wcb_mark_reminder(p_id uuid,p_start timestamptz)
returns void language plpgsql security definer set search_path='' as $$
begin
 if not public.wcb_is_admin() then raise exception 'sem_permissao';end if;
 if not exists(select 1 from public.appointments a join public.clients c on c.id=a.client_id where a.id=p_id and a.starts_at=p_start and a.starts_at>now() and a.status in ('pending','confirmed') and c.whatsapp_opt_in) then raise exception 'dados_invalidos';end if;
 insert into public.wcb_reminder_log(appointment_id,starts_at) values(p_id,p_start) on conflict do nothing;
end $$;
revoke insert, update on public.wcb_reminder_log from authenticated;

-- Monthly metrics are from closed commands, scoped to the logged-in barber.
create or replace function public.wcb_goal_progress(p_month date)
returns table(barber_id uuid,name text,target_commands integer,target_sales_cents bigint,commands bigint,services bigint,products bigint,sales_cents bigint)
language sql stable security definer set search_path='' as $$
 with items as (
 select i.barber_id,count(distinct c.id) commands,coalesce(sum(i.quantity) filter(where i.kind='service'),0)::bigint services,
 coalesce(sum(i.quantity) filter(where i.kind='product'),0)::bigint products,
 coalesce(sum(i.quantity*i.unit_price_cents-i.discount_cents),0)::bigint sales_cents
 from public.wcb_commands c join public.wcb_command_items i on i.command_id=c.id and not i.voided
 where c.status='closed' and c.closed_at>=(p_month::timestamp at time zone 'America/Sao_Paulo')
 and c.closed_at<((p_month+interval '1 month')::timestamp at time zone 'America/Sao_Paulo')
 group by i.barber_id
 )
 select b.id,b.name,g.target_commands,g.target_sales_cents,coalesce(i.commands,0),coalesce(i.services,0),coalesce(i.products,0),coalesce(i.sales_cents,0)
 from public.barbers b left join items i on i.barber_id=b.id left join public.wcb_monthly_goals g on g.barber_id=b.id and g.month=p_month
 where extract(day from p_month)=1 and b.active and (public.wcb_is_admin() or b.id=public.wcb_my_barber()) order by coalesce(i.sales_cents,0) desc,b.name
$$;

-- Restrict specific existing staff operations without expanding either role.
create or replace function public.wcb_my_controls()
returns jsonb language sql stable security definer set search_path='' as $$
 select jsonb_build_object('can_book',coalesce(c.can_book,true),'can_reschedule',coalesce(c.can_reschedule,true),'can_start',coalesce(c.can_start,true),'can_add_items',coalesce(c.can_add_items,true))
 from public.barbers b left join public.wcb_staff_controls c on c.barber_id=b.id where b.id=public.wcb_my_barber()
$$;
create or replace function public.wcb_staff_can(p_key text)
returns boolean language sql stable security definer set search_path='' as $$
 select public.wcb_is_admin() or coalesce((public.wcb_my_controls()->>p_key)::boolean,false)
$$;
create or replace function public.wcb_guard_staff_schedule()
returns trigger language plpgsql security definer set search_path='' as $$
begin
 if exists(select 1 from public.profiles p where p.id=auth.uid() and p.role::text='barber') then
  if tg_op='INSERT' and not public.wcb_staff_can('can_book') then raise exception 'sem_permissao';end if;
  if tg_op='UPDATE' and row(new.starts_at,new.ends_at) is distinct from row(old.starts_at,old.ends_at) and not public.wcb_staff_can('can_reschedule') then raise exception 'sem_permissao';end if;
 end if;
 return new;
end $$;
create trigger wcb_guard_staff_schedule before insert or update on public.appointments for each row execute function public.wcb_guard_staff_schedule();
create or replace function public.wcb_guard_staff_start()
returns trigger language plpgsql security definer set search_path='' as $$
begin
 if exists(select 1 from public.profiles p where p.id=auth.uid() and p.role::text='barber') and not public.wcb_staff_can('can_start') then raise exception 'sem_permissao';end if;
 return new;
end $$;
create trigger wcb_guard_staff_start before insert on public.wcb_commands for each row execute function public.wcb_guard_staff_start();
create or replace function public.wcb_add_command_item(p_id uuid,p_command uuid,p_kind text,p_item uuid,p_barber uuid,p_quantity integer,p_discount_cents bigint default 0)
returns uuid language plpgsql security definer set search_path='' as $$
declare c record; x record; r record; nm text; price bigint; prod_pct numeric; m text; pp numeric; fc bigint; src text;
begin
 if not public.wcb_is_admin() and (not public.wcb_staff_can('can_add_items') or public.wcb_my_barber() is null or p_barber is distinct from public.wcb_my_barber() or p_discount_cents is distinct from 0::bigint) then raise exception 'sem_permissao'; end if;
 if p_id is null or p_item is null or p_kind is null or p_kind not in ('service','product') or p_quantity is null or p_quantity not between 1 and 1000 or p_discount_cents is null or p_discount_cents<0 then raise exception 'dados_invalidos'; end if;
 select * into c from public.wcb_commands where id=p_command for update;
 if not found then raise exception 'comanda_invalida'; end if;
 if not public.wcb_is_admin() and c.barber_id is distinct from public.wcb_my_barber() then raise exception 'sem_permissao'; end if;
 if exists(select 1 from public.wcb_command_items where id=p_id and command_id=p_command and (public.wcb_is_admin() or barber_id=p_barber)) then return p_id; end if;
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
revoke all on function public.wcb_guard_waitlist(),public.wcb_guard_staff_schedule(),public.wcb_guard_staff_start(),public.wcb_staff_can(text) from public,anon,authenticated;
revoke all on function public.wcb_waitlist_book(uuid,uuid,timestamptz,uuid),public.wcb_relationship_clients(),public.wcb_due_reminders(integer),public.wcb_mark_reminder(uuid,timestamptz),public.wcb_goal_progress(date),public.wcb_my_controls() from public,anon;
grant execute on function public.wcb_waitlist_book(uuid,uuid,timestamptz,uuid),public.wcb_relationship_clients(),public.wcb_due_reminders(integer),public.wcb_mark_reminder(uuid,timestamptz),public.wcb_goal_progress(date),public.wcb_my_controls() to authenticated;
notify pgrst,'reload schema';
commit;
