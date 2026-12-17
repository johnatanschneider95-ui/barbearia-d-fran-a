-- D'França / WebCore Barber PRO: additive migration, review against live schema
-- and run in a database test branch first. Does not alter existing tables.
begin;
create or replace function public.wcb_is_admin() returns boolean
language sql stable security definer set search_path = ''
as $$ select exists (select 1 from public.profiles p where p.id=auth.uid() and p.role::text='admin'); $$;
revoke all on function public.wcb_is_admin() from public, anon;
grant execute on function public.wcb_is_admin() to authenticated;

create table public.wcb_products (
 id uuid primary key default gen_random_uuid(),
 name text not null check(length(btrim(name)) between 1 and 200),
 category text, brand text, sku text, source_id text,
 kind text not null default 'sale' check(kind in ('sale','internal')),
 price_cents bigint not null check(price_cents>=0),
 cost_cents bigint check(cost_cents>=0),
 commission_pct numeric(7,4) check(commission_pct between 0 and 100),
 on_hand bigint check(on_hand>=0), -- NULL = opening stock not yet reconciled
 active boolean not null default true,
 created_at timestamptz not null default now()
);
alter table public.wcb_products enable row level security;
create unique index wcb_products_sku_uq on public.wcb_products(lower(btrim(sku))) where nullif(btrim(sku),'') is not null;
create unique index wcb_products_source_uq on public.wcb_products(source_id) where source_id is not null;
create table public.wcb_stock_movements (
 id uuid primary key default gen_random_uuid(),
 request_id uuid not null unique,
 product_id uuid not null references public.wcb_products(id),
 kind text not null check(kind in ('in','out','count')),
 quantity bigint not null check(quantity>=0 and (kind='count' or quantity>0)),
 previous_stock bigint, resulting_stock bigint not null check(resulting_stock>=0),
 note text not null check(length(btrim(note)) between 1 and 500),
 actor uuid not null, created_at timestamptz not null default now()
);
alter table public.wcb_stock_movements enable row level security;
create table public.wcb_commission_rules (
 id uuid primary key default gen_random_uuid(),
 barber_ref text, -- existing barbers.id stored as text to avoid assuming its type
 scope text not null check(scope in ('general','service','product','package','subscription')),
 item_ref text,
 mode text not null check(mode in ('pct','fixed')),
 percentage numeric(7,4) check(percentage between 0 and 100),
 fixed_cents bigint check(fixed_cents>=0),
 effective_from date not null,
 active boolean not null default true, created_at timestamptz not null default now(),
 check((scope='general' and item_ref is null) or (scope<>'general' and item_ref is not null and length(btrim(item_ref))>0)),
 check((mode='pct' and percentage is not null and fixed_cents is null) or (mode='fixed' and fixed_cents is not null and percentage is null))
);
alter table public.wcb_commission_rules enable row level security;
create unique index wcb_commission_rule_uq on public.wcb_commission_rules(coalesce(barber_ref,''),scope,coalesce(item_ref,''),effective_from) where active;
create table public.wcb_import_batches (
 id uuid primary key default gen_random_uuid(), dataset text not null check(dataset in (
 'products','services','professionals','commissions','clients','appointments','commands','cash','finance','packages','subscriptions','loyalty','suppliers','settings')),
 filename text not null check(length(filename) between 1 and 255),
 file_sha256 text not null check(file_sha256 ~ '^[0-9a-f]{64}$'),
 source text not null default 'appbarber',
 state text not null default 'staged' check(state in ('staged','applied','review')),
 record_count integer not null check(record_count between 1 and 5000),
 created_by uuid not null, created_at timestamptz not null default now(),
 unique(source,dataset,file_sha256)
);
alter table public.wcb_import_batches enable row level security;
create table public.wcb_import_rows (
 id uuid primary key default gen_random_uuid(), batch_id uuid not null references public.wcb_import_batches(id),
 row_number integer not null check(row_number>0),
 payload jsonb not null check(jsonb_typeof(payload)='object'),
 normalized jsonb,
 state text not null default 'staged' check(state in ('staged','applied','review')),
 resolution text,
 target_id uuid,
 unique(batch_id,row_number)
);
alter table public.wcb_import_rows enable row level security;
create index wcb_import_rows_batch on public.wcb_import_rows(batch_id);
create index wcb_stock_movements_product on public.wcb_stock_movements(product_id,created_at desc);
-- No anonymous access. The management panel uses the existing authenticated
-- user's access token. RLS, not the browser UI, determines access.
do $$
declare t text;
begin
 foreach t in array array['wcb_products','wcb_stock_movements','wcb_commission_rules','wcb_import_batches','wcb_import_rows'] loop
  execute format('alter table public.%I enable row level security',t);
  execute format('revoke all on public.%I from public, anon, authenticated',t);
  execute format('grant select on public.%I to authenticated',t);
  execute format('create policy wcb_admin_read on public.%I for select to authenticated using (public.wcb_is_admin())',t);
 end loop;
