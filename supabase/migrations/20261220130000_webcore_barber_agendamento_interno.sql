begin;
-- Internal bookings reuse the public calendar's hours, breaks, blocks and overlap constraints.
create or replace function public.wcb_schedule_slots(p_barber uuid,p_service uuid,p_day date,p_appointment uuid default null)
returns table(starts_at timestamptz,ends_at timestamptz)
language plpgsql stable security definer set search_path='' as $$
declare h record; svc record; a record; step_minutes int; overrun int; duration int; first_at timestamptz; last_at timestamptz;
begin
 if not public.wcb_can_work_barber(p_barber) then raise exception 'sem_permissao';end if;
 if p_day is null or p_day<(now() at time zone 'America/Sao_Paulo')::date or p_day>(now() at time zone 'America/Sao_Paulo')::date+60 then raise exception 'data_invalida';end if;
 select s.duration_min,s.active into svc from public.services s where s.id=p_service;
 if not found then raise exception 'servico_invalido';end if;
 if p_appointment is not null then
 select * into a from public.appointments ap where ap.id=p_appointment;
 if not found or a.barber_id<>p_barber or a.service_id<>p_service or a.status not in ('pending','confirmed') or exists(select 1 from public.wcb_commands c where c.appointment_id=a.id and c.status<>'cancelled') then raise exception 'agendamento_invalido';end if;
 duration:=extract(epoch from a.ends_at-a.starts_at)::int/60;
 else
 if not svc.active then raise exception 'servico_invalido';end if;
 duration:=svc.duration_min;
 end if;
 if duration is null or duration<1 or duration>1440 then raise exception 'dados_invalidos';end if;
 select * into h from public.business_hours bh where bh.weekday=extract(dow from p_day);
 if not found or not h.is_open then return;end if;
 select coalesce((select value::int from public.business_settings where key='slot_minutes'),15),coalesce((select value::int from public.business_settings where key='overrun_min'),10) into step_minutes,overrun;
 if step_minutes not between 1 and 240 or overrun not between 0 and 120 or h.close_time<=h.open_time then raise exception 'expediente_invalido';end if;
 first_at:=(p_day+h.open_time) at time zone 'America/Sao_Paulo';
 last_at:=((p_day+h.close_time)+make_interval(mins=>overrun-duration)) at time zone 'America/Sao_Paulo';
 return query
 select g.t,g.t+make_interval(mins=>duration)
 from generate_series(first_at,last_at,make_interval(mins=>step_minutes)) g(t)
 where g.t>now() and g.t<=now()+interval '60 days'
 and not (h.break_start is not null and (g.t at time zone 'America/Sao_Paulo')::time<h.break_end and ((g.t at time zone 'America/Sao_Paulo')+make_interval(mins=>duration))::time>h.break_start)
 and not exists(select 1 from public.blocked_slots b where (b.barber_id=p_barber or b.barber_id is null) and b.status='approved' and tstzrange(b.starts_at,b.ends_at,'[)') && tstzrange(g.t,g.t+make_interval(mins=>duration),'[)'))
 and not exists(select 1 from public.appointments ap where ap.barber_id=p_barber and ap.id is distinct from p_appointment and ap.status in ('pending','confirmed') and tstzrange(ap.starts_at,ap.ends_at,'[)') && tstzrange(g.t,g.t+make_interval(mins=>duration),'[)'))
 order by g.t;
end $$;
create or replace function public.wcb_book_team_appointment(p_id uuid,p_barber uuid,p_service uuid,p_start timestamptz,p_name text,p_phone text)
returns uuid language plpgsql security definer set search_path='' as $$
declare cl record; ap record; ph text; nm text; n int; finish timestamptz; cost numeric;
begin
 if not public.wcb_can_work_barber(p_barber) then raise exception 'sem_permissao';end if;
 if p_id is null or p_start is null then raise exception 'dados_invalidos';end if;
 ph:=wcb_migration_private.client_phone(p_phone); nm:=nullif(btrim(coalesce(p_name,'')),'');
 if ph is null or nm is null or length(nm)>150 then raise exception 'dados_invalidos';end if;
 perform pg_advisory_xact_lock(hashtextextended('wcb-booking-'||p_id::text,0));
 perform pg_advisory_xact_lock(hashtextextended('wcb-client-'||ph,0));
 select count(*) into n from public.clients where wcb_migration_private.client_phone(phone)=ph;
 if n>1 then raise exception 'cliente_conflitante';end if;
 if n=0 then insert into public.clients(name,phone,whatsapp_opt_in) values(nm,ph,false) on conflict(phone) do nothing;end if;
 select id,name into cl from public.clients where wcb_migration_private.client_phone(phone)=ph limit 1;
 if not found or wcb_migration_private.client_name_norm(cl.name)<>wcb_migration_private.client_name_norm(nm) then raise exception 'cliente_conflitante';end if;
 select * into ap from public.appointments where id=p_id;
 if found then
 if ap.barber_id=p_barber and ap.client_id=cl.id and ap.service_id=p_service and ap.starts_at=p_start then return p_id;end if;
 raise exception 'dados_invalidos';
 end if;
 select s.ends_at into finish from public.wcb_schedule_slots(p_barber,p_service,(p_start at time zone 'America/Sao_Paulo')::date,null) s where s.starts_at=p_start;
 if not found then raise exception 'horario_indisponivel';end if;
 select s.price into cost from public.services s where s.id=p_service and s.active;
 if not found or cost is null or cost<0 then raise exception 'servico_invalido';end if;
 begin
 insert into public.appointments(id,client_id,barber_id,service_id,starts_at,ends_at,price,status)
 values(p_id,cl.id,p_barber,p_service,p_start,finish,cost,'confirmed');
 exception when exclusion_violation then raise exception 'horario_ocupado';end;
 return p_id;
end $$;
create or replace function public.wcb_reschedule_team_appointment(p_appointment uuid,p_start timestamptz)
returns uuid language plpgsql security definer set search_path='' as $$
declare a record; finish timestamptz;
begin
 select * into a from public.appointments where id=p_appointment for update;
 if not found or not public.wcb_can_work_barber(a.barber_id) then raise exception 'sem_permissao';end if;
 if a.status not in ('pending','confirmed') or exists(select 1 from public.wcb_commands where appointment_id=a.id and status<>'cancelled') or exists(select 1 from public.payments where appointment_id=a.id) then raise exception 'agendamento_invalido';end if;
 if p_start is null then raise exception 'dados_invalidos';end if;
 select s.ends_at into finish from public.wcb_schedule_slots(a.barber_id,a.service_id,(p_start at time zone 'America/Sao_Paulo')::date,a.id) s where s.starts_at=p_start;
 if not found then raise exception 'horario_indisponivel';end if;
 begin update public.appointments set starts_at=p_start,ends_at=finish where id=a.id;
 exception when exclusion_violation then raise exception 'horario_ocupado';end;
 return a.id;
end $$;
revoke all on function public.wcb_schedule_slots(uuid,uuid,date,uuid),public.wcb_book_team_appointment(uuid,uuid,uuid,timestamptz,text,text),public.wcb_reschedule_team_appointment(uuid,timestamptz) from public,anon;
grant execute on function public.wcb_schedule_slots(uuid,uuid,date,uuid),public.wcb_book_team_appointment(uuid,uuid,uuid,timestamptz,text,text),public.wcb_reschedule_team_appointment(uuid,timestamptz) to authenticated;
notify pgrst,'reload schema';
commit;
