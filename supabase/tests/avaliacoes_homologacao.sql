-- Run inside the migration transaction, then rollback. No WhatsApp messages sent.
do $test$
declare admin uuid; b record; c record; c2 record; s record; a uuid:=gen_random_uuid(); a2 uuid:=gen_random_uuid(); cmd uuid:=gen_random_uuid(); cash uuid; q uuid; slot timestamptz; slot2 timestamptz; dt date:=(now() at time zone 'America/Sao_Paulo')::date; url text; denied boolean; amount bigint;
begin
 select id into admin from public.profiles where role='admin' limit 1;
 select id,profile_id into b from public.barbers where active and profile_id is not null limit 1;
 select id,price into s from public.services where active and price>0 and not coalesce(price_from,false) and not coalesce(price_on_request,false) order by price limit 1;
 select cl.id,cl.name,cl.phone into c from public.clients cl where public.wcb_review_phone(cl.phone) is not null and (select count(*) from public.clients cl2 where wcb_migration_private.client_phone(cl2.phone)=wcb_migration_private.client_phone(cl.phone))=1 limit 1;
 select cl.id,cl.name,cl.phone into c2 from public.clients cl where cl.id<>c.id and public.wcb_review_phone(cl.phone) is not null and (select count(*) from public.clients cl2 where wcb_migration_private.client_phone(cl2.phone)=wcb_migration_private.client_phone(cl.phone))=1 limit 1;
 if admin is null or b.id is null or s.id is null or c.id is null or c2.id is null then raise exception 'fixture_unavailable';end if;
 perform set_config('request.jwt.claim.sub',admin::text,true);
 if (public.wcb_review_settings_get()->>'mode')<>'off' then raise exception 'must_start_off';end if;
 url:=public.wcb_review_settings_get()->>'review_url';
 if url not like 'https://search.google.com/local/writereview?placeid=%' then raise exception 'review_link_invalid';end if;
 perform public.wcb_review_consent_set(c.id,true);
 if not public.wcb_review_consent_get(c.id) then raise exception 'consent_not_saved';end if;
 perform public.wcb_review_enqueue('appointment',gen_random_uuid(),c.id);
 if exists(select 1 from public.wcb_review_queue) then raise exception 'queued_while_off';end if;
 denied:=false;begin perform public.wcb_review_settings_set('automatic',url);exception when others then denied:=sqlerrm='api_whatsapp_pendente';end;if not denied then raise exception 'automatic_without_api';end if;
 perform public.wcb_review_settings_set('manual',url);
 select sl.starts_at into slot from generate_series(0,6) x cross join lateral public.wcb_schedule_slots(b.id,s.id,dt+x,null) sl order by sl.starts_at limit 1;
 if slot is null then raise exception 'no_slots';end if;
 perform public.wcb_book_team_appointment(a,b.id,s.id,slot,c.name,c.phone);
 update public.appointments set status='completed' where id=a;
 select id into q from public.wcb_review_queue where source_type='appointment' and source_id=a and client_id=c.id and status='pending' and due_at=completed_at+interval '1 hour';
 if q is null then raise exception 'appointment_queue_missing';end if;
 -- Repeating the completion or two services from the same visit must not duplicate.
 update public.appointments set status='completed' where id=a;
 perform public.wcb_review_enqueue('command',gen_random_uuid(),c.id);
 if (select count(*) from public.wcb_review_queue where client_id=c.id)<>1 then raise exception 'duplicate_invitation';end if;
 denied:=false;begin perform public.wcb_review_manual_open(q);exception when others then denied:=sqlerrm='convite_indisponivel';end;if not denied then raise exception 'early_invitation';end if;
 update public.wcb_review_queue set completed_at=now()-interval '61 minutes',due_at=now()-interval '1 minute' where id=q;
 if (public.wcb_review_manual_open(q)->>'review_url')<>url then raise exception 'manual_open';end if;
 perform public.wcb_review_manual_confirm(q);
 if (select status from public.wcb_review_queue where id=q)<>'manual_sent' then raise exception 'manual_confirmation_missing';end if;
 -- Another customer, service without consent -> no queue.
 select sl.starts_at into slot2 from generate_series(0,6) x cross join lateral public.wcb_schedule_slots(b.id,s.id,dt+x,null) sl where sl.starts_at>slot order by sl.starts_at limit 1;
 if slot2 is null then raise exception 'no_second_slot';end if;
 perform public.wcb_book_team_appointment(a2,b.id,s.id,slot2,c2.name,c2.phone);
 update public.appointments set status='completed' where id=a2;
 if exists(select 1 from public.wcb_review_queue where source_id=a2) then raise exception 'queued_without_consent';end if;
 -- Walk-in service, real close-command route; temporary finance rows roll back.
 perform public.wcb_review_consent_set(c2.id,true);
 select id into cash from public.wcb_cash_sessions where status='open' limit 1;
 if cash is null then cash:=public.wcb_open_cash(gen_random_uuid(),0);end if;
 perform public.wcb_start_walkin_command(cmd,b.id,s.id,c2.name,c2.phone,null);
 amount:=round(s.price*100)::bigint;
 perform public.wcb_close_command(cmd,cash,jsonb_build_array(jsonb_build_object('method','pix','amount_cents',amount)));
 if not exists(select 1 from public.wcb_review_queue where source_type='command' and source_id=cmd and client_id=c2.id and status='pending') then raise exception 'walkin_queue_missing';end if;
 perform public.wcb_review_consent_set(c2.id,false);
 if not exists(select 1 from public.wcb_review_queue where source_id=cmd and status='cancelled') then raise exception 'revocation_did_not_cancel';end if;
 if public.wcb_review_claim() is not null then raise exception 'unexpected_http_request';end if; -- manual mode never claims
 if exists(select 1 from public.wcb_review_queue where submitted_at is not null) then raise exception 'unexpected_submit';end if;
 perform set_config('request.jwt.claim.sub',b.profile_id::text,true);
 denied:=false;begin perform public.wcb_review_settings_get();exception when others then denied:=sqlerrm='sem_permissao';end;if not denied then raise exception 'staff_settings_granted';end if;
 denied:=false;begin perform public.wcb_review_queue_list();exception when others then denied:=sqlerrm='sem_permissao';end;if not denied then raise exception 'staff_queue_granted';end if;
 if has_function_privilege('anon','public.wcb_review_queue_list()','execute') or has_function_privilege('authenticated','public.wcb_review_tick()','execute') or has_table_privilege('authenticated','public.wcb_review_queue','select') or has_function_privilege('authenticated','public.wcb_review_send(uuid)','execute') or has_table_privilege('authenticated','vault.decrypted_secrets','select') then raise exception 'private_queue_access';end if;
 raise notice 'Pós-atendimento: fila de 60 min, consentimento, atendimento avulso, duplicidade, isolamento e bloqueio da API sem credenciais: OK';
end $test$;
