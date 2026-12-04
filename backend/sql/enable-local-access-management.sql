\set ON_ERROR_STOP on
begin;
set local lock_timeout = '5s';
set local search_path = hrms_core, pg_catalog;

do $$
begin
    if current_database() <> 'hrms'
        or to_regprocedure('hrms_security.current_tenant()') is null then
        raise exception 'Expected the consolidated local HRMS database';
    end if;
end;
$$;

\ir ../src/resources/db/migration/V10__company_access_changes.sql
alter table company_access_change enable row level security;
alter table company_access_change force row level security;
create policy company_access_tenant on company_access_change to hrms_isolation_app
    using (tenant_id = hrms_security.current_tenant())
    with check (tenant_id = hrms_security.current_tenant());
grant select, insert on company_access_change to hrms_isolation_app;
grant update (status, reviewer_id, reviewed_at) on company_access_change to hrms_isolation_app;
alter table company_role_access_request enable row level security;
alter table company_role_access_request force row level security;
create policy company_access_tenant on company_role_access_request to hrms_isolation_app
    using (tenant_id = hrms_security.current_tenant())
    with check (tenant_id = hrms_security.current_tenant());
grant select, insert on company_role_access_request to hrms_isolation_app;
grant update (status, reviewer_id, reviewed_at) on company_role_access_request to hrms_isolation_app;
\ir enable-local-branch-scope.sql
commit;
