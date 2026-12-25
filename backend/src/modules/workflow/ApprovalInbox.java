package modules.workflow;

import io.swagger.v3.oas.annotations.Operation;
import io.swagger.v3.oas.annotations.tags.Tag;
import java.time.OffsetDateTime;
import java.util.ArrayList;
import java.util.List;
import java.util.Map;

import org.springframework.boot.autoconfigure.condition.ConditionalOnProperty;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.transaction.annotation.Transactional;
import org.springframework.web.bind.annotation.DeleteMapping;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PathVariable;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RestController;

import jakarta.validation.Valid;
import jakarta.validation.constraints.NotBlank;
import jakarta.validation.constraints.NotNull;
import jakarta.validation.constraints.Pattern;
import jakarta.validation.constraints.Size;
import shared.common.ApiException;
import shared.security.CompanyRecordScope;
import shared.security.CurrentUser;

@Tag(name = "Self-service · Approval Inbox", description = "Pending approvals, delegation and reminders.")
@RestController
@RequestMapping("/api/me/workflow")
@ConditionalOnProperty(name = "app.workflows.enabled", havingValue = "true")
public class ApprovalInbox {
    private static final List<InboxSource> SOURCES = List.of(
            new InboxSource("leave", "page-leave-applications", "leave", "leave_application", "Leave application",
                    "concat(r.from_date, ' to ', r.to_date)"),
            new InboxSource("expense", "page-expense-claims", "expense", "expense_claim", "Expense claim",
                    "concat(r.claim_date, ' · ', coalesce(r.total_amount::text, ''), ' ', c.currency)"),
            new InboxSource("expense", "page-employee-advances", "advance", "employee_advance", "Employee advance",
                    "concat(r.advance_date, ' · ', r.amount, ' ', c.currency)"));
    private final JdbcTemplate jdbc;

    public ApprovalInbox(JdbcTemplate jdbc) {
        this.jdbc = jdbc;
    }

    public record Delegation(@NotNull Long delegateId, @NotBlank @Pattern(regexp = "leave|expense") String module,
                             @NotNull OffsetDateTime expiresAt, @NotBlank @Size(max = 300) String reason) {}
    public record Reminder(@NotNull OffsetDateTime dueAt) {}
    private record InboxSource(String module, String permissionGroup, String kind, String table, String title, String detail) {}

    @Operation(summary = "Items waiting for my approval")
    @GetMapping("/inbox")
    public Map<String, Object> inbox() {
        var user = CurrentUser.get();
        var scope = CompanyRecordScope.of(user.permissions());
        var items = new ArrayList<Map<String, Object>>();
        for (var source : SOURCES) {
            String approvePermission = source.permissionGroup() + ":approve";
            String rejectPermission = source.permissionGroup() + ":reject";
            boolean approve = scope.allows(source.module(), "approve") && user.can(approvePermission);
            boolean reject = scope.allows(source.module(), "reject") && user.can(rejectPermission);
            if (!approve && !reject) continue;
            boolean canApproveOwn = scope == CompanyRecordScope.COMPANY && user.canDirectly(approvePermission);
            boolean canRejectOwn = scope == CompanyRecordScope.COMPANY && user.canDirectly(rejectPermission);
            items.addAll(jdbc.queryForList("""
                    select * from (
                        select r.id, ?::text as kind, ?::text as title,
                               concat_ws(' ', e.first_name, e.last_name) as subject, r.created_at, %s as detail,
                               (? and (? or e.id is distinct from ?)) as can_approve,
                               (? and (? or e.id is distinct from ?)) as can_reject
                        from %s r join employee e on e.id=r.employee_id and e.tenant_id=r.tenant_id
                        join company c on c.id=r.tenant_id
                        where r.tenant_id=? and r.status='PENDING'
                    ) visible where can_approve or can_reject
                    order by created_at nulls last, id limit 100
                    """.formatted(source.detail(), source.table()), source.kind(), source.title(),
                    approve, canApproveOwn, user.employeeId(), reject, canRejectOwn, user.employeeId(), user.tenantId()));
        }
        if (user.can("admin:read") && CurrentUser.hasExplicitPermission("sensitive:approve")) {
            items.addAll(jdbc.queryForList("""
                    select id, 'access' as kind, permission as title, username as subject,
                           requested_at as created_at, true as can_approve, true as can_reject
                    from company_access_change
                    where tenant_id=? and status='PENDING' and requester_id<>? and user_id<>?
                    order by requested_at,id limit 100
                    """, user.tenantId(), user.id(), user.id()));
            items.addAll(jdbc.queryForList("""
                    select a.id, 'role' as kind, a.role_name as title, a.requester_name as subject,
                           a.requested_at as created_at, true as can_approve, true as can_reject
                    from company_role_access_request a
                    join company_user me on me.tenant_id=a.tenant_id and me.id=?
                    where a.tenant_id=? and a.status='PENDING' and a.requester_id<>?
                      and a.target_user_id is distinct from me.id
                      and (a.target_user_id is not null or a.role_id is distinct from me.role_id)
                    order by a.requested_at,a.id limit 100
                    """, user.id(), user.tenantId(), user.id()));
        }
        var reminders = jdbc.queryForList("select due_at from approval_reminder where tenant_id=? and user_id=?",
                user.tenantId(), user.id());
        return Map.of("items", items, "reminders", reminders, "delegatable", delegatable());
    }

