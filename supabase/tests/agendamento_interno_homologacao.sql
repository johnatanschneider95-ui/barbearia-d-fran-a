-- Run with migration in a transaction ending in ROLLBACK.
do $test$
declare b record; other_b uuid; s record; cl record; ap uuid:=gen_random_uuid(); begin_at timestamptz; next_at timestamptz; end_at timestamptz; d date; failed boolean;
begin
 select id,profile_id into b from public.barbers where active and profile_id is not null limit 1;
 select id into other_b from public.barbers where active and profile_id is not null and id<>b.id limit 1;
 select id,price,duration_min into s from public.services where active and price>0 and duration_min>0 and not coalesce(price_from,false) and not coalesce(price_on_request,false) order by duration_min limit 1;
 select id,name,phone into cl from public.clients where wcb_migration_private.client_phone(phone) is not null and length(name) between 1 and 150 and phone=wcb_migration_private.client_phone(phone) order by created_at limit 1;
 if b.id is null or other_b is null or s.id is null or cl.id is null then raise exception 'fixture_unavailable';end if;
 perform set_config('request.jwt.claim.sub',b.profile_id::text,true);
 failed:=false;begin perform public.wcb_schedule_slots(other_b,s.id,(now() at time zone 'America/Sao_Paulo')::date+1,null);exception when others then failed:=sqlerrm='sem_permissao';end;if not failed then raise exception 'scope_failed';end if;
 for i in 1..7 loop
  d:=(now() at time zone 'America/Sao_Paulo')::date+i;
  select x.starts_at,x.ends_at into begin_at,end_at from public.wcb_schedule_slots(b.id,s.id,d,null) x limit 1;
  exit when begin_at is not null;
 end loop;
 if begin_at is null then raise exception 'no_slot';end if;
 if public.wcb_book_team_appointment(ap,b.id,s.id,begin_at,cl.name,cl.phone)<>ap then raise exception 'booking_failed';end if;
 if public.wcb_book_team_appointment(ap,b.id,s.id,begin_at,cl.name,cl.phone)<>ap then raise exception 'idempotency_failed';end if;
 if (select client_id from public.appointments where id=ap)<>cl.id then raise exception 'client_not_reused';end if;
 if exists(select 1 from public.wcb_schedule_slots(b.id,s.id,d,null) x where x.starts_at=begin_at) then raise exception 'conflicting_slot_exposed';end if;
 failed:=false;begin perform public.wcb_book_team_appointment(gen_random_uuid(),b.id,s.id,begin_at,cl.name,cl.phone);exception when others then failed:=sqlerrm in ('horario_indisponivel','horario_ocupado');end;if not failed then raise exception 'overlap_failed';end if;
 select x.starts_at into next_at from public.wcb_schedule_slots(b.id,s.id,d,ap) x where x.starts_at<>begin_at limit 1;
 if next_at is null then raise exception 'reschedule_slot_unavailable';end if;
 perform public.wcb_reschedule_team_appointment(ap,next_at);
 if not exists(select 1 from public.appointments where id=ap and starts_at=next_at and client_id=cl.id and price=s.price and status='confirmed') then raise exception 'reschedule_failed';end if;
 perform public.wcb_start_appointment_command(gen_random_uuid(),ap,null);
 failed:=false;begin perform public.wcb_reschedule_team_appointment(ap,begin_at);exception when others then failed:=sqlerrm='agendamento_invalido';end;if not failed then raise exception 'command_reschedule_guard_failed';end if;
 raise notice 'Agendamento interno: escopo, horário, cadastro existente, duplicidade, remarcação e guarda OK.';
end $test$;
