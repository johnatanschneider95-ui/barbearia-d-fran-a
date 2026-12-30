begin;
-- Post-visit invitations: off by default, no historic backfill, no automatic sends
-- without explicit client consent and private WhatsApp Cloud API configuration.
create extension if not exists pg_cron with schema pg_catalog;
-- Synchronous HTTPS is run by the cron worker, not by attendance triggers.
-- No access token or customer payload is persisted in an HTTP request table.
create extension if not exists http with schema extensions;

create table public.wcb_review_settings (
 singleton boolean primary key default true check(singleton),
 mode text not null default 'off' check(mode in ('off','manual','automatic')),
 review_url text not null default 'https://search.google.com/local/writereview?placeid=ChIJ05v6tSHd3JQR_dVapm0amZs'
 check(length(review_url) <= 1000 and review_url ~ '^https://(search[.]google[.]com/local/writereview[?]placeid=[A-Za-z0-9_-]+|g[.]page/r/[A-Za-z0-9_-]+/review|maps[.]app[.]goo[.]gl/[A-Za-z0-9_-]+)([?][A-Za-z0-9_=&%-]+)?$'),
 updated_at timestamptz not null default now()
);
alter table public.wcb_review_settings enable row level security;
insert into public.wcb_review_settings(singleton) values(true);

create table public.wcb_review_consents (
 client_id uuid primary key references public.clients(id) on delete cascade,
 authorized boolean not null, recorded_at timestamptz not null default now(),
 recorded_by uuid not null
);
alter table public.wcb_review_consents enable row level security;
create table public.wcb_review_queue (
 id uuid primary key default gen_random_uuid(),
 source_type text not null check(source_type in ('appointment','command')),
 source_id uuid not null,
 client_id uuid not null references public.clients(id) on delete cascade,
 mode text not null check(mode in ('manual','automatic')),
 status text not null default 'pending' check(status in ('pending','manual_opened','manual_sent','submitted','accepted','failed','uncertain','cancelled','expired')),
 completed_at timestamptz not null, due_at timestamptz not null,
 submitted_at timestamptz, finished_at timestamptz,
 provider_id text, result_code text,
 unique(source_type,source_id),
 check(due_at=completed_at+interval '1 hour')
);
alter table public.wcb_review_queue enable row level security;
create index wcb_review_queue_due on public.wcb_review_queue(due_at) where status='pending';
create index wcb_review_queue_client on public.wcb_review_queue(client_id,completed_at desc);
revoke all on public.wcb_review_settings,public.wcb_review_consents,public.wcb_review_queue from public,anon,authenticated;
-- RPCs only; staff and anonymous users cannot read this queue or change settings.
create or replace function public.wcb_review_phone(p_phone text)
returns text language sql immutable set search_path='' as $$
 select case when p ~ '^[1-9][0-9]{9,10}$' then '55'||p when p ~ '^55[1-9][0-9]{9,10}$' then p else null end
 from (select regexp_replace(coalesce(p_phone,''),'[^0-9]','','g') p) x
$$;
create or replace function public.wcb_review_api_ready()
returns boolean language sql stable security definer set search_path='' as $$
 select coalesce((select decrypted_secret ~ '^[0-9]{5,30}$' from vault.decrypted_secrets where name='wcb_review_phone_id'),false)
 and coalesce((select decrypted_secret ~ '^v[0-9]{1,2}[.][0-9]{1,2}$' from vault.decrypted_secrets where name='wcb_review_graph_version'),false)
 and coalesce((select length(btrim(decrypted_secret))>=20 from vault.decrypted_secrets where name='wcb_review_access_token'),false)
$$;
create or replace function public.wcb_review_settings_get()
returns jsonb language plpgsql stable security definer set search_path='' as $$
begin
 if not public.wcb_is_admin() then raise exception 'sem_permissao';end if;
 return (select jsonb_build_object('mode',mode,'review_url',review_url,'api_ready',public.wcb_review_api_ready(),'delay_minutes',60) from public.wcb_review_settings where singleton);
