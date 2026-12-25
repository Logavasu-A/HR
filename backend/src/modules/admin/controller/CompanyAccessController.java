package modules.admin.controller;

import io.swagger.v3.oas.annotations.Operation;
import io.swagger.v3.oas.annotations.media.Schema;
import io.swagger.v3.oas.annotations.tags.Tag;
import java.time.OffsetDateTime;
import java.util.HashSet;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.UUID;

import com.fasterxml.jackson.core.JsonProcessingException;
import com.fasterxml.jackson.databind.ObjectMapper;
import org.springframework.boot.autoconfigure.condition.ConditionalOnProperty;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.transaction.annotation.Transactional;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PathVariable;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RestController;

import jakarta.validation.Valid;
import jakarta.validation.constraints.NotBlank;
import jakarta.validation.constraints.NotEmpty;
import jakarta.validation.constraints.NotNull;
import jakarta.validation.constraints.Size;
import modules.admin.model.AppUser;
import modules.admin.model.Role;
import modules.admin.repository.RoleRepo;
import modules.admin.repository.UserRepo;
import shared.common.ApiException;
import shared.security.CompanyAccess;
import shared.security.CompanyPermissions;
import shared.security.CompanyRecordScope;
import shared.security.CurrentUser;
import shared.security.PageAccess;
import shared.tenancy.TenantDatabaseScope;

@Tag(name = "Admin · Access Management", description = "Per-user overrides and reviewed role changes.")
@RestController
@RequestMapping("/api/admin")
@ConditionalOnProperty(name = "app.access-management.enabled", havingValue = "true")
public class CompanyAccessController {
    private final JdbcTemplate jdbc;
    private final UserRepo users;
    private final CompanyAccess access;
    private final RoleRepo roles;
    private final TenantDatabaseScope tenantScope;
    private final ObjectMapper json;

    public CompanyAccessController(JdbcTemplate jdbc, UserRepo users, CompanyAccess access,
                                   RoleRepo roles, TenantDatabaseScope tenantScope, ObjectMapper json) {
        this.jdbc = jdbc;
        this.users = users;
        this.access = access;
        this.roles = roles;
        this.tenantScope = tenantScope;
        this.json = json;
    }

    public enum Effect { ALLOW, DENY, INHERIT }

    @Schema(name = "PermissionOverride")
    public record Override(@NotBlank String permission, @NotNull Effect effect, OffsetDateTime expiresAt) {}

    @Schema(name = "PermissionChanges")
    public record Changes(@NotBlank @Size(max = 300) String reason,
                          @NotEmpty @Size(max = 100) List<@Valid @NotNull Override> changes) {}

    @Schema(name = "AccessDecision")
    public record Decision(@NotNull Boolean approved) {}

    public record RoleValues(@NotBlank @Size(max = 100) String name, @Size(max = 1000) String description,
                             @NotNull @Size(max = 250) Set<@NotBlank String> permissions) {}

    public record RoleChange(Long roleId, @Valid @NotNull RoleValues values, @Size(max = 300) String reason) {}
    public record RoleAssignment(@NotNull Long roleId, @NotBlank @Size(max = 300) String reason) {}

    @Operation(summary = "Show a user's effective access")
    @GetMapping("/users/{id}/access")
    public Map<String, Object> userAccess(@PathVariable long id) {
        var actor = CurrentUser.get();
        AppUser user = user(id);
        var role = user.getRole().getPermissions();
        var scope = CompanyRecordScope.of(role);
        var overrides = jdbc.queryForList("""
                select permission, effect, expires_at from (
                    select distinct on (permission) permission, effect, expires_at
                    from company_access_change
                    where tenant_id=? and user_id=? and status='APPLIED'
                    order by permission, reviewed_at desc, id desc
                ) latest where effect <> 'INHERIT' and (expires_at is null or expires_at > current_timestamp)
                """, actor.tenantId(), id);
        return Map.of("rolePermissions", role, "overrides", overrides, "recordScope", scope.name(),
                "effective", scope.displayPermissions(access.effective(actor.tenantId(), id, role)),
                "operations", CompanyPermissions.OPERATIONS,
                "explicitOperations", CompanyPermissions.EXPLICIT);
    }

