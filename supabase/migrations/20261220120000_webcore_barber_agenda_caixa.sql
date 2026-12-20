begin;
-- Staff may submit their own attendance; only the administrator receives money.
create or replace function public.wcb_can_work_barber(p_barber uuid)
returns boolean language sql stable security definer set search_path='' as $$
 select exists(select 1 from public.barbers b where b.id=p_barber and b.active
 and (public.wcb_is_admin() or (b.profile_id=auth.uid() and exists(select 1 from public.profiles p where p.id=auth.uid() and p.role='barber'))))
$$;
create or replace function public.wcb_attendance_item(p_command uuid,p_service uuid,p_barber uuid,p_booked numeric,p_quote bigint)
returns void language plpgsql security definer set search_path='' as $$
declare s record; r record; price bigint; m text; pp numeric; fc bigint; src text;
begin
 select svc.name,svc.price,svc.price_from,svc.price_on_request into s from public.services svc where svc.id=p_service;
 if not found then raise exception 'servico_invalido'; end if;
 if coalesce(s.price_from,false) or coalesce(s.price_on_request,false) then
  if p_quote is null or p_quote<=0 or (coalesce(s.price_from,false) and p_quote<round(coalesce(p_booked,s.price,0)*100)) then raise exception 'preco_a_confirmar';end if;
  price:=p_quote;
 else price:=round(coalesce(p_booked,s.price)*100)::bigint; end if;
 if price is null or price<0 or price>1000000000 then raise exception 'dados_invalidos';end if;
 select mode,percentage,fixed_cents,id into r from public.wcb_commission_rules
 where active and effective_from<=(now() at time zone 'America/Sao_Paulo')::date
 and (barber_ref=p_barber::text or barber_ref is null)
 and ((scope='service' and item_ref=p_service::text) or scope='general')
 order by (scope='service') desc,(barber_ref is not null) desc,effective_from desc,id limit 1;
 if found then m:=r.mode;pp:=r.percentage;fc:=r.fixed_cents;src:='rule:'||r.id::text;
 else select pct into pp from public.barber_commission where barber_id=p_barber;
 if found and pp between 0 and 100 then m:='pct';src:='legacy_barber_default';else pp:=null;end if;end if;
 insert into public.wcb_command_items(id,command_id,kind,item_id,label,barber_id,quantity,unit_price_cents,commission_mode,commission_pct,commission_fixed_cents,commission_source,created_by)
 values(gen_random_uuid(),p_command,'service',p_service,s.name,p_barber,1,price,m,pp,fc,src,auth.uid());
end $$;
create or replace function public.wcb_start_appointment_command(p_id uuid,p_appointment uuid,p_quote_cents bigint default null)
returns jsonb language plpgsql security definer set search_path='' as $$
declare a record; c record;
begin
 if p_id is null then raise exception 'dados_invalidos';end if;
 select * into a from public.appointments where id=p_appointment for update;
 if not found or not public.wcb_can_work_barber(a.barber_id) then raise exception 'sem_permissao';end if;
 select id,number,status into c from public.wcb_commands where appointment_id=p_appointment and status<>'cancelled';
 if found then return to_jsonb(c);end if;
 if a.status not in ('pending','confirmed') or exists(select 1 from public.payments where appointment_id=a.id) then raise exception 'status_invalido';end if;
 insert into public.wcb_commands(id,client_id,barber_id,appointment_id,opened_by) values(p_id,a.client_id,a.barber_id,a.id,auth.uid()) returning id,number,status into c;
 perform public.wcb_attendance_item(p_id,a.service_id,a.barber_id,a.price,p_quote_cents);
 return to_jsonb(c);
end $$;
create or replace function public.wcb_start_walkin_command(p_id uuid,p_barber uuid,p_service uuid,p_name text default null,p_phone text default null,p_quote_cents bigint default null)
returns jsonb language plpgsql security definer set search_path='' as $$
declare c record; cl record; client uuid; ph text; nm text; matches integer;
begin
 if not public.wcb_can_work_barber(p_barber) then raise exception 'sem_permissao';end if;
 if p_id is null then raise exception 'dados_invalidos';end if;
 perform pg_advisory_xact_lock(hashtextextended('wcb-walkin-'||p_id::text,0));
 select id,number,status,barber_id,appointment_id,opened_by into c from public.wcb_commands where id=p_id;
 if found then
 if c.barber_id<>p_barber or c.appointment_id is not null or c.opened_by<>auth.uid() then raise exception 'dados_invalidos';end if;
 return jsonb_build_object('id',c.id,'number',c.number,'status',c.status);end if;
 if not exists(select 1 from public.services where id=p_service and active) then raise exception 'servico_invalido';end if;
 nm:=nullif(btrim(coalesce(p_name,'')),'');
 if nm is not null or nullif(btrim(coalesce(p_phone,'')),'') is not null then
 ph:=wcb_migration_private.client_phone(p_phone);
 if ph is null or nm is null or length(nm)>150 then raise exception 'dados_invalidos';end if;
 perform pg_advisory_xact_lock(hashtextextended('wcb-client-'||ph,0));
 select count(*) into matches from public.clients where wcb_migration_private.client_phone(phone)=ph;
 if matches>1 then raise exception 'cliente_conflitante';end if;
 if matches=0 then
 insert into public.clients(name,phone,whatsapp_opt_in) values(nm,ph,false) on conflict(phone) do nothing;
 end if;
 select id,name into cl from public.clients where wcb_migration_private.client_phone(phone)=ph limit 1;
 if not found or wcb_migration_private.client_name_norm(cl.name)<>wcb_migration_private.client_name_norm(nm) then raise exception 'cliente_conflitante';end if;
 client:=cl.id;
 end if;
 insert into public.wcb_commands(id,client_id,barber_id,opened_by) values(p_id,client,p_barber,auth.uid()) returning id,number,status into c;
 perform public.wcb_attendance_item(p_id,p_service,p_barber,null,p_quote_cents);
 return to_jsonb(c);