end $$;
create or replace function public.wcb_review_settings_set(p_mode text,p_url text)
returns void language plpgsql security definer set search_path='' as $$
declare old_mode text;
begin
 if not public.wcb_is_admin() then raise exception 'sem_permissao';end if;
 if p_mode is null or p_mode not in ('off','manual','automatic') or p_url is null or length(p_url)>1000 or p_url !~ '^https://(search[.]google[.]com/local/writereview[?]placeid=[A-Za-z0-9_-]+|g[.]page/r/[A-Za-z0-9_-]+/review|maps[.]app[.]goo[.]gl/[A-Za-z0-9_-]+)([?][A-Za-z0-9_=&%-]+)?$' then raise exception 'dados_invalidos';end if;
 perform pg_advisory_xact_lock(hashtextextended('wcb-reviews',0));
 if p_mode='automatic' and not public.wcb_review_api_ready() then raise exception 'api_whatsapp_pendente';end if;
 select mode into old_mode from public.wcb_review_settings where singleton for update;
 -- Switching modes never fires invitations accumulated in another mode.
 if p_mode<>old_mode then
  update public.wcb_review_queue set status='cancelled',finished_at=now(),result_code='mode_changed'
   where status in ('pending','manual_opened');
 end if;
 update public.wcb_review_settings set mode=p_mode,review_url=p_url,updated_at=now() where singleton;
end $$;

create or replace function public.wcb_review_consent_get(p_client uuid)
returns boolean language plpgsql stable security definer set search_path='' as $$
begin
 if not public.wcb_is_admin() then raise exception 'sem_permissao';end if;
 return coalesce((select authorized from public.wcb_review_consents where client_id=p_client),false);
end $$;
create or replace function public.wcb_review_client_search(p_query text)
returns table(id uuid,name text,phone_end text,authorized boolean)
language plpgsql stable security definer set search_path='' as $$
declare term text:=btrim(coalesce(p_query,'')); digits text:=regexp_replace(term,'[^0-9]','','g');
begin
 if not public.wcb_is_admin() then raise exception 'sem_permissao';end if;
 if length(term)<2 or length(term)>100 then return;end if;
 return query select c.id,c.name,right(regexp_replace(c.phone,'[^0-9]','','g'),4),coalesce(s.authorized,false)
 from public.clients c left join public.wcb_review_consents s on s.client_id=c.id
 where strpos(lower(c.name),lower(term))>0 or (length(digits)>=3 and strpos(regexp_replace(c.phone,'[^0-9]','','g'),digits)>0)
 order by c.name,c.id limit 30;
end $$;
create or replace function public.wcb_review_consent_set(p_client uuid,p_authorized boolean)
returns void language plpgsql security definer set search_path='' as $$
begin
 if not public.wcb_is_admin() then raise exception 'sem_permissao';end if;
 if p_authorized is null or not exists(select 1 from public.clients where id=p_client) then raise exception 'dados_invalidos';end if;
 perform pg_advisory_xact_lock(hashtextextended('wcb-reviews',0));
 insert into public.wcb_review_consents(client_id,authorized,recorded_by)
 values(p_client,p_authorized,auth.uid()) on conflict(client_id) do update
 set authorized=excluded.authorized,recorded_by=excluded.recorded_by,recorded_at=now();
 if not p_authorized then
  update public.wcb_review_queue set status='cancelled',finished_at=now(),result_code='consent_revoked'
   where client_id=p_client and status in ('pending','manual_opened');
 end if;
