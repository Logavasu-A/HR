package modules.workflow;

import java.util.UUID;

import org.slf4j.LoggerFactory;
import org.springframework.boot.autoconfigure.condition.ConditionalOnProperty;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.scheduling.annotation.Scheduled;
import org.springframework.stereotype.Service;
import shared.tenancy.TenantDatabaseScope;

@Service
@ConditionalOnProperty(name = "app.workflows.enabled", havingValue = "true")
public class ApprovalReminders {
    private final JdbcTemplate jdbc;
    private final TenantDatabaseScope scope;

    public ApprovalReminders(JdbcTemplate jdbc, TenantDatabaseScope scope) {
        this.jdbc = jdbc;
        this.scope = scope;
    }

    @Scheduled(initialDelay = 15000, fixedDelay = 60000)
    public void deliver() {
        for (UUID tenant : jdbc.queryForList("select id from company where status='ACTIVE'", UUID.class)) {
            try {
                scope.transaction(tenant, status -> jdbc.update("""
                        with due as (
                            delete from approval_reminder where tenant_id=? and due_at<=current_timestamp
                            returning tenant_id,user_id
                        )
                        insert into notification(tenant_id,user_id,title,message,is_read,created_at)
                        select d.tenant_id,d.user_id,'Review pending approvals','Open Approval inbox to review your pending work.',
                               false,current_timestamp from due d
                        join company_user u on u.id=d.user_id and u.tenant_id=d.tenant_id and u.active
                        """, tenant));
            } catch (RuntimeException failure) {
                LoggerFactory.getLogger(ApprovalReminders.class).warn("Could not deliver approval reminders for company {}", tenant, failure);
            }
        }
    }
}
