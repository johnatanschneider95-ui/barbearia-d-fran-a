-- Run as the database owner in the Supabase SQL Editor. Read-only, aggregates
-- only; never copy private snapshot rows to the repository or share them publicly.
select dataset, count(*) as records, min(captured_at) as first_capture,
       max(captured_at) as last_capture
from wcb_migration_private.appbarber_snapshot group by dataset order by dataset;

select role_name,
 has_schema_privilege(role_name,'wcb_migration_private','USAGE') as schema_access,
 has_table_privilege(role_name,'wcb_migration_private.appbarber_snapshot','SELECT') as select_access
from (values ('anon'),('authenticated')) roles(role_name);

select 'clients' as existing_table,count(*) as records from public.clients
union all select 'services',count(*) from public.services
union all select 'barbers',count(*) from public.barbers
union all select 'appointments',count(*) from public.appointments
union all select 'payments',count(*) from public.payments
union all select 'barber_commission',count(*) from public.barber_commission;

-- Initial candidate matches only; normalized phones can be shared among clients.
-- Do not merge automatically or infer WhatsApp marketing opt-in from a phone.
select 'client_phone_candidates' as metric,count(*) as records
from wcb_migration_private.appbarber_snapshot s
where s.dataset='clients' and exists (
 select 1 from public.clients c
 where length(regexp_replace(coalesce(c.phone,''),'[^0-9]','','g'))>=10
 and right(regexp_replace(c.phone,'[^0-9]','','g'),11)=right(regexp_replace(s.payload->>'phone','[^0-9]','','g'),11)
)
union all
select 'service_exact_name_candidates',count(*) from wcb_migration_private.appbarber_snapshot s
where s.dataset='services' and exists(select 1 from public.services t where lower(trim(t.name))=lower(trim(s.payload->>'name')));