end $$;
-- Only actual completion of a service, never old appointments, no-shows or products alone.
create or replace function public.wcb_review_enqueue(p_kind text,p_source uuid,p_client uuid)
returns void language plpgsql security definer set search_path='' as $$
declare m text; t timestamptz:=clock_timestamp();
begin
 if p_client is null then return;end if;
 perform pg_advisory_xact_lock(hashtextextended('wcb-reviews',0));
 select mode into m from public.wcb_review_settings where singleton;
 if m not in ('manual','automatic') then return;end if;
 if not exists(select 1 from public.wcb_review_consents x join public.clients c on c.id=x.client_id where c.id=p_client and x.authorized and public.wcb_review_phone(c.phone) is not null) then return;end if;
 -- At most one invitation per customer per rolling 24 hours (regardless of professional).
 if exists(select 1 from public.wcb_review_queue where client_id=p_client and completed_at>t-interval '24 hours' and status not in ('cancelled','expired')) then return;end if;
 insert into public.wcb_review_queue(source_type,source_id,client_id,mode,completed_at,due_at)
 values(p_kind,p_source,p_client,m,t,t+interval '1 hour') on conflict(source_type,source_id) do nothing;
end $$;
create or replace function public.wcb_review_on_appt()
returns trigger language plpgsql security definer set search_path='' as $$
begin
 if new.status='completed' and old.status is distinct from new.status then
  perform public.wcb_review_enqueue('appointment',new.id,new.client_id);
 elsif old.status='completed' and new.status is distinct from old.status then
  perform pg_advisory_xact_lock(hashtextextended('wcb-reviews',0));
  update public.wcb_review_queue set status='cancelled',finished_at=now(),result_code='visit_reopened' where source_type='appointment' and source_id=new.id and status in ('pending','manual_opened');
 end if;
 return new;
end $$;
create trigger wcb_review_appt_completed after update of status on public.appointments for each row execute function public.wcb_review_on_appt();
create or replace function public.wcb_review_on_command()
returns trigger language plpgsql security definer set search_path='' as $$
begin
 if new.status='closed' and old.status='open' and new.appointment_id is null and
  exists(select 1 from public.wcb_command_items where command_id=new.id and kind='service' and not voided) then
  perform public.wcb_review_enqueue('command',new.id,new.client_id);
 end if;
 return new;
end $$;
create trigger wcb_review_command_completed after update of status on public.wcb_commands for each row execute function public.wcb_review_on_command();
create or replace function public.wcb_review_visit_valid(p_kind text,p_source uuid,p_client uuid)
returns boolean language sql stable security definer set search_path='' as $$
 select case when p_kind='appointment' then exists(select 1 from public.appointments a where a.id=p_source and a.client_id=p_client and a.status='completed')
 when p_kind='command' then exists(select 1 from public.wcb_commands c where c.id=p_source and c.client_id=p_client and c.status='closed' and c.appointment_id is null and exists(select 1 from public.wcb_command_items i where i.command_id=c.id and i.kind='service' and not i.voided)) else false end
$$;
create or replace function public.wcb_review_queue_list()
returns table(id uuid,client_name text,completed_at timestamptz,due_at timestamptz,mode text,status text,result_code text)
language plpgsql stable security definer set search_path='' as $$
begin
 if not public.wcb_is_admin() then raise exception 'sem_permissao';end if;
 return query select q.id,c.name,q.completed_at,q.due_at,q.mode,q.status,q.result_code
 from public.wcb_review_queue q join public.clients c on c.id=q.client_id order by q.completed_at desc limit 200;
end $$;
-- Manual mode opens a prewritten message only when due. It is never counted as
-- sent until the administrator explicitly confirms after using WhatsApp.
create or replace function public.wcb_review_manual_open(p_id uuid)
returns jsonb language plpgsql security definer set search_path='' as $$
declare q record; c record; url text;
begin
 if not public.wcb_is_admin() then raise exception 'sem_permissao';end if;
 perform pg_advisory_xact_lock(hashtextextended('wcb-reviews',0));
 select * into q from public.wcb_review_queue where id=p_id for update;
 if not found or q.mode<>'manual' or q.status not in ('pending','manual_opened') or q.due_at>now() or q.due_at<now()-interval '48 hours' or not public.wcb_review_visit_valid(q.source_type,q.source_id,q.client_id) or not exists(select 1 from public.wcb_review_consents where client_id=q.client_id and authorized) then raise exception 'convite_indisponivel';end if;
 select review_url into url from public.wcb_review_settings where singleton and mode='manual';
 if url is null then raise exception 'convite_indisponivel';end if;
 select name,public.wcb_review_phone(phone) phone into c from public.clients where id=q.client_id;
 if c.phone is null then raise exception 'convite_indisponivel';end if;
 update public.wcb_review_queue set status='manual_opened' where id=p_id;
 return jsonb_build_object('name',c.name,'phone',c.phone,'review_url',url);
