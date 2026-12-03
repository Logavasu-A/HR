\set ON_ERROR_STOP on
begin;
set local lock_timeout = '10s';

do $$
begin
    if current_database() <> 'hrms'
        or to_regclass('public.app_user') is null
        or to_regclass('hrms_rls.platform_role') is null
        or to_regclass('consolidation_archive.original_rows') is null then
        raise exception 'Expected the consolidated local HRMS database before the naming change';
    end if;
end;
$$;

alter schema public rename to hrms_core;
alter schema hrms_rls rename to hrms_security;
alter schema consolidation_archive rename to hrms_archive;
alter table hrms_core.app_user rename to company_user;
alter table hrms_security.platform_role rename to platform_roles;
alter table hrms_archive.original_rows rename to original_records;

-- Policies follow object IDs. SQL and PL/pgSQL function bodies can store names as text.
do $$
declare
    routine record;
    updated_definition text;
begin
    for routine in
        select pg_get_functiondef(p.oid) as definition
        from pg_proc p
        join pg_namespace n on n.oid = p.pronamespace
        join pg_language l on l.oid = p.prolang
        where n.nspname in ('hrms_core', 'hrms_security')
          and p.prokind = 'f'
          and l.lanname in ('sql', 'plpgsql')
    loop
        updated_definition := replace(routine.definition, 'public.', 'hrms_core.');
        updated_definition := replace(updated_definition, 'hrms_rls.', 'hrms_security.');
        updated_definition := replace(updated_definition, 'hrms_core.app_user', 'hrms_core.company_user');
        updated_definition := replace(updated_definition, 'hrms_security.platform_role', 'hrms_security.platform_roles');
        if updated_definition <> routine.definition then
            execute updated_definition;
        end if;
    end loop;
end;
$$;

commit;
