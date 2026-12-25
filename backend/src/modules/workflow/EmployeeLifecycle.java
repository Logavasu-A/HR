package modules.workflow;

import io.swagger.v3.oas.annotations.Operation;
import io.swagger.v3.oas.annotations.media.Schema;
import io.swagger.v3.oas.annotations.tags.Tag;
import java.time.LocalDate;
import java.time.ZoneId;
import java.util.List;
import java.util.Map;

import jakarta.validation.Valid;
import jakarta.validation.constraints.NotBlank;
import jakarta.validation.constraints.NotNull;
import jakarta.validation.constraints.Size;
import modules.employee.service.EmployeeBankService;
import org.springframework.boot.autoconfigure.condition.ConditionalOnProperty;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.transaction.annotation.Transactional;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PathVariable;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.PutMapping;
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RestController;
import shared.common.ApiException;
import shared.security.CompanyRecordScope;
import shared.security.CompanyAccess;
import shared.security.CurrentUser;

@Tag(name = "Core · Onboarding & Offboarding", description = "Joining and exit checklists.")
@RestController
@RequestMapping("/api/core/lifecycle")
@ConditionalOnProperty(name = "app.workflows.enabled", havingValue = "true")
public class EmployeeLifecycle {
    private final JdbcTemplate jdbc;
    private final CompanyAccess access;

    public EmployeeLifecycle(JdbcTemplate jdbc, CompanyAccess access) {
        this.jdbc = jdbc;
        this.access = access;
    }

    public enum Kind { ONBOARDING, OFFBOARDING }
    public enum Category { DOCUMENT, ASSET, ACCESS, CLEARANCE, OTHER }
    @Schema(name = "LifecycleStart")
    public record Start(@NotNull Long employeeId, @NotNull Kind kind, @NotNull LocalDate effectiveDate) {}
    @Schema(name = "LifecycleTask")
    public record Task(@NotNull Category category, @NotBlank @Size(max = 160) String title) {}
    @Schema(name = "LifecycleTaskUpdate")
    public record TaskUpdate(@NotNull Boolean completed, @Size(max = 300) String note) {}

    @Operation(summary = "List checklists")
    @GetMapping
    public List<Map<String, Object>> list() {
        return jdbc.queryForList("""
                select l.id,l.employee_id,l.kind,l.effective_date,l.completed_at,l.created_by,
                       concat_ws(' ',e.first_name,e.last_name) as employee_name,e.employee_code,
                       count(t.id) as tasks,count(t.completed_at) as completed_tasks
                from employee_lifecycle l join employee e on e.id=l.employee_id and e.tenant_id=l.tenant_id
                left join employee_lifecycle_task t on t.lifecycle_id=l.id and t.tenant_id=l.tenant_id
                where l.tenant_id=?
                group by l.id,e.first_name,e.last_name,e.employee_code order by l.id desc limit 200
                """, CurrentUser.tenantId());
    }

    @Operation(summary = "List tasks of a checklist")
    @GetMapping("/{id}/tasks")
    public List<Map<String, Object>> tasks(@PathVariable long id) {
        return jdbc.queryForList("""
                select id,category,title,note,completed_at,completed_by from employee_lifecycle_task
                where tenant_id=? and lifecycle_id=? order by id
                """, CurrentUser.tenantId(), id);
    }

    @Operation(summary = "Start a checklist")
    @PostMapping
    @Transactional
    public Map<String, Long> start(@Valid @RequestBody Start request) {
        var tenant = CurrentUser.tenantId();
        if (jdbc.queryForList("select id from employee where tenant_id=? and id=? and status<>'LEFT' and deleted_at is null for update",
                Long.class, tenant, request.employeeId()).isEmpty()) throw ApiException.notFound("Active employment record not found.");
        if (Boolean.TRUE.equals(jdbc.queryForObject("""
                select exists(select from employee_lifecycle where tenant_id=? and employee_id=? and completed_at is null)
                """, Boolean.class, tenant, request.employeeId()))) throw ApiException.badRequest("This employee has an open checklist.");
        long id = jdbc.queryForObject("""
                insert into employee_lifecycle(tenant_id,employee_id,kind,effective_date,created_by)
                values (?,?,?,?,?) returning id
                """, Long.class, tenant, request.employeeId(), request.kind().name(), request.effectiveDate(), CurrentUser.usernameOrSystem());
        var template = request.kind() == Kind.ONBOARDING
                ? List.of(new Task(Category.DOCUMENT, "Verify joining documents"), new Task(Category.ASSET, "Issue equipment"),
                        new Task(Category.ACCESS, "Confirm application access"))
                : List.of(new Task(Category.DOCUMENT, "Collect exit documents"), new Task(Category.ASSET, "Recover company equipment"),
                        new Task(Category.CLEARANCE, "Confirm departmental exit clearance"));
        for (Task item : template) insertTask(id, item);
        return Map.of("id", id);
    }