end $$;
create or replace function public.wcb_review_manual_confirm(p_id uuid)
returns void language plpgsql security definer set search_path='' as $$
begin
 if not public.wcb_is_admin() then raise exception 'sem_permissao';end if;
 perform pg_advisory_xact_lock(hashtextextended('wcb-reviews',0));
 update public.wcb_review_queue set status='manual_sent',finished_at=now(),result_code='manual_confirmed' where id=p_id and status='manual_opened';
 if not found then raise exception 'convite_indisponivel';end if;
end $$;

-- Claim before the network call in a separate committed transaction. If the
-- process crashes/timeouts after claiming, it will NOT send the invite again.
create or replace function public.wcb_review_claim()
returns uuid language plpgsql security definer set search_path='' as $$
declare cfg record; q record;
begin
 if not pg_try_advisory_xact_lock(hashtextextended('wcb-reviews',0)) then return null;end if;
 update public.wcb_review_queue set status='uncertain',finished_at=now(),result_code='no_response'
 where status='submitted' and submitted_at<now()-interval '15 minutes';
 update public.wcb_review_queue set status='expired',finished_at=now(),result_code='past_window'
 where status='pending' and due_at<now()-interval '48 hours';
 select * into cfg from public.wcb_review_settings where singleton;
 if cfg.mode<>'automatic' or not public.wcb_review_api_ready() then return null;end if;
 for q in select x.*,public.wcb_review_phone(c.phone) phone,coalesce(s.authorized,false) authorized
  from public.wcb_review_queue x join public.clients c on c.id=x.client_id left join public.wcb_review_consents s on s.client_id=x.client_id
  where x.status='pending' and x.mode='automatic' and x.due_at<=now() order by x.due_at limit 20 for update of x skip locked
 loop
  if not q.authorized or q.phone is null or not public.wcb_review_visit_valid(q.source_type,q.source_id,q.client_id) then
   update public.wcb_review_queue set status='cancelled',finished_at=now(),result_code='no_longer_eligible' where id=q.id;continue;
  end if;
  update public.wcb_review_queue set status='submitted',submitted_at=now() where id=q.id;
  return q.id;
 end loop;
 return null;
end $$;

