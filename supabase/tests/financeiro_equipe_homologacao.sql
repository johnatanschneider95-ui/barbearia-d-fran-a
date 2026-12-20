-- Execute appended to the migration in a single transaction ending in ROLLBACK.
-- No customer/supplier payment, email, bank transfer or account provisioning.
do $$
declare
 admin_id uuid; staff_id uuid; barber uuid; svc uuid; original_profile uuid; original_name text; d date:=(now() at time zone 'America/Sao_Paulo')::date;
 supplier uuid:=gen_random_uuid(); payable uuid:=gen_random_uuid(); receivable uuid:=gen_random_uuid(); cash uuid;
 cash_pay uuid:=gen_random_uuid(); pix_pay uuid:=gen_random_uuid(); cash_receive uuid:=gen_random_uuid(); pix_receive uuid:=gen_random_uuid();
 cash_rev uuid:=gen_random_uuid();pix_rev uuid:=gen_random_uuid();new_staff uuid:=gen_random_uuid();
 command_test uuid:=gen_random_uuid(); item_test uuid:=gen_random_uuid(); event_id uuid; sale_cents bigint; commission_cents bigint;
 j jsonb;r record;rejected boolean;
begin
 if (select count(*) from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname='public' and c.relname in ('wcb_fin_suppliers','wcb_fin_accounts','wcb_fin_settlements','wcb_fin_reversals') and c.relrowsecurity)<>4 or has_table_privilege('anon','public.wcb_fin_accounts','select') or has_table_privilege('authenticated','public.wcb_fin_settlements','insert') or has_function_privilege('anon','public.wcb_fin_report(integer,integer)','execute') then raise exception 'auditoria_rls';end if;
 select id into admin_id from public.profiles where role::text='admin' limit 1;
 select id into staff_id from public.profiles where role::text='barber' limit 1;
 select id,profile_id,name into barber,original_profile,original_name from public.barbers where active order by id limit 1;
 select s.id,round(s.price*100)::bigint into svc,sale_cents from public.services s join public.wcb_commission_rules cr on cr.scope='service' and cr.item_ref=s.id::text and cr.active where s.active and s.price>0 and not coalesce(s.price_on_request,false) and not coalesce(s.price_from,false) order by s.id limit 1;
 if admin_id is null or staff_id is null or barber is null or svc is null then raise exception 'precondicao_invalida';end if;
 perform set_config('request.jwt.claim.sub',admin_id::text,true);
 if (select count(*) from public.wcb_professionals_list())<>2 then raise exception 'auditoria_equipe';end if;
 if (select count(*) from public.wcb_fin_accounts)<>0 or (select count(*) from public.wcb_commands)<>0 or (select count(*) from public.wcb_cash_sessions)<>0 then raise exception 'precondicao_financeira';end if;
 perform public.wcb_save_supplier(supplier,'Homologação reversível',null,null,null,null,true);
 perform public.wcb_save_fin_account(payable,'pay','Despesa de teste','supplies',supplier,null,10000,d,d,'Ensaio');
 perform public.wcb_save_fin_account(receivable,'receive','Receita de teste','other_receipt',null,null,7000,d,d,'Ensaio');
 j:=public.wcb_fin_report(extract(year from d)::int,extract(month from d)::int);
 if (j->>'pending_pay_cents')::bigint<>10000 or (j->>'pending_receive_cents')::bigint<>7000 or (j->>'net_cents')::bigint<>0 then raise exception 'auditoria_aberto';end if;
 cash:=public.wcb_open_cash(gen_random_uuid(),10000);
 perform public.wcb_fin_settle(cash_pay,payable,3000,'cash',d,cash,'Ensaio');
 perform public.wcb_fin_settle(cash_pay,payable,3000,'cash',d,cash,'Ensaio');
 perform public.wcb_fin_settle(pix_pay,payable,2000,'pix',d,null,'Ensaio');
 perform public.wcb_fin_settle(pix_receive,receivable,6000,'pix',d,null,'Ensaio');
 perform public.wcb_fin_settle(cash_receive,receivable,1000,'cash',d,cash,'Ensaio');
 select * into r from public.wcb_fin_accounts_list() x where x.id=payable;
 if r.balance_cents<>5000 or r.paid_cents<>5000 or r.settlement_count<>2 or (public.wcb_cash_summary(cash)->>'expected_cents')::bigint<>8000 then raise exception 'auditoria_baixa';end if;
 rejected:=false;
 begin perform public.wcb_fin_settle(gen_random_uuid(),payable,5001,'pix',d,null,'Ensaio');exception when others then if sqlerrm='valor_acima_saldo' then rejected:=true;else raise;end if;end;
 if not rejected then raise exception 'auditoria_excesso';end if;
 rejected:=false;
 begin perform public.wcb_fin_cancel(payable,'Ensaio');exception when others then if sqlerrm='titulo_com_baixa' then rejected:=true;else raise;end if;end;
 if not rejected then raise exception 'auditoria_cancelamento';end if;
 rejected:=false;
 begin perform public.wcb_save_fin_account(payable,'pay','Despesa de teste','supplies',supplier,null,20000,d,d,'Ensaio');exception when others then if sqlerrm='titulo_bloqueado' then rejected:=true;else raise;end if;end;
 if not rejected then raise exception 'auditoria_edicao';end if;
 perform public.wcb_fin_reverse(cash_rev,cash_pay,'Ensaio revertido',cash);perform public.wcb_fin_reverse(cash_rev,cash_pay,'Ensaio revertido',cash);
 if (public.wcb_cash_summary(cash)->>'expected_cents')::bigint<>11000 or (select count(*) from public.wcb_cash_entries where cash_id=cash)<>3 then raise exception 'auditoria_estorno_caixa';end if;
 select * into r from public.wcb_fin_accounts_list() x where x.id=payable;
 if r.balance_cents<>8000 or r.paid_cents<>2000 then raise exception 'auditoria_estorno_saldo';end if;
 -- Real operation revenue and payout are included once, not through cash entries.
 perform public.wcb_open_command(command_test,null,barber,null);
 perform public.wcb_add_command_item(item_test,command_test,'service',svc,barber,1,0);
 perform public.wcb_close_command(command_test,cash,jsonb_build_array(jsonb_build_object('method','pix','amount_cents',sale_cents)));
 select id,amount_cents into event_id,commission_cents from public.wcb_commission_events where item_id=item_test;
 perform public.wcb_record_commission_payout(gen_random_uuid(),barber,array[event_id],'Ensaio');
 j:=public.wcb_fin_report(extract(year from d)::int,extract(month from d)::int);
 if (j->>'sales_cents')::bigint<>sale_cents or (j->>'other_receipts_cents')::bigint<>7000 or (j->>'expenses_cents')::bigint<>2000 or (j->>'payouts_cents')::bigint<>commission_cents or (j->>'net_cents')::bigint<>sale_cents+7000-2000-commission_cents or (j->>'pending_pay_cents')::bigint<>8000 or (j->>'pending_receive_cents')::bigint<>0 then raise exception 'auditoria_fluxo';end if;
 j:=public.wcb_fin_report(extract(year from d)::int,null);
 if (j->>'net_cents')::bigint<>sale_cents+7000-2000-commission_cents then raise exception 'auditoria_anual';end if;
 perform public.wcb_fin_reverse(pix_rev,pix_pay,'Ensaio revertido',null);
 perform public.wcb_fin_cancel(payable,'Ensaio revertido');
 select * into r from public.wcb_fin_accounts_list() x where x.id=payable;
 if r.balance_cents<>0 or r.status<>'cancelled' or r.paid_cents<>0 then raise exception 'auditoria_titulo_cancelado';end if;
 -- New professional is private/inactive and never changes the existing profile.
 perform public.wcb_save_professional(new_staff,'Homologação reversível',null,'#D4AF37',false,50);
 if exists(select 1 from public.barbers x where x.id=new_staff and (x.active or x.profile_id is not null)) or (select pct from public.barber_commission where barber_id=new_staff)<>50 then raise exception 'auditoria_rascunho';end if;
 rejected:=false;
 begin perform public.wcb_save_professional(new_staff,'Homologação reversível',null,'#D4AF37',true,null);exception when others then if sqlerrm='profissional_sem_acesso' then rejected:=true;else raise;end if;end;
 if not rejected then raise exception 'auditoria_ativacao';end if;
 rejected:=false;
 begin perform public.wcb_save_professional(gen_random_uuid(),original_name,null,'#D4AF37',false,null);exception when others then if sqlerrm='profissional_duplicado' then rejected:=true;else raise;end if;end;
 if not rejected or (select profile_id from public.barbers where id=barber) is distinct from original_profile then raise exception 'auditoria_identidade';end if;
 perform set_config('request.jwt.claim.sub',staff_id::text,true);
 rejected:=false;
 begin perform public.wcb_fin_report(extract(year from d)::int,null);exception when others then if sqlerrm='sem_permissao' then rejected:=true;else raise;end if;end;
 if not rejected then raise exception 'auditoria_permissao';end if;
end $$;
select 'financeiro_equipe_homologados' as status;
