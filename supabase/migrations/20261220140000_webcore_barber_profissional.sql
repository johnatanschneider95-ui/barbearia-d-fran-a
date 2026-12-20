begin;
-- The professional workspace is restricted to the active barber linked to the
-- authenticated account. It never exposes business-wide finance or stock costs.
create or replace function public.wcb_my_barber()
returns uuid language sql stable security definer set search_path='' as $$
 select b.id from public.barbers b join public.profiles p on p.id=b.profile_id
 where b.profile_id=auth.uid() and b.active and p.role::text='barber' limit 1
$$;
revoke all on function public.wcb_my_barber() from public,anon,authenticated;

create or replace function public.wcb_my_commissions(p_from date,p_to date,p_offset integer default 0)
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare b uuid:=public.wcb_my_barber(); result jsonb;
begin
 if b is null then raise exception 'sem_permissao';end if;
 if p_from is null or p_to is null or p_to<p_from or p_to-p_from>366 or p_offset is null or p_offset<0 then raise exception 'dados_invalidos';end if;
 with entries as (
  select e.id,c.number,e.earned_at,i.label,i.kind,i.quantity,e.base_cents,e.amount_cents,e.status,i.commission_mode,i.commission_pct,i.commission_fixed_cents,p.recorded_at as paid_at
  from public.wcb_commission_events e join public.wcb_command_items i on i.id=e.item_id
  join public.wcb_commands c on c.id=e.command_id left join public.wcb_commission_payouts p on p.id=e.payout_id
  where e.barber_id=b and c.status='closed'
  and e.earned_at>=(p_from::timestamp at time zone 'America/Sao_Paulo')
  and e.earned_at<((p_to+1)::timestamp at time zone 'America/Sao_Paulo')
 ), paged as (select * from entries order by earned_at desc,id desc limit 50 offset p_offset)
 select jsonb_build_object(
 'count',(select count(*) from entries),
 'sales_cents',coalesce((select sum(base_cents) from entries),0),
 'services_cents',coalesce((select sum(base_cents) from entries where kind='service'),0),
 'products_cents',coalesce((select sum(base_cents) from entries where kind='product'),0),
 'earned_cents',coalesce((select sum(amount_cents) from entries),0),
 'pending_cents',coalesce((select sum(amount_cents) from entries where status='pending'),0),
 'paid_cents',coalesce((select sum(amount_cents) from entries where status='paid'),0),
 'unconfigured',(select count(*) from entries where status='unconfigured'),
 'rows',coalesce((select jsonb_agg(to_jsonb(paged) order by earned_at desc,id desc) from paged),'[]'::jsonb)
 ) into result;
 return result;
end $$;

create or replace function public.wcb_my_command(p_command uuid)
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare b uuid:=public.wcb_my_barber(); c record;
begin
 if b is null then raise exception 'sem_permissao';end if;
 select cmd.id,cmd.number,cmd.status,cmd.opened_at,coalesce(cl.name,'Avulso') client_name
 into c from public.wcb_commands cmd left join public.clients cl on cl.id=cmd.client_id
 where cmd.id=p_command and cmd.barber_id=b;
 if not found then raise exception 'sem_permissao';end if;
 return to_jsonb(c)||jsonb_build_object('items',coalesce((
 select jsonb_agg(jsonb_build_object('id',i.id,'kind',i.kind,'label',i.label,'quantity',i.quantity,
 'unit_price_cents',i.unit_price_cents,'discount_cents',i.discount_cents,
 'commission_mode',i.commission_mode,'commission_pct',i.commission_pct,'commission_fixed_cents',i.commission_fixed_cents)
 order by i.created_at,i.id)
 from public.wcb_command_items i where i.command_id=c.id and i.barber_id=b and not i.voided
 ),'[]'::jsonb));
end $$;

create or replace function public.wcb_my_sale_catalog()
returns table(id uuid,name text,price_cents bigint,available bigint)
language sql stable security definer set search_path='' as $$
 select p.id,p.name,p.price_cents,p.on_hand from public.wcb_products p
 where public.wcb_my_barber() is not null and p.active and p.kind='sale'
 order by p.name
$$;

-- Reuse the central commission/item implementation, but allow staff to add
-- only their own items, at catalog price, to their own open command. No
-- privilege to alter discounts, change commissions, finalize or move money.
create or replace function public.wcb_add_command_item(p_id uuid,p_command uuid,p_kind text,p_item uuid,p_barber uuid,p_quantity integer,p_discount_cents bigint default 0)
returns uuid language plpgsql security definer set search_path='' as $$
declare c record; x record; r record; nm text; price bigint; prod_pct numeric; m text; pp numeric; fc bigint; src text;
begin
 if not public.wcb_is_admin() and (public.wcb_my_barber() is null or p_barber is distinct from public.wcb_my_barber() or p_discount_cents is distinct from 0::bigint) then raise exception 'sem_permissao'; end if;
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

revoke all on function public.wcb_my_commissions(date,date,integer),public.wcb_my_command(uuid),public.wcb_my_sale_catalog() from public,anon;
grant execute on function public.wcb_my_commissions(date,date,integer),public.wcb_my_command(uuid),public.wcb_my_sale_catalog() to authenticated;
notify pgrst,'reload schema';
commit;