-- Credentials are accessed only in this trusted worker and passed in memory.
-- Accepting a request is not the same as delivery or reading a message.
create or replace function public.wcb_review_send(p_id uuid)
returns void language plpgsql security definer set search_path='' as $$
declare cfg record; q record; token text; phoneid text; ver text; payload jsonb; resp record; response_id text;
begin
 perform pg_advisory_xact_lock(hashtextextended('wcb-reviews',0));
 select x.*,c.name,public.wcb_review_phone(c.phone) phone,coalesce(s.authorized,false) authorized into q
 from public.wcb_review_queue x join public.clients c on c.id=x.client_id left join public.wcb_review_consents s on s.client_id=x.client_id where x.id=p_id for update of x;
 if not found or q.status<>'submitted' or q.mode<>'automatic' or q.submitted_at<now()-interval '2 minutes' then return;end if;
 select * into cfg from public.wcb_review_settings where singleton;
 if cfg.mode<>'automatic' or not public.wcb_review_api_ready() or not q.authorized or q.phone is null or not public.wcb_review_visit_valid(q.source_type,q.source_id,q.client_id) then
  update public.wcb_review_queue set status='cancelled',finished_at=now(),result_code='no_longer_eligible' where id=p_id;return;
 end if;
 select decrypted_secret into token from vault.decrypted_secrets where name='wcb_review_access_token';
 select decrypted_secret into phoneid from vault.decrypted_secrets where name='wcb_review_phone_id';
 select decrypted_secret into ver from vault.decrypted_secrets where name='wcb_review_graph_version';
 payload:=jsonb_build_object('messaging_product','whatsapp','recipient_type','individual','to',q.phone,'type','template',
  'template',jsonb_build_object('name','wcb_avaliacao_pos_atendimento','language',jsonb_build_object('code','pt_BR'),
   'components',jsonb_build_array(jsonb_build_object('type','body','parameters',jsonb_build_array(
    jsonb_build_object('type','text','text',coalesce(nullif(split_part(btrim(q.name),' ',1),''),'cliente')),
    jsonb_build_object('type','text','text',cfg.review_url))))));
 begin
  select * into resp from extensions.http(('POST','https://graph.facebook.com/'||ver||'/'||phoneid||'/messages',
   array[extensions.http_header('Authorization','Bearer '||token)],'application/json',payload::text)::extensions.http_request);
  response_id:=null;
  if resp.status between 200 and 299 then
   begin response_id:=(resp.content::jsonb #>> '{messages,0,id}');exception when others then response_id:=null;end;
  end if;
  if response_id is not null and length(response_id)>0 then
   update public.wcb_review_queue set status='accepted',provider_id=left(response_id,400),finished_at=now(),result_code='meta_accepted' where id=p_id;
  elsif resp.status between 400 and 499 then
   update public.wcb_review_queue set status='failed',finished_at=now(),result_code='http_'||resp.status where id=p_id;
  else
   update public.wcb_review_queue set status='uncertain',finished_at=now(),result_code='unconfirmed' where id=p_id;
  end if;
 exception when others then
  -- A timeout can occur after provider acceptance: never replay automatically.
  update public.wcb_review_queue set status='uncertain',finished_at=now(),result_code='unconfirmed' where id=p_id;
 end;
end $$;

-- Cron runs the procedure as its database owner. Each claim is committed BEFORE
-- transmission so an uncertain response never causes an automatic duplicate.
create or replace procedure public.wcb_review_tick()
language plpgsql security invoker as $$
declare q uuid; i integer;
begin
 for i in 1..5 loop
  q:=public.wcb_review_claim();
  commit;
  exit when q is null;
  perform public.wcb_review_send(q);
  commit;
 end loop;
end $$;
revoke all on procedure public.wcb_review_tick() from public,anon,authenticated;
revoke all on function public.wcb_review_phone(text),public.wcb_review_api_ready(),public.wcb_review_enqueue(text,uuid,uuid),public.wcb_review_on_appt(),public.wcb_review_on_command(),public.wcb_review_visit_valid(text,uuid,uuid),public.wcb_review_claim(),public.wcb_review_send(uuid) from public,anon,authenticated;
revoke all on function public.wcb_review_settings_get(),public.wcb_review_settings_set(text,text),public.wcb_review_consent_get(uuid),public.wcb_review_client_search(text),public.wcb_review_consent_set(uuid,boolean),public.wcb_review_queue_list(),public.wcb_review_manual_open(uuid),public.wcb_review_manual_confirm(uuid) from public,anon,authenticated;
grant execute on function public.wcb_review_settings_get(),public.wcb_review_settings_set(text,text),public.wcb_review_consent_get(uuid),public.wcb_review_client_search(text),public.wcb_review_consent_set(uuid,boolean),public.wcb_review_queue_list(),public.wcb_review_manual_open(uuid),public.wcb_review_manual_confirm(uuid) to authenticated;
select cron.schedule('wcb-review-post-visit','* * * * *','call public.wcb_review_tick();');
notify pgrst,'reload schema';
commit;