    @Operation(summary = "Access requests and active overrides")
    @GetMapping("/access")
    public Map<String, Object> history() {
        var actor = CurrentUser.get();
        var changes = jdbc.queryForList("""
                select id, user_id, username, permission, effect, status, reason,
                       expires_at, requester_id, requester_name, requested_at, reviewer_id, reviewed_at
                from company_access_change where tenant_id=?
                order by (status='PENDING') desc, id desc limit 100
                """, actor.tenantId());
        var roleChanges = jdbc.queryForList("""
                select id, role_id, target_user_id, role_name, status, reason, requester_id, requester_name, requested_at,
                       reviewer_id, reviewed_at, previous::text as previous, proposed::text as proposed
                from company_role_access_request where tenant_id=?
                order by (status='PENDING') desc, id desc limit 100
                """, actor.tenantId());
        var activeOverrides = jdbc.queryForList("""
                select latest.username, latest.permission, latest.effect, latest.reason, latest.expires_at from (
                    select distinct on (user_id,permission)
                           user_id, username, permission, effect, reason, expires_at
                    from company_access_change where tenant_id=? and status='APPLIED'
                    order by user_id, permission, reviewed_at desc, id desc
                ) latest join company_user u on u.tenant_id=? and u.id=latest.user_id and u.deleted_at is null
                where latest.effect <> 'INHERIT'
                  and (latest.expires_at is null or latest.expires_at > current_timestamp)
                order by latest.username, latest.permission
                """, actor.tenantId(), actor.tenantId());
        return Map.of("changes", changes, "roleChanges", roleChanges,
                "activeOverrides", activeOverrides,
                "canReview", CurrentUser.hasExplicitPermission("sensitive:approve"), "actorId", actor.id(),
                "actorRoleId", user(actor.id()).getRole().getId());
    }

    @Operation(summary = "Create or change a role (sensitive grants wait for review)")
    @PostMapping("/access/roles")
    @Transactional
    public Map<String, Object> changeRole(@Valid @RequestBody RoleChange request) {
        var actor = CurrentUser.get();
        if (!actor.can(request.roleId() == null ? "admin:create" : "admin:update")) {
            throw ApiException.forbidden("You do not have permission to save this role.");
        }
        Role role = request.roleId() == null ? new Role() : lockRole(actor.tenantId(), request.roleId());
        RoleValues previous = request.roleId() == null ? null : values(role);
        if (previous != null) AdminControllers.checkPermissions(previous.permissions(), tenantScope);
        var proposed = request.values();
        AdminControllers.checkPermissions(proposed.permissions(), tenantScope);
        if (previous != null) AdminControllers.keepOwnAdministration(previous.name(), proposed.permissions());
        if (!CompanyPermissions.addsSensitiveAccess(previous == null ? Set.of() : previous.permissions(), proposed.permissions())) {
            var savedId = saveRole(role, proposed).getId();
            recordRole(actor, savedId, null, null, previous, proposed,
                    request.reason() == null || request.reason().isBlank() ? "Role saved" : request.reason().strip(), false);
            return Map.of("pending", false, "roleId", savedId);
        }
        if (request.reason() == null || request.reason().isBlank()) {
            throw ApiException.badRequest("A reason is required for sensitive role grants.");
        }
        if (request.roleId() != null && Boolean.TRUE.equals(jdbc.queryForObject("""
                select exists (select 1 from company_role_access_request
                where tenant_id=? and role_id=? and target_user_id is null and status='PENDING')
                """, Boolean.class, actor.tenantId(), request.roleId()))) {
            throw ApiException.badRequest("This role already has a pending request.");
        }
        recordRole(actor, request.roleId(), null, null, previous, proposed, request.reason().strip(), true);
        return Map.of("pending", true);
    }

    @Operation(summary = "Assign a role to a user")
    @PostMapping("/users/{id}/access/role")
    @Transactional
    public Map<String, Boolean> assignRole(@PathVariable long id, @Valid @RequestBody RoleAssignment request) {
        var actor = CurrentUser.get();
        if (actor.id().equals(id)) throw ApiException.forbidden("You cannot change your own role.");
        lockUser(actor.tenantId(), id);
        var target = user(id);
        var previous = target.getRole();
        var proposed = roles.findById(request.roleId()).orElseThrow(() -> ApiException.notFound("Company role not found."));
        if (previous.getId().equals(proposed.getId())) throw ApiException.badRequest("The user already has this role.");
        checkTarget(target);
        AdminControllers.checkPermissions(proposed.getPermissions(), tenantScope);
        if (Boolean.TRUE.equals(jdbc.queryForObject("""
                select exists (select 1 from company_role_access_request
                where tenant_id=? and target_user_id=? and status='PENDING')
                """, Boolean.class, actor.tenantId(), id))) {
            throw ApiException.badRequest("This user already has a pending role assignment.");
        }
        boolean pending = CompanyPermissions.addsSensitiveAccess(previous.getPermissions(), proposed.getPermissions());
        if (!pending) target.setRole(proposed);
        recordRole(actor, proposed.getId(), id, previous.getId(), values(previous), values(proposed), request.reason().strip(), pending);
        return Map.of("pending", pending);
    }

