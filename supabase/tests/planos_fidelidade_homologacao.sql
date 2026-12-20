-- Append immediately before ROLLBACK in an isolated migration rehearsal.
-- Uses existing verified IDs without exposing them; never commit these trials.
do $$
declare
 admin_id uuid; other_id uuid; client uuid; barber uuid; cash uuid;
 plan_id uuid; sale_item uuid:=gen_random_uuid(); command_id uuid:=gen_random_uuid();
 use_item uuid:=gen_random_uuid(); use_command uuid:=gen_random_uuid();
 sub_plan uuid:=gen_random_uuid(); sub_command uuid:=gen_random_uuid(); sub_item uuid:=gen_random_uuid();
 retry_command uuid:=gen_random_uuid(); retry_item uuid:=gen_random_uuid();
 earn_id uuid:=gen_random_uuid(); redeem_id uuid:=gen_random_uuid();
 service uuid; plan record; original_points bigint; after_points bigint; total bigint; rejected boolean;
begin
 if (select count(*) from public.wcb_plans)<>4
 or (select count(*) from public.wcb_plans where jsonb_array_length(services)>0)<>1
 or (select count(*) from public.wcb_plans where active)<>0
 or (select count(*) from public.wcb_loyalty_entries where kind='import')<>622
 or (select sum(delta) from public.wcb_loyalty_entries where kind='import')<>1855
 then raise exception 'auditoria_importacao';end if;
 if (select count(*) from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname='public' and c.relname in ('wcb_plans','wcb_plan_item_snapshots','wcb_plan_sales','wcb_plan_credits','wcb_plan_redemptions','wcb_loyalty_entries') and c.relrowsecurity)<>6
 or has_table_privilege('anon','public.wcb_loyalty_entries','select')
 or has_table_privilege('authenticated','public.wcb_plan_sales','insert')
 or has_function_privilege('anon','public.wcb_loyalty_move(uuid,uuid,text,bigint,text)','execute')
 then raise exception 'auditoria_privacidade';end if;
 select id into admin_id from public.profiles where role::text='admin' order by id limit 1;
 select id into other_id from public.profiles where role::text<>'admin' order by id limit 1;
 select client_id into client from public.wcb_loyalty_entries where delta>0 order by id limit 1;
 select id into barber from public.barbers where active order by id limit 1;
 if admin_id is null or client is null or barber is null then raise exception 'precondicao_invalida';end if;
 perform set_config('request.jwt.claim.sub',admin_id::text,true);
 select * into plan from public.wcb_plans where jsonb_array_length(services)>0;
 plan_id:=plan.id;service:=(plan.services->0->>'service_id')::uuid;
 if plan.price_cents<>20000 or plan.commission_pct<>55 or (plan.services->0->>'quantity')::int<>4 then raise exception 'auditoria_pacote';end if;
 perform public.wcb_save_plan(plan.id,plan.name,plan.kind,plan.price_cents,plan.commission_pct,30,true,plan.services);
 select id into cash from public.wcb_cash_sessions where status='open';
 if cash is null then cash:=public.wcb_open_cash(gen_random_uuid(),0);end if;
 perform public.wcb_open_command(command_id,client,barber,null);
 perform public.wcb_add_plan_sale(sale_item,command_id,plan_id,barber,0);
 if exists(select 1 from public.wcb_plan_sales where id=sale_item) then raise exception 'credito_antes_pagamento';end if;
 rejected:=false;
 begin perform public.wcb_close_command(command_id,cash,'[]');exception when others then if sqlerrm='pagamento_divergente' then rejected:=true;else raise;end if;end;
 if not rejected or exists(select 1 from public.wcb_plan_sales where id=sale_item) then raise exception 'venda_sem_pagamento';end if;
 total:=public.wcb_close_command(command_id,cash,jsonb_build_array(jsonb_build_object('method','pix','amount_cents',plan.price_cents)));
 if total<>plan.price_cents or (select remaining from public.wcb_plan_credits where sale_id=sale_item and service_id=service)<>4 or (select amount_cents from public.wcb_commission_events where item_id=sale_item)<>11000 then raise exception 'auditoria_venda';end if;
 perform public.wcb_open_command(use_command,client,barber,null);
 perform public.wcb_add_plan_use(use_item,use_command,sale_item,service,barber,1);
 if (select remaining from public.wcb_plan_credits where sale_id=sale_item and service_id=service)<>4 then raise exception 'credito_antecipado';end if;
 total:=public.wcb_close_command(use_command,cash,'[]');perform public.wcb_close_command(use_command,cash,'[]');
 if total<>0 or (select remaining from public.wcb_plan_credits where sale_id=sale_item and service_id=service)<>3 or (select amount_cents from public.wcb_commission_events where item_id=use_item)<>0 or exists(select 1 from public.wcb_command_payments where command_id=use_command) then raise exception 'auditoria_resgate';end if;
 -- Cancelled item / command must not consume credits.
 perform public.wcb_open_command(retry_command,client,barber,null);
 perform public.wcb_add_plan_use(retry_item,retry_command,sale_item,service,barber,1);
 perform public.wcb_cancel_command(retry_command,'Homologação revertida');
 if (select remaining from public.wcb_plan_credits where sale_id=sale_item and service_id=service)<>3 then raise exception 'auditoria_cancelamento';end if;
 -- Subscription is a manually paid, non-overlapping cycle, not automatic billing.
 perform public.wcb_save_plan(sub_plan,'Homologação reversível','subscription',1000,55,30,true,plan.services);
 perform public.wcb_open_command(sub_command,client,barber,null);
 perform public.wcb_add_plan_sale(sub_item,sub_command,sub_plan,barber,0);
 perform public.wcb_close_command(sub_command,cash,'[{"method":"pix","amount_cents":1000}]');
 if not exists(select 1 from public.wcb_plan_sales where id=sub_item and kind='subscription' and expires_on=starts_on+30) then raise exception 'auditoria_assinatura';end if;
 retry_command:=gen_random_uuid();retry_item:=gen_random_uuid();
 perform public.wcb_open_command(retry_command,client,barber,null);
 perform public.wcb_add_plan_sale(retry_item,retry_command,sub_plan,barber,0);
 rejected:=false;
 begin perform public.wcb_close_command(retry_command,cash,'[{"method":"pix","amount_cents":1000}]');
 exception when others then if sqlerrm='assinatura_ativa' then rejected:=true;else raise;end if;end;
 if not rejected or exists(select 1 from public.wcb_command_payments where command_id=retry_command) or exists(select 1 from public.wcb_plan_sales where id=retry_item) then raise exception 'auditoria_renovacao';end if;
 select sum(delta) into original_points from public.wcb_loyalty_entries where client_id=client;
 perform public.wcb_loyalty_move(earn_id,client,'earn',3,'Homologação revertida');
 perform public.wcb_loyalty_move(earn_id,client,'earn',3,'Homologação revertida');
 after_points:=public.wcb_loyalty_move(redeem_id,client,'redeem',-2,'Homologação revertida');
 if after_points<>original_points+1 then raise exception 'auditoria_pontos';end if;
 rejected:=false;
 begin perform public.wcb_loyalty_move(gen_random_uuid(),client,'redeem',-(after_points+1),'Homologação revertida');
 exception when others then if sqlerrm='pontos_insuficientes' then rejected:=true;else raise;end if;end;
 if not rejected then raise exception 'auditoria_saldo_negativo';end if;
 if other_id is not null then
  perform set_config('request.jwt.claim.sub',other_id::text,true); rejected:=false;
  begin perform public.wcb_loyalty_balances();exception when others then if sqlerrm='sem_permissao' then rejected:=true;else raise;end if;end;
  if not rejected then raise exception 'auditoria_profissional';end if;
 end if;
end $$;
select 'planos_fidelidade_homologados' as status;