    @Operation(summary = "My approval delegations")
    @GetMapping("/delegations")
    public Map<String, Object> delegations() {
        var user = CurrentUser.get();
        var modules = delegatable();
        List<Map<String, Object>> candidates = modules.isEmpty() ? List.of() : jdbc.queryForList("""
                select u.id,u.username from company_user u where u.tenant_id=? and u.id<>? and u.active
                and not exists (select from role_permission p where p.role_id=u.role_id and p.tenant_id=u.tenant_id
                                and p.permission like 'scope:%')
                order by u.username
                """, user.tenantId(), user.id());
        var entries = jdbc.queryForList("""
                select d.id,d.module,d.starts_at,d.expires_at,d.revoked_at,d.reason,
                       d.delegator_id=? as outgoing, giver.username as delegator, receiver.username as delegate
                from approval_delegation d
                join company_user giver on giver.tenant_id=d.tenant_id and giver.id=d.delegator_id
                join company_user receiver on receiver.tenant_id=d.tenant_id and receiver.id=d.delegate_id
                where d.tenant_id=? and (d.delegator_id=? or d.delegate_id=?)
                order by d.id desc limit 50
                """, user.id(), user.tenantId(), user.id(), user.id());
        return Map.of("modules", modules, "candidates", candidates, "entries", entries);
    }

    @Operation(summary = "Delegate my approvals")
    @PostMapping("/delegations")
    @Transactional
    public void delegate(@Valid @RequestBody Delegation request) {
        var user = CurrentUser.get();
        if (!delegatable().contains(request.module())) throw ApiException.forbidden("Only direct company-wide approval access can be delegated.");
        var now = OffsetDateTime.now();
        if (!request.expiresAt().isAfter(now) || request.expiresAt().isAfter(now.plusDays(30))) {
            throw ApiException.badRequest("Choose an expiry within the next 30 days.");
        }
        if (user.id().equals(request.delegateId())) throw ApiException.badRequest("Choose a different company user.");
        if (jdbc.queryForList("""
                select u.id from company_user u where u.tenant_id=? and u.id=? and u.active
                and not exists (select from role_permission p where p.role_id=u.role_id and p.tenant_id=u.tenant_id
                                and p.permission like 'scope:%') for update
                """, Long.class, user.tenantId(), request.delegateId()).isEmpty()) {
            throw ApiException.badRequest("Choose an active company-wide user in this company.");
        }
        if (Boolean.TRUE.equals(jdbc.queryForObject("""
                select exists(select from approval_delegation where tenant_id=? and delegator_id=? and delegate_id=?
                    and module=? and revoked_at is null and expires_at>current_timestamp)
                """, Boolean.class, user.tenantId(), user.id(), request.delegateId(), request.module()))) {
            throw ApiException.badRequest("This user already has an active delegation for that module.");
        }
        jdbc.update("""
                insert into approval_delegation(tenant_id,delegator_id,delegate_id,module,starts_at,expires_at,reason)
                values (?,?,?,?,?,?,?)
                """, user.tenantId(), user.id(), request.delegateId(), request.module(), now, request.expiresAt(), request.reason().strip());
    }

    @Operation(summary = "Revoke a delegation")
    @DeleteMapping("/delegations/{id}")
    @Transactional
    public void revoke(@PathVariable long id) {
        var user = CurrentUser.get();
        if (jdbc.update("""
                update approval_delegation set revoked_at=current_timestamp
                where tenant_id=? and id=? and delegator_id=? and revoked_at is null
                """, user.tenantId(), id, user.id()) == 0) throw ApiException.notFound("Delegation not found.");
    }

    @Operation(summary = "Set a review reminder")
    @PostMapping("/reminder")
    @Transactional
    public void remind(@Valid @RequestBody Reminder request) {
        var user = CurrentUser.get();
        var now = OffsetDateTime.now();
        if (!request.dueAt().isAfter(now) || request.dueAt().isAfter(now.plusDays(30))) {
            throw ApiException.badRequest("Choose a reminder time within the next 30 days.");
        }
        jdbc.update("""
                insert into approval_reminder(tenant_id,user_id,due_at) values (?,?,?)
                on conflict(tenant_id,user_id) do update set due_at=excluded.due_at
                """, user.tenantId(), user.id(), request.dueAt());
    }

    private List<String> delegatable() {
        var user = CurrentUser.get();
        if (CompanyRecordScope.of(user.permissions()) != CompanyRecordScope.COMPANY) return List.of();
        return List.of("leave", "expense").stream()
                .filter(module -> shared.security.PageAccess.mayDelegate(user, module + ":approve")
                        || shared.security.PageAccess.mayDelegate(user, module + ":reject")).toList();
    }
}