end $$;
grant insert(name,category,brand,sku,kind,price_cents,cost_cents,commission_pct,active) on public.wcb_products to authenticated;
grant update(name,category,brand,sku,kind,price_cents,cost_cents,commission_pct,active) on public.wcb_products to authenticated;
create policy wcb_admin_product_insert on public.wcb_products for insert to authenticated with check(public.wcb_is_admin());
create policy wcb_admin_product_update on public.wcb_products for update to authenticated using(public.wcb_is_admin()) with check(public.wcb_is_admin());
grant insert(barber_ref,scope,item_ref,mode,percentage,fixed_cents,effective_from,active) on public.wcb_commission_rules to authenticated;
grant update(active) on public.wcb_commission_rules to authenticated;
create policy wcb_admin_rule_insert on public.wcb_commission_rules for insert to authenticated with check(public.wcb_is_admin());
create policy wcb_admin_rule_update on public.wcb_commission_rules for update to authenticated using(public.wcb_is_admin()) with check(public.wcb_is_admin());

-- Stock is changed only through a single transaction with a ledger record,
-- row lock and idempotent request UUID. Unknown stock requires inventory count.
create or replace function public.wcb_record_stock(p_product_id uuid,p_kind text,p_quantity bigint,p_note text,p_request_id uuid)
returns uuid language plpgsql security definer set search_path='' as $$
declare old_stock bigint; new_stock bigint; movement uuid;
begin
 if not public.wcb_is_admin() then raise exception 'sem_permissao'; end if;
 if p_kind not in ('in','out','count') or p_quantity is null or p_quantity<0 or (p_kind<>'count' and p_quantity=0)
 or nullif(btrim(p_note),'') is null or p_request_id is null then raise exception 'dados_invalidos'; end if;
 select on_hand into old_stock from public.wcb_products where id=p_product_id and active for update;
 if not found then raise exception 'produto_invalido'; end if;
 select id into movement from public.wcb_stock_movements where request_id=p_request_id and product_id=p_product_id;
 if found then return movement; end if;
 if old_stock is null and p_kind<>'count' then raise exception 'estoque_requer_contagem'; end if;
 new_stock:=case when p_kind='count' then p_quantity when p_kind='in' then old_stock+p_quantity else old_stock-p_quantity end;
 if new_stock<0 then raise exception 'estoque_insuficiente'; end if;
 insert into public.wcb_stock_movements(request_id,product_id,kind,quantity,previous_stock,resulting_stock,note,actor)
 values(p_request_id,p_product_id,p_kind,p_quantity,old_stock,new_stock,p_note,auth.uid()) returning id into movement;
 update public.wcb_products set on_hand=new_stock where id=p_product_id;
 return movement;
end $$;
revoke all on function public.wcb_record_stock(uuid,text,bigint,text,uuid) from public,anon;
grant execute on function public.wcb_record_stock(uuid,text,bigint,text,uuid) to authenticated;

