\set ON_ERROR_STOP on
begin;
set local lock_timeout = '5s';
set local search_path = hrms_core, pg_catalog;

do $$
begin
    if current_database() <> 'hrms'
        or to_regclass('hrms_core.company_role_access_request') is null
        or to_regclass('hrms_security.finance_event') is null then
        raise exception 'Expected the consolidated local HRMS database with access management and finance controls';
    end if;
end;
$$;

\ir ../src/resources/db/migration/V13__index_workflow_queries.sql

-- Financial reads check whether this exact actor, session and workspace have re-verified.
create index if not exists finance_event_granted_session_idx
    on hrms_security.finance_event (tenant_id, actor, session_id, workspace, occurred_at desc)
    where action = 'STEP_UP_GRANTED';
commit;

analyze hrms_core.employee_advance;
analyze hrms_core.platform_audit_event;
analyze hrms_core.company_access_change;
analyze hrms_core.company_role_access_request;
analyze hrms_security.finance_event;