    @Operation(summary = "Add a task")
    @PostMapping("/{id}/tasks")
    @Transactional
    public void addTask(@PathVariable long id, @Valid @RequestBody Task task) {
        lockOpen(id);
        insertTask(id, task);
    }

    @Operation(summary = "Update a task")
    @PutMapping("/{id}/tasks/{taskId}")
    @Transactional
    public void updateTask(@PathVariable long id, @PathVariable long taskId, @Valid @RequestBody TaskUpdate update) {
        lockOpen(id);
        int updated = jdbc.update("""
                update employee_lifecycle_task
                set note=?,completed_at=case when ? then current_timestamp else null end,
                    completed_by=case when ? then ? else null end
                where tenant_id=? and lifecycle_id=? and id=?
                """, update.note(), update.completed(), update.completed(), CurrentUser.usernameOrSystem(),
                CurrentUser.tenantId(), id, taskId);
        if (updated == 0) throw ApiException.notFound("Checklist task not found.");
    }

    @Operation(summary = "Complete a checklist")
    @PutMapping("/{id}/complete")
    @Transactional
    public void complete(@PathVariable long id) {
        var tenant = CurrentUser.tenantId();
        var actor = CurrentUser.get();
        var record = lockOpen(id);
        if (Boolean.TRUE.equals(jdbc.queryForObject("""
                select exists(select from employee_lifecycle_task where tenant_id=? and lifecycle_id=? and completed_at is null)
                """, Boolean.class, tenant, id))) throw ApiException.badRequest("Complete all checklist tasks first.");
        if (record.kind() == Kind.OFFBOARDING) {
            if (!actor.canDirectly("admin:update") || Long.valueOf(record.employee()).equals(actor.employeeId())) {
                throw ApiException.forbidden("Another company administrator must complete account offboarding.");
            }
            var timezone = jdbc.queryForObject("select timezone from company where id=?", String.class, tenant);
            if (record.date().isAfter(LocalDate.now(ZoneId.of(timezone)))) {
                throw ApiException.badRequest("Offboarding can be completed on or after the effective date.");
            }
            var accountGrants = jdbc.query("""
                    select u.id,array(select permission from role_permission where tenant_id=u.tenant_id and role_id=u.role_id)
                    from company_user u where u.tenant_id=? and u.employee_id=? and u.active for update
                    """, (rs, row) -> new Account(rs.getLong(1), java.util.Set.of((String[]) rs.getArray(2).getArray())),
                    tenant, record.employee());
            for (var account : accountGrants) {
                if (actor.id().equals(account.id())) throw ApiException.forbidden("You cannot deactivate your own account.");
                var permissions = access.directPermissions(tenant, account.id(), account.permissions()).stream()
                        .filter(permission -> !permission.startsWith("!")).collect(java.util.stream.Collectors.toSet());
                CompanyRecordScope.checkDelegation(permissions, true);
                EmployeeBankService.checkDelegation(permissions);
                if (permissions.contains("sensitive:approve") && !CurrentUser.hasExplicitPermission("sensitive:approve")) {
                    throw ApiException.forbidden("You cannot administer this account.");
                }
            }
            jdbc.update("""
                    delete from company_session s using company_user u
                    where s.tenant_id=? and u.tenant_id=s.tenant_id and u.id=s.user_id and u.employee_id=?
                    """, tenant, record.employee());
            jdbc.update("update company_user set active=false where tenant_id=? and employee_id=?", tenant, record.employee());
            jdbc.update("update employee set status='LEFT',relieving_date=? where tenant_id=? and id=?",
                    record.date(), tenant, record.employee());
        }
        jdbc.update("""
                update employee_lifecycle set completed_at=current_timestamp,completed_by=?
                where tenant_id=? and id=?
                """, actor.username(), tenant, id);
    }

    private Lifecycle lockOpen(long id) {
        return jdbc.query("""
                select employee_id,kind,effective_date from employee_lifecycle
                where tenant_id=? and id=? and completed_at is null for update
                """, (rs, row) -> new Lifecycle(rs.getLong(1), Kind.valueOf(rs.getString(2)), rs.getObject(3, LocalDate.class)),
                CurrentUser.tenantId(), id).stream().findFirst().orElseThrow(() -> ApiException.notFound("Open checklist not found."));
    }

    private void insertTask(long id, Task task) {
        jdbc.update("insert into employee_lifecycle_task(tenant_id,lifecycle_id,category,title) values (?,?,?,?)",
                CurrentUser.tenantId(), id, task.category().name(), task.title().strip());
    }

    private record Lifecycle(long employee, Kind kind, LocalDate date) {}
    private record Account(long id, java.util.Set<String> permissions) {}
}