-- Staging is deliberately separate from production records. Each upload is
-- private and idempotent for the same file + dataset. No secrets or card/CPF
-- columns should be included in an export prepared for this migration.
create or replace function public.wcb_stage_import(p_dataset text,p_filename text,p_sha text,p_rows jsonb)
returns uuid language plpgsql security definer set search_path='' as $$
declare b uuid; n integer;
begin
 if not public.wcb_is_admin() then raise exception 'sem_permissao'; end if;
 if jsonb_typeof(p_rows) is distinct from 'array' then raise exception 'dados_invalidos'; end if;
 n:=jsonb_array_length(p_rows);
 if n not between 1 and 5000 or octet_length(p_rows::text)>5000000 then raise exception 'lote_invalido'; end if;
 if exists(select 1 from jsonb_array_elements(p_rows) a where jsonb_typeof(a->'payload') is distinct from 'object')
 then raise exception 'dados_invalidos'; end if;
 if exists(select 1 from jsonb_array_elements(p_rows) a cross join lateral jsonb_object_keys(a->'payload') k(key)
 where lower(k.key) ~ '(senha|password|token|cvv|cvc|segredo|secret|cpf|passaporte|anamnese|chave.api|n[uú]mero.*cart[aã]o|card.number)')
 then raise exception 'coluna_restrita'; end if;
 insert into public.wcb_import_batches(dataset,filename,file_sha256,record_count,created_by) values(p_dataset,p_filename,p_sha,n,auth.uid())
 on conflict(source,dataset,file_sha256) do nothing returning id into b;
 if b is null then
  select id into b from public.wcb_import_batches where source='appbarber' and dataset=p_dataset and file_sha256=p_sha;
  return b;
 end if;
 insert into public.wcb_import_rows(batch_id,row_number,payload,normalized)
 select b,ord::int,record->'payload',case when jsonb_typeof(record->'normalized')='object' then record->'normalized' else null end
 from jsonb_array_elements(p_rows) with ordinality t(record,ord);
 return b;
end $$;
revoke all on function public.wcb_stage_import(text,text,text,jsonb) from public,anon;
grant execute on function public.wcb_stage_import(text,text,text,jsonb) to authenticated;

-- Apply only reviewed product batches; existing catalog rows never overwritten.
-- Other datasets remain staged until their live-table mappings are verified.
create or replace function public.wcb_apply_products(p_batch uuid)
returns jsonb language plpgsql security definer set search_path='' as $$
declare r record; b record; n jsonb; p uuid; cnt bigint; ok integer:=0; review integer:=0; movement_id uuid;
begin
 if not public.wcb_is_admin() then raise exception 'sem_permissao'; end if;
 select * into b from public.wcb_import_batches where id=p_batch for update;
 if not found or b.dataset<>'products' or b.state<>'staged' then raise exception 'lote_invalido'; end if;
 -- Serialize product imports, including name-only deduplication.
 perform pg_advisory_xact_lock(76417901);
 for r in select * from public.wcb_import_rows where batch_id=p_batch order by row_number loop
  n:=r.normalized;
  if n is null then
   update public.wcb_import_rows set state='review',resolution='Mapeamento de produto ausente ou inválido' where id=r.id; review:=review+1; continue;
  end if;
  begin
   if exists(select 1 from public.wcb_products x where lower(btrim(x.name))=lower(btrim(n->>'name')) or
    (nullif(n->>'source_id','') is not null and x.source_id=n->>'source_id') or
    (nullif(n->>'sku','') is not null and lower(btrim(x.sku))=lower(btrim(n->>'sku')))) then
     update public.wcb_import_rows set state='review',resolution='Possível duplicado — não sobrescrito' where id=r.id; review:=review+1; continue;
   end if;
   cnt:=(n->>'initial_stock')::bigint;
   insert into public.wcb_products(name,category,brand,sku,source_id,kind,price_cents,cost_cents,commission_pct,on_hand)
   values(n->>'name',nullif(n->>'category',''),nullif(n->>'brand',''),nullif(n->>'sku',''),nullif(n->>'source_id',''),coalesce(nullif(n->>'kind',''),'sale'),(n->>'price_cents')::bigint,(n->>'cost_cents')::bigint,(n->>'commission_pct')::numeric,cnt)
   returning id into p;
   if cnt is not null then
    insert into public.wcb_stock_movements(request_id,product_id,kind,quantity,previous_stock,resulting_stock,note,actor)
    values(r.id,p,'count',cnt,null,cnt,'Saldo inicial importado; conferir com estoque físico',auth.uid());
   end if;
   update public.wcb_import_rows set state='applied',target_id=p where id=r.id;
   ok:=ok+1;
  exception when check_violation or not_null_violation or unique_violation or invalid_text_representation or numeric_value_out_of_range then
   update public.wcb_import_rows set state='review',resolution='Dados inválidos ou conflitantes — não importado' where id=r.id;
   review:=review+1;
  end;
 end loop;
 update public.wcb_import_batches set state=case when review>0 then 'review' else 'applied' end where id=p_batch;
 return jsonb_build_object('applied',ok,'review',review);
end $$;
revoke all on function public.wcb_apply_products(uuid) from public,anon;
grant execute on function public.wcb_apply_products(uuid) to authenticated;
commit;
