package shared.security;

import java.util.HashSet;
import java.util.Set;
import java.util.UUID;

import org.springframework.beans.factory.annotation.Value;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.stereotype.Service;

@Service
public class CompanyAccess {
    private final JdbcTemplate jdbc;
    private final boolean enabled;
    private final boolean workflows;

    public CompanyAccess(JdbcTemplate jdbc, @Value("${app.access-management.enabled:false}") boolean enabled,
                         @Value("${app.workflows.enabled:false}") boolean workflows) {
        this.jdbc = jdbc;
        this.enabled = enabled;
        this.workflows = workflows;
    }

    public boolean enabled() {
        return enabled;
    }

    public boolean workflowsEnabled() {
        return workflows;
    }

    public Set<String> effective(UUID tenantId, long userId, Set<String> rolePermissions) {
        var direct = directPermissions(tenantId, userId, rolePermissions);
        if (!workflows || CompanyRecordScope.of(direct) != CompanyRecordScope.COMPANY) return direct;
        var effective = new HashSet<>(direct);
        var sources = jdbc.query("""
                select d.module,d.delegator_id,array(
                    select p.permission from role_permission p where p.tenant_id=u.tenant_id and p.role_id=u.role_id
                ) as permissions
                from approval_delegation d join company_user u on u.id=d.delegator_id and u.tenant_id=d.tenant_id
                where d.tenant_id=? and d.delegate_id=? and d.revoked_at is null
                  and d.starts_at<=current_timestamp and d.expires_at>current_timestamp and u.active
                """, (rs, row) -> new Delegator(rs.getString(1), rs.getLong(2),
                Set.of((String[]) rs.getArray(3).getArray())), tenantId, userId);
        for (var source : sources) {
            var grants = directPermissions(tenantId, source.id(), source.role());
            if (CompanyRecordScope.of(grants) != CompanyRecordScope.COMPANY) continue;
            for (String action : java.util.List.of("approve", "reject")) {
                String permission = source.module() + ":" + action;
                if (PageAccess.mayDelegateModule(grants, permission)) effective.add("@" + permission);
            }
        }
        return Set.copyOf(effective);
    }

    public Set<String> directPermissions(UUID tenantId, long userId, Set<String> rolePermissions) {
        if (!enabled) return Set.copyOf(rolePermissions);
        var effective = new HashSet<>(rolePermissions);
        jdbc.query("""
                select permission, effect from (
                    select distinct on (permission) permission, effect, expires_at
                    from company_access_change
                    where tenant_id=? and user_id=? and status='APPLIED'
                    order by permission, reviewed_at desc, id desc
                ) latest
                where effect <> 'INHERIT' and (expires_at is null or expires_at > current_timestamp)
                """, rs -> {
            String permission = rs.getString("permission");
            if ("DENY".equals(rs.getString("effect"))) {
                effective.remove(permission);
                effective.add("!" + permission);
            } else {
                effective.add(permission);
            }
        }, tenantId, userId);
        return Set.copyOf(effective);
    }

    private record Delegator(String module, long id, Set<String> role) {}
}
