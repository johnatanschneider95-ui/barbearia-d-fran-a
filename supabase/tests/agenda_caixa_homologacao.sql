-- Run inside a transaction ending in ROLLBACK, never as a production sale.
do $test$
declare admin uuid; b record; other_b uuid; s record; cl uuid; ap uuid:=gen_random_uuid(); ap2 uuid:=gen_random_uuid(); cmd uuid:=gen_random_uuid(); walk uuid:=gen_random_uuid(); cash uuid; r jsonb; amount bigint; base bigint; expected bigint; failed boolean; d date:=(now() at time zone 'America/Sao_Paulo')::date;
begin
 select id into admin from public.profiles where role='admin' limit 1;
 select id,profile_id into b from public.barbers where active and profile_id is not null limit 1;
 select id into other_b from public.barbers where active and profile_id is not null and id<>b.id limit 1;
 select id,price,duration_min into s from public.services where active and price>0 and not coalesce(price_from,false) and not coalesce(price_on_request,false) order by price limit 1;
 select id into cl from public.clients limit 1;
 if admin is null or b.id is null or other_b is null or s.id is null or cl is null then raise exception 'fixture_unavailable';end if;
 if exists(select 1 from public.wcb_cash_sessions where status='open') then raise exception 'already_open_cash';end if;
 insert into public.appointments(id,client_id,barber_id,service_id,starts_at,ends_at,price,status) values
 (ap,cl,b.id,s.id,now()+interval '360 days',now()+interval '360 days'+make_interval(mins=>s.duration_min),s.price,'confirmed'),
 (ap2,cl,other_b,s.id,now()+interval '360 days',now()+interval '360 days'+make_interval(mins=>s.duration_min),s.price,'confirmed');
 perform set_config('request.jwt.claim.sub',b.profile_id::text,true);
 failed:=false;begin perform public.wcb_start_appointment_command(gen_random_uuid(),ap2,null);exception when others then failed:=sqlerrm='sem_permissao';end;if not failed then raise exception 'scope_appointment';end if;
 r:=public.wcb_start_appointment_command(cmd,ap,null);
 if (r->>'id')::uuid<>cmd or (public.wcb_start_appointment_command(gen_random_uuid(),ap,null)->>'id')::uuid<>cmd then raise exception 'idempotency';end if;
 if (select count(*) from public.wcb_command_items where command_id=cmd)<>1 then raise exception 'duplicate_item';end if;
 if (select count(*) from public.wcb_appointment_commands(array[ap,ap2]))<>1 then raise exception 'scope_lookup';end if;
 if exists(select 1 from public.wcb_team_commands() where barber_id<>b.id) then raise exception 'scope_commands';end if;
 r:=public.wcb_start_walkin_command(walk,b.id,s.id,null,null,null);
 if (r->>'id')::uuid<>walk or (public.wcb_start_walkin_command(walk,b.id,s.id,null,null,null)->>'id')::uuid<>walk then raise exception 'walkin_idempotency';end if;
 failed:=false;begin perform public.wcb_close_command(cmd,gen_random_uuid(),'[]');exception when others then failed:=sqlerrm='sem_permissao';end;if not failed then raise exception 'staff_close';end if;
 failed:=false;begin perform public.wcb_fin_report(extract(year from d)::integer,extract(month from d)::integer);exception when others then failed:=sqlerrm='sem_permissao';end;if not failed then raise exception 'staff_finance';end if;
 perform set_config('request.jwt.claim.sub',admin::text,true);
 failed:=false;begin update public.appointments set status='cancelled' where id=ap;exception when others then failed:=sqlerrm='agendamento_com_comanda';end;if not failed then raise exception 'guard_appointment';end if;
 cash:=public.wcb_open_cash(gen_random_uuid(),0);
 base:=(public.wcb_report_period(extract(year from d)::integer,extract(month from d)::integer)#>>'{live,commands,revenue_cents}')::bigint;
 expected:=round(s.price*100)::bigint;
 amount:=public.wcb_close_command(cmd,cash,jsonb_build_array(jsonb_build_object('method','pix','amount_cents',expected)));
 if amount<>expected or (select status from public.appointments where id=ap)<>'completed' then raise exception 'sync_failed';end if;
 if public.wcb_close_command(cmd,cash,'[]')<>expected or (select count(*) from public.wcb_command_payments where command_id=cmd)<>1 or (select count(*) from public.wcb_commission_events where command_id=cmd)<>1 then raise exception 'double_close';end if;
 failed:=false;begin insert into public.payments(appointment_id,amount,method) values(ap,s.price,'pix');exception when others then failed:=sqlerrm='pagamento_via_comanda';end;if not failed then raise exception 'legacy_duplicate';end if;
 perform public.wcb_close_command(walk,cash,jsonb_build_array(jsonb_build_object('method','pix','amount_cents',expected)));
 if (public.wcb_report_period(extract(year from d)::integer,extract(month from d)::integer)#>>'{live,commands,revenue_cents}')::bigint<>base+2*expected then raise exception 'report_mismatch';end if;
 perform set_config('request.jwt.claim.sub',b.profile_id::text,true);
 if (public.wcb_team_summary()->>'today')::int<2 then raise exception 'team_summary';end if;
 raise notice 'Agenda, avulso, escopo, caixa, comissão, relatório, idempotência: OK (rollback).';
end $test$;