end $$;
create or replace function public.wcb_appointment_commands(p_ids uuid[])
returns table(appointment_id uuid,command_id uuid,number bigint,status text)
language sql stable security definer set search_path='' as $$
 select c.appointment_id,c.id,c.number,c.status from public.wcb_commands c join public.appointments a on a.id=c.appointment_id
 where c.appointment_id=any(p_ids) and cardinality(p_ids)<=500 and c.status<>'cancelled' and public.wcb_can_work_barber(a.barber_id)
$$;
create or replace function public.wcb_team_commands()
returns table(id uuid,number bigint,status text,opened_at timestamptz,client_name text,barber_id uuid,total_cents bigint)
language sql stable security definer set search_path='' as $$
 select c.id,c.number,c.status,c.opened_at,coalesce(cl.name,'Avulso'),c.barber_id,
 coalesce((select sum(i.quantity*i.unit_price_cents-i.discount_cents)::bigint from public.wcb_command_items i where i.command_id=c.id and not i.voided and (public.wcb_is_admin() or i.barber_id=c.barber_id)),0)
 from public.wcb_commands c left join public.clients cl on cl.id=c.client_id where public.wcb_can_work_barber(c.barber_id)
 order by (c.status='open') desc,c.opened_at desc limit 150
$$;
create or replace function public.wcb_team_summary()
returns jsonb language sql stable security definer set search_path='' as $$
 with e as (select e.*, (e.earned_at at time zone 'America/Sao_Paulo')::date d from public.wcb_commission_events e where public.wcb_can_work_barber(e.barber_id)),
 t as (select (now() at time zone 'America/Sao_Paulo')::date today)
 select jsonb_build_object('today',count(distinct command_id) filter(where d=t.today),'month',count(distinct command_id) filter(where d>=date_trunc('month',t.today)::date and d<=t.today),'year',count(distinct command_id) filter(where d>=date_trunc('year',t.today)::date and d<=t.today),
 'pending_cents',coalesce(sum(amount_cents) filter(where status='pending'),0),'paid_month_cents',coalesce(sum(amount_cents) filter(where status='paid' and d>=date_trunc('month',t.today)::date and d<=t.today),0),'unconfigured',count(*) filter(where status='unconfigured')) from e cross join t
$$;
-- Serialize legacy payments with command creation; block double receipt even from cached clients.
create or replace function public.wcb_guard_legacy_payment()
returns trigger language plpgsql security definer set search_path='' as $$
begin
 perform 1 from public.appointments where id=new.appointment_id for update;
 if exists(select 1 from public.wcb_commands where appointment_id=new.appointment_id and status<>'cancelled') then raise exception 'pagamento_via_comanda';end if;
 return new;
end $$;
create trigger wcb_guard_legacy_payment before insert or update on public.payments for each row execute function public.wcb_guard_legacy_payment();
create or replace function public.wcb_guard_linked_appointment()
returns trigger language plpgsql security definer set search_path='' as $$
begin
 if exists(select 1 from public.wcb_commands where appointment_id=old.id and status='open') and
 (new.status in ('completed','cancelled','no_show') or row(new.client_id,new.barber_id,new.service_id,new.price) is distinct from row(old.client_id,old.barber_id,old.service_id,old.price)) then raise exception 'agendamento_com_comanda';end if;
 if exists(select 1 from public.wcb_commands where appointment_id=old.id and status='closed') and (new.status<>'completed' or row(new.client_id,new.barber_id,new.service_id,new.price) is distinct from row(old.client_id,old.barber_id,old.service_id,old.price)) then raise exception 'agendamento_com_comanda';end if;
 return new;
end $$;
create trigger wcb_guard_linked_appointment before update on public.appointments for each row execute function public.wcb_guard_linked_appointment();
create or replace function public.wcb_sync_appointment_on_close()
returns trigger language plpgsql security definer set search_path='' as $$
declare a record;
begin
 if new.status='closed' and old.status='open' and new.appointment_id is not null then
 select * into a from public.appointments where id=new.appointment_id for update;
 if not found or a.status not in ('pending','confirmed') or exists(select 1 from public.payments where appointment_id=a.id) or not exists(select 1 from public.wcb_command_items i where i.command_id=new.id and i.kind='service' and i.item_id=a.service_id and i.barber_id=a.barber_id and not i.voided) then raise exception 'agendamento_invalido';end if;
 update public.appointments set status='completed' where id=a.id;
 end if;
 return new;
end $$;
create trigger wcb_sync_appointment_on_close after update of status on public.wcb_commands for each row execute function public.wcb_sync_appointment_on_close();
revoke all on function public.wcb_can_work_barber(uuid),public.wcb_attendance_item(uuid,uuid,uuid,numeric,bigint),public.wcb_guard_legacy_payment(),public.wcb_guard_linked_appointment(),public.wcb_sync_appointment_on_close() from public,anon,authenticated;
revoke all on function public.wcb_start_appointment_command(uuid,uuid,bigint),public.wcb_start_walkin_command(uuid,uuid,uuid,text,text,bigint),public.wcb_appointment_commands(uuid[]),public.wcb_team_commands(),public.wcb_team_summary() from public,anon;
grant execute on function public.wcb_start_appointment_command(uuid,uuid,bigint),public.wcb_start_walkin_command(uuid,uuid,uuid,text,text,bigint),public.wcb_appointment_commands(uuid[]),public.wcb_team_commands(),public.wcb_team_summary() to authenticated;
notify pgrst,'reload schema';
commit;