    @Operation(summary = "Approve or reject a role request")
    @PostMapping("/access/roles/{id}/decision")
    @Transactional
    public void decideRole(@PathVariable long id, @Valid @RequestBody Decision request) {
        var actor = CurrentUser.get();
        requireReviewer();
        var requests = jdbc.query("""
                select role_id, requester_id, target_user_id, previous_role_id, previous::text, proposed::text
                from company_role_access_request
                where tenant_id=? and id=? and status='PENDING' for update
                """, (rs, row) -> new PendingRole(rs.getObject(1, Long.class), rs.getLong(2),
                rs.getObject(3, Long.class), rs.getObject(4, Long.class),
                decode(rs.getString(5)), decode(rs.getString(6))), actor.tenantId(), id);
        if (requests.isEmpty()) throw ApiException.notFound("Pending role request not found.");
        var pending = requests.getFirst();
        if (actor.id().equals(pending.requester()) || actor.id().equals(pending.targetUser())
                || (pending.targetUser() == null && user(actor.id()).getRole().getId().equals(pending.roleId()))) {
            throw ApiException.forbidden("Choose a reviewer who did not request or receive this role change.");
        }
        if (request.approved()) {
            if (!actor.can(pending.roleId() == null ? "admin:create" : "admin:update")) {
                throw ApiException.forbidden("You do not have permission to change this role.");
            }
            applyRoleRequest(pending, actor.tenantId());
        }
        jdbc.update("""
                update company_role_access_request set status=?, reviewer_id=?, reviewed_at=clock_timestamp()
                where tenant_id=? and id=?
                """, request.approved() ? "APPLIED" : "REJECTED", actor.id(), actor.tenantId(), id);
    }

    private void applyRoleRequest(PendingRole pending, UUID tenantId) {
        if (pending.targetUser() != null) {
            lockUser(tenantId, pending.targetUser());
            var target = user(pending.targetUser());
            Role proposed = lockRole(tenantId, pending.roleId());
            if (!target.getRole().getId().equals(pending.previousRole())
                    || !pending.previous().equals(values(target.getRole())) || !pending.proposed().equals(values(proposed))) {
                throw ApiException.badRequest("The role or user assignment changed. Reject and resubmit the request.");
            }
            checkTarget(target);
            AdminControllers.checkPermissions(proposed.getPermissions(), tenantScope);
            target.setRole(proposed);
            return;
        }
        Role role = pending.roleId() == null ? new Role() : lockRole(tenantId, pending.roleId());
        if (pending.previous() != null && !pending.previous().equals(values(role))) {
            throw ApiException.badRequest("The role changed after this request. Reject it and request the change again.");
        }
        if (pending.previous() != null) AdminControllers.checkPermissions(pending.previous().permissions(), tenantScope);
        AdminControllers.checkPermissions(pending.proposed().permissions(), tenantScope);
        saveRole(role, pending.proposed());
    }

    private void recordRole(shared.security.AuthUser actor, Long roleId, Long targetUser, Long previousRole,
                            RoleValues previous, RoleValues proposed, String reason, boolean pending) {
        jdbc.update("""
                insert into company_role_access_request
                    (tenant_id, role_id, target_user_id, previous_role_id, role_name, previous, proposed,
                     reason, requester_id, requester_name, status, reviewed_at)
                values (?, ?, ?, ?, ?, ?::jsonb, ?::jsonb, ?, ?, ?, ?, case when ? then null else clock_timestamp() end)
                """, actor.tenantId(), roleId, targetUser, previousRole, proposed.name().strip(),
                encode(previous), encode(proposed), reason, actor.id(), actor.username(), pending ? "PENDING" : "APPLIED", pending);
    }

    @Operation(summary = "Change a user's permission overrides")
    @PostMapping("/users/{id}/access")
    @Transactional
    public void change(@PathVariable long id, @Valid @RequestBody Changes request) {
        var actor = CurrentUser.get();
        if (actor.id().equals(id)) throw ApiException.forbidden("You cannot modify your own access.");
        lockUser(actor.tenantId(), id);
        checkTarget(user(id));
        var seen = new HashSet<String>();
        for (var change : request.changes()) {
            checkPermission(change.permission());
            if (!seen.add(change.permission())) throw ApiException.badRequest("Each permission may appear only once.");
            if (change.expiresAt() != null && (change.effect() == Effect.INHERIT
                    || !change.expiresAt().isAfter(OffsetDateTime.now()))) {
                throw ApiException.badRequest("Choose a future expiry for an Allow or Deny override.");
            }
            if (Boolean.TRUE.equals(jdbc.queryForObject("""
                    select exists (select 1 from company_access_change
                    where tenant_id=? and user_id=? and permission=? and status='PENDING')
                    """, Boolean.class, actor.tenantId(), id, change.permission()))) {
                throw ApiException.badRequest("This permission already has a pending request.");
            }
            boolean pending = CompanyPermissions.sensitive(change.permission()) && change.effect() != Effect.DENY;
            jdbc.update("""
                    insert into company_access_change
                        (tenant_id,user_id,username,permission,effect,status,reason,expires_at,
                         requester_id,requester_name,reviewed_at)
                    select tenant_id,id,username,?,?,?,?,?,?,?,case when ? then null else clock_timestamp() end
                    from company_user where tenant_id=? and id=?
                    """, change.permission(), change.effect().name(), pending ? "PENDING" : "APPLIED",
                    request.reason().strip(), change.expiresAt(), actor.id(), actor.username(), pending,
                    actor.tenantId(), id);
        }
    }

