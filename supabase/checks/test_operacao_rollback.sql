-- TEST FIXTURES ONLY. Append inside an enclosing transaction containing the
-- three migrations with their outer begin/commit removed. End with ROLLBACK.
-- Requires live-equivalent profiles (one admin) and an active barber. Does not
-- insert/update any existing legacy tables, and never charges or transfers money.
do $$
declare v_admin_id uuid; v_barber_id uuid; v_product_id uuid:=gen_random_uuid(); v_cash_id uuid:=gen_random_uuid();
 v_command_id uuid:=gen_random_uuid(); v_item_id uuid:=gen_random_uuid(); v_payout_id uuid:=gen_random_uuid();
 v_event_id uuid; v_batch_id uuid; v_expected bigint; v_result jsonb; cents bigint; summary jsonb; rejected boolean:=false;
begin
 select id into v_admin_id from public.profiles where role='admin' limit 1;
 select id into v_barber_id from public.barbers where active limit 1;
 if v_admin_id is null or v_barber_id is null then raise exception 'fixture_admin_ou_profissional_ausente'; end if;
 -- Simulate a request identity within this SQL transaction only.
 perform set_config('request.jwt.claim.sub',v_admin_id::text,true);
 if not public.wcb_is_admin() then raise exception 'admin_nao_reconhecido'; end if;
 if has_table_privilege('anon','public.wcb_commands','SELECT') or has_function_privilege('anon','public.wcb_close_command(uuid,uuid,jsonb)','EXECUTE') or has_table_privilege('authenticated','public.wcb_command_payments','INSERT') then raise exception 'permissao_excessiva'; end if;
 select count(*) into v_expected from wcb_migration_private.appbarber_snapshot where dataset='products';
 if v_expected>0 then
 if (select count(*) from public.wcb_snapshot_history('products',0,1))<>1 then raise exception 'historico_indisponivel'; end if;
 v_batch_id:=public.wcb_stage_private_products();
 if v_batch_id<>public.wcb_stage_private_products() then raise exception 'lote_duplicado'; end if;
 v_result:=public.wcb_apply_products(v_batch_id);
 if coalesce((v_result->>'applied')::bigint,0)<>v_expected or coalesce((v_result->>'review')::bigint,0)<>0 then raise exception 'catalogo_requer_revisao'; end if;
 end if;
 insert into public.wcb_products(id,name,brand,kind,price_cents,commission_pct,on_hand) values(v_product_id,'TESTE ROLLBACK','Teste','sale',4990,10,6);
 perform public.wcb_open_cash(v_cash_id,10000);
 perform public.wcb_open_command(v_command_id,null,v_barber_id,null);
 perform public.wcb_add_command_item(v_item_id,v_command_id,'product',v_product_id,v_barber_id,2,980);
 -- Repeating the same command-item request must not duplicate it.
 perform public.wcb_add_command_item(v_item_id,v_command_id,'product',v_product_id,v_barber_id,2,980);
 begin
 perform public.wcb_close_command(v_command_id,v_cash_id,'[{"method":"cash","amount_cents":8999}]'::jsonb);
 exception when others then if SQLERRM='pagamento_divergente' then rejected:=true; else raise; end if;
 end;
 if not rejected or (select on_hand from public.wcb_products where id=v_product_id)<>6 then raise exception 'pagamento_invalido_nao_bloqueado'; end if;
 cents:=public.wcb_close_command(v_command_id,v_cash_id,'[{"method":"cash","amount_cents":5000},{"method":"pix","amount_cents":4000}]'::jsonb);
 if cents<>9000 then raise exception 'total_incorreto'; end if;
 perform public.wcb_close_command(v_command_id,v_cash_id,'[]'::jsonb);
 if (select on_hand from public.wcb_products where id=v_product_id)<>4 or (select count(*) from public.wcb_stock_movements where product_id=v_product_id)<>1 then raise exception 'estoque_duplicado'; end if;
 if (select count(*) from public.wcb_command_payments where command_id=v_command_id)<>2 then raise exception 'pagamento_duplicado'; end if;
 select id into v_event_id from public.wcb_commission_events e where e.item_id=v_item_id and e.amount_cents=900 and e.status='pending';
 if v_event_id is null then raise exception 'comissao_incorreta'; end if;
 perform public.wcb_record_cash_entry(gen_random_uuid(),v_cash_id,'in',500,'TESTE ROLLBACK');
 perform public.wcb_record_cash_entry(gen_random_uuid(),v_cash_id,'out',1500,'TESTE ROLLBACK');
 summary:=public.wcb_cash_summary(v_cash_id);
 if (summary->>'expected_cents')::bigint<>14000 or (summary->>'sales_cents')::bigint<>9000 then raise exception 'saldo_incorreto'; end if;
 if public.wcb_close_cash(v_cash_id,14000)<>0 then raise exception 'diferenca_incorreta'; end if;
 if public.wcb_record_commission_payout(v_payout_id,v_barber_id,array[v_event_id],'TESTE ROLLBACK')<>900 then raise exception 'acerto_incorreto'; end if;
 if public.wcb_record_commission_payout(v_payout_id,v_barber_id,array[v_event_id],'TESTE ROLLBACK')<>900 then raise exception 'acerto_idempotencia'; end if;
 perform set_config('request.jwt.claim.sub',gen_random_uuid()::text,true);
 rejected:=false;
 begin perform public.wcb_open_cash(gen_random_uuid(),0);
 exception when others then if SQLERRM='sem_permissao' then rejected:=true; else raise; end if; end;
 if not rejected then raise exception 'nao_admin_nao_bloqueado'; end if;
 rejected:=false;
 begin perform public.wcb_snapshot_history('clients',0,1);
 exception when others then if SQLERRM='sem_permissao' then rejected:=true; else raise; end if; end;
 if not rejected then raise exception 'historico_nao_admin_nao_bloqueado'; end if;
 perform set_config('request.jwt.claim.sub',v_admin_id::text,true);
end $$;
-- If assertions succeeded, the enclosing runner should ROLLBACK, then verify
-- no new operational objects or fixture rows persist. Never add COMMIT here.
