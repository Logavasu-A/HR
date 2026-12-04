package shared.config;

import java.util.UUID;

import jakarta.annotation.PostConstruct;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.context.annotation.Profile;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.stereotype.Component;
import shared.tenancy.TenantDatabaseScope;

@Component
@Profile("local-isolation")
public class IsolationRuntimeGuard {
    private final JdbcTemplate jdbc;
    private final TenantDatabaseScope tenantScope;
    private final boolean workflows;

    public IsolationRuntimeGuard(JdbcTemplate jdbc, TenantDatabaseScope tenantScope,
                                 @Value("${app.workflows.enabled:false}") boolean workflows) {
        this.jdbc = jdbc;
        this.tenantScope = tenantScope;
        this.workflows = workflows;
    }

    @PostConstruct
    public void verify() {
        Boolean safe = jdbc.queryForObject("""
                select current_database() = 'hrms'
                    and current_user = 'hrms_isolation_app'
                    and not (r.rolsuper or r.rolbypassrls or r.rolcreaterole or r.rolcreatedb or r.rolreplication)
                    and not pg_has_role(r.oid, db.datdba, 'MEMBER')
                    and not has_schema_privilege(current_user, 'hrms_core', 'CREATE')
                    and not has_database_privilege(current_user, current_database(), 'CREATE')
                    and not exists (select 1 from pg_auth_members where member = r.oid)
                    and to_regclass('hrms_security.platform_roles') is not null
                    and to_regprocedure('hrms_security.record_access()') is not null
                    and to_regprocedure('hrms_security.actor_branch()') is not null
                    and 2 = (
                        select count(*) from pg_class c join pg_policy p on p.polrelid=c.oid
                        where c.oid in (to_regclass('hrms_core.company_access_change'),
                                       to_regclass('hrms_core.company_role_access_request'))
                          and c.relrowsecurity and c.relforcerowsecurity and p.polname='company_access_tenant'
                    )
                    and (
                        select count(*) from pg_policy p join pg_class c on c.oid = p.polrelid
                        join pg_namespace n on n.oid = c.relnamespace
                        where n.nspname = 'hrms_core' and p.polname = 'company_record_scope'
                          and not p.polpermissive and c.relrowsecurity and c.relforcerowsecurity
                    ) = 21
                    and not exists (
                        select 1 from pg_class c join pg_namespace n on n.oid = c.relnamespace
                        where n.nspname = 'hrms_core' and c.relowner = r.oid
                    )
                    and (
                        select count(*) from pg_class c join pg_namespace n on n.oid = c.relnamespace
                        join pg_attribute a on a.attrelid = c.oid
                        where n.nspname = 'hrms_core' and c.relkind = 'r' and a.attname = 'tenant_id'
                          and a.attnotnull and not a.attisdropped and c.relrowsecurity and c.relforcerowsecurity
                          and exists (select 1 from pg_policy p where p.polrelid = c.oid and p.polname = 'tenant_rows')
                    ) = 35
                from pg_roles r join pg_database db on db.datname = current_database()
                where r.rolname = current_user
                """, Boolean.class);
        if (!Boolean.TRUE.equals(safe)) {
            throw new IllegalStateException("The local isolation profile requires the restricted role on the hrms database.");
        }
        if (workflows) verifyWorkflows();
        tenantScope.transaction(UUID.fromString("00000000-0000-0000-0000-000000000001"), status -> null);
    }

    private void verifyWorkflows() {
        Boolean safe = jdbc.queryForObject("""
                select count(*)=4
                from (values ('approval_delegation','revoked_at'), ('approval_reminder','due_at'),
                             ('employee_lifecycle','completed_at'), ('employee_lifecycle_task','note')) required(table_name, update_column)
                join pg_class c on c.relname=required.table_name and c.relnamespace='hrms_core'::regnamespace
                where c.relrowsecurity and c.relforcerowsecurity
                  and has_table_privilege(current_user,c.oid,'SELECT')
                  and has_any_column_privilege(current_user,c.oid,'INSERT')
                  and not has_table_privilege(current_user,c.oid,'UPDATE')
                  and has_column_privilege(current_user,c.oid,required.update_column,'UPDATE')
                  and exists (select from pg_policy p where p.polrelid=c.oid and p.polname='workflow_scope')
                """, Boolean.class);
        if (!Boolean.TRUE.equals(safe)) {
            throw new IllegalStateException("Run the local workflows and hardening migrations before starting HRMS.");
        }
    }
}