    @Operation(summary = "Approve or reject an override request")
    @PostMapping("/access/{id}/decision")
    @Transactional
    public void decide(@PathVariable long id, @Valid @RequestBody Decision request) {
        var actor = CurrentUser.get();
        requireReviewer();
        var grants = jdbc.query("""
                select user_id, requester_id, permission, effect, expires_at from company_access_change
                where tenant_id=? and id=? and status='PENDING'
                """, (rs, row) -> new Pending(rs.getLong(1), rs.getLong(2), rs.getString(3),
                rs.getObject(5, OffsetDateTime.class)), actor.tenantId(), id);
        if (grants.isEmpty()) throw ApiException.notFound("Pending access request not found.");
        var grant = grants.getFirst();
        if (actor.id().equals(grant.requester()) || actor.id().equals(grant.user())) {
            throw ApiException.forbidden("Another authorized administrator must review this request.");
        }
        if (request.approved()) {
            lockUser(actor.tenantId(), grant.user());
            checkTarget(user(grant.user()));
            checkPermission(grant.permission());
            if (grant.expiry() != null && !grant.expiry().isAfter(OffsetDateTime.now())) {
                throw ApiException.badRequest("The requested access has already expired.");
            }
        }
        int updated = jdbc.update("""
                update company_access_change set status=?, reviewer_id=?, reviewed_at=clock_timestamp()
                where tenant_id=? and id=? and status='PENDING'
                """, request.approved() ? "APPLIED" : "REJECTED", actor.id(), actor.tenantId(), id);
        if (updated != 1) throw ApiException.notFound("Pending access request not found.");
    }

    private void lockUser(UUID tenant, long id) {
        if (jdbc.queryForList("select id from company_user where tenant_id=? and id=? for update",
                Long.class, tenant, id).isEmpty()) throw ApiException.notFound("Company user not found.");
    }

    private AppUser user(long id) {
        return users.findById(id).filter(found -> found.getDeletedAt() == null)
                .orElseThrow(() -> ApiException.notFound("Company user not found."));
    }

    private void checkTarget(AppUser user) {
        CompanyRecordScope.checkDelegation(user.getRole().getPermissions(), true);
    }

    private void checkPermission(String permission) {
        if (!CompanyPermissions.OPERATIONS.contains(permission) && !CompanyPermissions.EXPLICIT.contains(permission)) {
            throw ApiException.badRequest("Choose a supported company permission.");
        }
        if (!PageAccess.mayDelegate(CurrentUser.get(), permission)
                || (CompanyPermissions.EXPLICIT.contains(permission) && !CurrentUser.hasExplicitPermission(permission))) {
            throw ApiException.forbidden("You cannot administer permissions you do not hold.");
        }
    }

    private void requireReviewer() {
        if (!CurrentUser.hasExplicitPermission("sensitive:approve")) {
            throw ApiException.forbidden("Financial approval permission is required to review sensitive access.");
        }
    }

    private Role lockRole(UUID tenant, long id) {
        if (jdbc.queryForList("select id from role where tenant_id=? and id=? for update",
                Long.class, tenant, id).isEmpty()) throw ApiException.notFound("Company role not found.");
        return roles.findById(id).orElseThrow(() -> ApiException.notFound("Company role not found."));
    }

    private static RoleValues values(Role role) {
        return new RoleValues(role.getName(), role.getDescription(), Set.copyOf(role.getPermissions()));
    }

    private Role saveRole(Role role, RoleValues values) {
        role.setName(values.name().strip());
        role.setDescription(values.description());
        role.getPermissions().clear();
        role.getPermissions().addAll(values.permissions());
        return roles.saveAndFlush(role);
    }

    private String encode(RoleValues value) {
        try {
            return value == null ? null : json.writeValueAsString(value);
        } catch (JsonProcessingException failure) {
            throw new IllegalStateException("Could not record the role request", failure);
        }
    }

    private RoleValues decode(String value) {
        try {
            return value == null ? null : json.readValue(value, RoleValues.class);
        } catch (JsonProcessingException failure) {
            throw new IllegalStateException("Could not read the role request", failure);
        }
    }

    private record Pending(long user, long requester, String permission, OffsetDateTime expiry) {}
    private record PendingRole(Long roleId, long requester, Long targetUser, Long previousRole,
                               RoleValues previous, RoleValues proposed) {}
}
