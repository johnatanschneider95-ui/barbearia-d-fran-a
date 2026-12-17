-- Run inside the same transaction as the reporting migration (remove its
-- outer begin/commit); no data mutations or fictitious production records.
do $$
declare a uuid; a_report jsonb; n_report jsonb; d_report jsonb; jan_report jsonb;
begin
 select id into strict a from public.profiles where role='admin' limit 1;
 perform set_config('request.jwt.claim.sub',a::text,true);
 if wcb_migration_private.report_cents('R$ -1.234,56')<>-123456 or
    wcb_migration_private.report_cents('R$ 0,00')<>0 or
    wcb_migration_private.report_cents('abc') is not null or
    wcb_migration_private.report_date('31/02/2026') is not null or
    wcb_migration_private.report_date('01/12/2026 11:00')<>date '2026-12-01' then raise exception 'parser inválido'; end if;
 a_report:=public.wcb_report_period(2026,null);
 n_report:=public.wcb_report_period(2026,11);
 d_report:=public.wcb_report_period(2026,12);
 jan_report:=public.wcb_report_period(2026,1);
 if a_report#>>'{historical,coverage}'<>'partial' or jan_report#>>'{historical,coverage}'<>'none' or
    jan_report#>>'{historical,series,0,revenue_cents}' is not null or
    jsonb_array_length(a_report#>'{historical,series}')<>12 or
    jsonb_array_length(d_report#>'{historical,series}')<>31 then raise exception 'cobertura incorreta';end if;
 if (a_report#>>'{historical,commands,revenue_cents}')::numeric <>
    (n_report#>>'{historical,commands,revenue_cents}')::numeric+(d_report#>>'{historical,commands,revenue_cents}')::numeric or
    (a_report#>>'{historical,commissions,total_cents}')::numeric <>
    (n_report#>>'{historical,commissions,total_cents}')::numeric+(d_report#>>'{historical,commissions,total_cents}')::numeric then
  raise exception 'totais mensais e anuais divergentes';
 end if;
 if has_function_privilege('anon','public.wcb_report_period(integer,integer)','execute') or
    not has_function_privilege('authenticated','public.wcb_report_period(integer,integer)','execute') then raise exception 'permissões incorretas';end if;
 begin
  perform public.wcb_report_period(2026,13);raise exception 'filtro inválido aceito';
 exception when invalid_parameter_value then null;end;
 perform set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000000',true);
 begin
  perform public.wcb_report_period(2026,null);raise exception 'acesso não gestor aceito';
 exception when insufficient_privilege then null;end;
 perform set_config('request.jwt.claim.sub',a::text,true);
end $$;
select 'relatorios_ok' as status,public.wcb_report_period(2026,null)#>>'{historical,coverage}' as cobertura,
 jsonb_array_length(public.wcb_report_period(2026,null)#>'{historical,series}') as meses,
 public.wcb_report_period(2026,null)#>>'{historical,commands,closed_count}' as comandas_fechadas,
 public.wcb_report_period(2026,null)#>>'{historical,commands,missing_amounts}' as comandas_sem_valor,
 public.wcb_report_period(2026,null)#>>'{historical,commissions,missing_amounts}' as comissoes_sem_valor,
 public.wcb_report_period(2026,null)#>>'{live,available}' as operacao_nova;
