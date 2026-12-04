\set ON_ERROR_STOP on
begin;
set local lock_timeout = '5s';
set local search_path = hrms_core, pg_catalog;
do $$
begin
    if current_database() <> 'hrms' or to_regprocedure('hrms_security.current_tenant()') is null then
        raise exception 'Expected the consolidated local HRMS database';
    end if;
end;
$$;
\ir ../src/resources/db/migration/V11__company_workflows.sql

do $$
declare
    relation text;
    condition text;
begin
    foreach relation in array array['approval_delegation', 'approval_reminder', 'employee_lifecycle', 'employee_lifecycle_task']
    loop
        condition := 'tenant_id = hrms_security.current_tenant()';
        if relation = 'employee_lifecycle' then
            condition := condition || ' and exists (select from hrms_core.employee e where e.id=employee_id and e.tenant_id=hrms_security.current_tenant())';
        elsif relation = 'employee_lifecycle_task' then
            condition := condition || ' and exists (select from hrms_core.employee_lifecycle l where l.id=lifecycle_id and l.tenant_id=hrms_security.current_tenant())';
        end if;
        execute format('alter table hrms_core.%I enable row level security', relation);
        execute format('alter table hrms_core.%I force row level security', relation);
        execute format('create policy workflow_scope on hrms_core.%I to hrms_isolation_app using (%s) with check (%s)',
            relation, condition, condition);
        execute format('grant select, insert, update on hrms_core.%I to hrms_isolation_app', relation);
    end loop;
end;
$$;
grant delete on approval_reminder to hrms_isolation_app;
commit;
