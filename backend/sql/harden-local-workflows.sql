\set ON_ERROR_STOP on
begin;
set local lock_timeout = '5s';
set local search_path = hrms_core, pg_catalog;

do $$
begin
    if current_database() <> 'hrms' or to_regclass('hrms_core.approval_delegation') is null
       or to_regprocedure('hrms_security.current_tenant()') is null then
        raise exception 'Expected the local HRMS database with the V11 workflow tables installed';
    end if;
end;
$$;

\ir ../src/resources/db/migration/V12__harden_workflow_records.sql

revoke insert, update on approval_delegation, employee_lifecycle, employee_lifecycle_task from hrms_isolation_app;
revoke update on approval_reminder from hrms_isolation_app;
grant insert (tenant_id, delegator_id, delegate_id, module, starts_at, expires_at, reason)
    on approval_delegation to hrms_isolation_app;
grant update (revoked_at) on approval_delegation to hrms_isolation_app;
grant update (due_at) on approval_reminder to hrms_isolation_app;
grant insert (tenant_id, employee_id, kind, effective_date, created_by)
    on employee_lifecycle to hrms_isolation_app;
grant update (completed_at, completed_by) on employee_lifecycle to hrms_isolation_app;
grant insert (tenant_id, lifecycle_id, category, title)
    on employee_lifecycle_task to hrms_isolation_app;
grant update (note, completed_at, completed_by) on employee_lifecycle_task to hrms_isolation_app;
commit;
