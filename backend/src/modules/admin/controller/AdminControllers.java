package modules.admin.controller;

import io.swagger.v3.oas.annotations.Operation;
import io.swagger.v3.oas.annotations.tags.Tag;
import modules.admin.model.AppUser;
import modules.admin.model.Role;
import modules.admin.repository.RoleRepo;
import modules.admin.repository.UserRepo;
import modules.admin.service.MasterRecycleBin;
import modules.employee.service.EmployeeBankService;

import java.util.LinkedHashSet;
import java.util.List;

import org.springframework.security.crypto.password.PasswordEncoder;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RequestParam;
import org.springframework.web.bind.annotation.RestController;

import shared.common.CrudController;
import shared.common.ApiException;
import shared.common.PageResponse;
import shared.common.ListSearch;
import org.springframework.data.domain.Page;
import org.springframework.data.domain.Pageable;
import org.springframework.data.domain.Sort;
import org.springframework.data.jpa.domain.Specification;
import modules.admin.repository.AuditLogRepo;
import shared.security.CurrentUser;
import shared.security.PasswordPolicy;
import shared.security.CompanyRecordScope;
import shared.security.CompanyPermissions;
import shared.security.CompanyAccess;
import shared.security.CompanySessions;
import shared.security.LoginThrottle;
import shared.tenancy.TenantDatabaseScope;

public class AdminControllers {

    @Tag(name = "Admin · Users", description = "Company sign-in accounts.")
    @RestController
    @RequestMapping("/api/admin/users")
    public static class Users extends CrudController<AppUser> {

        private final PasswordEncoder encoder;
        private final RoleRepo roles;
        private final TenantDatabaseScope scope;
        private final CompanyAccess access;
        private final CompanySessions sessions;
        private final LoginThrottle throttle;
        private final UserRepo users;
        private final MasterRecycleBin bin;

        public Users(UserRepo repo, PasswordEncoder encoder, RoleRepo roles, TenantDatabaseScope scope,
                     CompanyAccess access, CompanySessions sessions, LoginThrottle throttle,
                     MasterRecycleBin bin) {
            super(repo, "username", "email", "role.name", "employee.fullName", "active");
            this.encoder = encoder;
            this.roles = roles;
            this.scope = scope;
            this.access = access;
            this.sessions = sessions;
            this.throttle = throttle;
            this.users = repo;
            this.bin = bin;
        }

        private static Specification<AppUser> notDeleted() {
            return (root, query, cb) -> cb.isNull(root.get("deletedAt"));
        }

        @Override
        protected Page<AppUser> findPage(Pageable pageable) {
            return users.findAll(notDeleted(), pageable);
        }

        @Override
        protected Page<AppUser> searchPage(String term, Pageable pageable) {
            return users.findAll(notDeleted().and(ListSearch.matches(term, "username", "email", "role.name",
                    "employee.fullName", "active")), pageable);
        }

        @Override
        protected List<AppUser> findAll() {
            return users.findAll(notDeleted(), defaultSort());
        }

        @Override
        protected AppUser load(Long id) {
            return users.findById(id).filter(user -> user.getDeletedAt() == null)
                    .orElseThrow(() -> ApiException.notFound("Record " + id + " not found"));
        }

        @Override
        protected AppUser doCreate(AppUser body) {
            if (body.getUsername() != null && users.existsByUsernameIgnoreCaseAndDeletedAtIsNotNull(body.getUsername())) {
                throw ApiException.badRequest("That username belongs to a deleted user. Restore them from the Recycle Bin.");
            }
            validateAssignedRole(body);
            requireAssignmentReview(java.util.Set.of(), body);
            PasswordPolicy.validateCompanyUserPassword(body.getPassword());
            body.setPasswordHash(encoder.encode(body.getPassword()));
            return repo.save(body);
        }

        @Override
        protected AppUser doUpdate(AppUser existing, AppUser body) {
            checkExistingAccess(existing);
            validateAssignedRole(body);
            requireAssignmentReview(existing.getRole().getPermissions(), body);
            boolean passwordReset = body.getPassword() != null && !body.getPassword().isEmpty();
            if (passwordReset) {
                PasswordPolicy.validateCompanyUserPassword(body.getPassword());
                body.setPasswordHash(encoder.encode(body.getPassword()));
            } else {
                body.setPasswordHash(existing.getPasswordHash());
            }
            AppUser saved = repo.save(body);
            if (passwordReset) {
                var current = CurrentUser.get();
                sessions.revokeOthers(existing.getId(), current.tenantId(), current.sessionId());
                throttle.clear(LoginThrottle.accountKey(current.tenantId(), existing.getId()));
            }
            return saved;
        }

        @Override
        protected void doDelete(AppUser existing) {
            checkExistingAccess(existing);
            if (CurrentUser.isCompanyUser(existing.getId())) {
                throw ApiException.badRequest("You cannot delete your own login");
            }
            bin.recycleUser(existing.getId());
        }

        private void validateAssignedRole(AppUser user) {
            var roleId = user.getRole().getId();
            if (roleId == null) throw ApiException.badRequest("A role is required.");
            var role = roles.findById(roleId).orElseThrow(() -> ApiException.notFound("Role not found"));
            check(role, scope);
            user.setRole(role);
        }

        private void checkExistingAccess(AppUser user) {
            check(user.getRole(), scope);
            var effective = access.effective(CurrentUser.tenantId(), user.getId(), user.getRole().getPermissions());
            checkPermissions(effective.stream().filter(value -> !value.startsWith("!") && !value.startsWith("@"))
                    .collect(java.util.stream.Collectors.toSet()), scope);
        }

        private void requireAssignmentReview(java.util.Set<String> previous, AppUser proposed) {
            if (access.enabled() && CompanyPermissions.addsSensitiveAccess(previous, proposed.getRole().getPermissions())) {
                throw ApiException.badRequest("Request sensitive role assignments in Access management.");
            }
        }
    }

    @Tag(name = "Admin · Roles", description = "Roles and the permissions they grant.")
    @RestController
    @RequestMapping("/api/admin/roles")
    public static class Roles extends CrudController<Role> {
        private final TenantDatabaseScope scope;
        private final CompanyAccess access;

        public Roles(RoleRepo repo, TenantDatabaseScope scope, CompanyAccess access) {
            super(repo, "name", "description", "permissions.length");
            this.scope = scope;
            this.access = access;
        }

        @Override
        protected Role doCreate(Role role) {
            check(role, scope);
            requireReview(java.util.Set.of(), role.getPermissions());
            return super.doCreate(role);
        }

        @Override
        protected Role doUpdate(Role existing, Role update) {
            check(existing, scope);
            check(update, scope);
            keepOwnAdministration(existing.getName(), update.getPermissions());
            requireReview(existing.getPermissions(), update.getPermissions());
            return super.doUpdate(existing, update);
        }

        @Override
        protected void doDelete(Role role) {
            check(role, scope);
            super.doDelete(role);
        }

        private void requireReview(java.util.Set<String> before, java.util.Set<String> after) {
            if (access.enabled() && CompanyPermissions.addsSensitiveAccess(before, after)) {
                throw ApiException.badRequest("Request sensitive role grants in Access management.");
            }
        }
    }

    @Tag(name = "Admin · Audit & Permissions", description = "Company audit log and the permission catalogue.")
    @RestController
    @RequestMapping("/api/admin")
    public static class Misc {

        private final AuditLogRepo auditLogs;
        private final TenantDatabaseScope scope;

        public Misc(AuditLogRepo auditLogs, TenantDatabaseScope scope) {
            this.auditLogs = auditLogs;
            this.scope = scope;
        }

        @Operation(summary = "Company audit log")
        @GetMapping("/audit-logs")
        public Object auditLogs(@RequestParam(required = false) Integer page,
                                @RequestParam(defaultValue = "20") int size,
                                @RequestParam(defaultValue = "") String q) {
            String term = ListSearch.term(q);
            if (page != null) {
                var paging = PageResponse.pageable(page, size, Sort.by(Sort.Direction.DESC, "at", "id"));
                return PageResponse.of(term.isEmpty() ? auditLogs.findAll(paging)
                        : auditLogs.findAll(ListSearch.matches(term, "at", "username", "action", "path", "status", "ip"), paging));
            }
            return auditLogs.findTop500ByOrderByAtDesc();
        }

        /** Every permission value a role can hold. */
        @Operation(summary = "List every permission a role can hold")
        @GetMapping("/permissions")
        public List<String> permissions() {
            var out = new LinkedHashSet<String>();
            out.add("*");
            out.addAll(CompanyPermissions.OPERATIONS);
            for (String m : CompanyPermissions.MODULES) {
                if (!m.equals("dashboard")) {
                    out.add(m + ":write");
                }
                if (List.of("leave", "expense", "payroll", "performance").contains(m)) {
                    out.add(m + ":approve");
                }
            }
            if (CurrentUser.hasExplicitPermission(EmployeeBankService.READ)) out.add(EmployeeBankService.READ);
            if (CurrentUser.hasExplicitPermission(EmployeeBankService.WRITE)) out.add(EmployeeBankService.WRITE);
            if (CurrentUser.isPlatformWorkspace() || CurrentUser.hasExplicitPermission("sensitive:approve")) {
                out.add("sensitive:approve");
            }
            for (String permission : List.of("recycle-bin:read", "recycle-bin:restore", "reports:print", "reports:payroll-print")) {
                if (CurrentUser.hasExplicitPermission(permission)) out.add(permission);
            }
            if (scope.abacEnabled()) out.addAll(CompanyRecordScope.MARKERS);
            return List.copyOf(out);
        }
    }       
                     
    /** Stops administrators from removing, through their own role, the access needed to undo the change. */
    static void keepOwnAdministration(String roleName, java.util.Set<String> proposed) {
        if (CurrentUser.isPlatformWorkspace() || !CurrentUser.get().role().equals(roleName)) return;
        if (CompanyRecordScope.of(proposed) != CompanyRecordScope.COMPANY
                || !shared.security.AuthUser.grants(proposed, "admin:read")
                || !shared.security.AuthUser.grants(proposed, "admin:update")) {
            throw ApiException.badRequest(
                    "Your own role must keep Administration View, Administration Edit and whole-company scope.");
        }
    }

    private static void check(Role role, TenantDatabaseScope scope) {
        checkPermissions(role.getPermissions(), scope);
    }

    static void checkPermissions(java.util.Set<String> permissions, TenantDatabaseScope scope) {
        if (permissions != null && permissions.stream().anyMatch(permission -> permission == null
                || permission.startsWith("!") || permission.startsWith("@")
                || (shared.security.PageAccess.isPagePermission(permission) && !shared.security.PageAccess.managed(permission)))) {
            throw ApiException.badRequest("Roles accept supported grant permissions only.");
        }
        CompanyRecordScope.checkDelegation(permissions, scope.abacEnabled());
        EmployeeBankService.checkDelegation(permissions);
        for (String permission : List.of("recycle-bin:read", "recycle-bin:restore", "reports:print", "reports:payroll-print")) {
            if (permissions.contains(permission) && !CurrentUser.hasExplicitPermission(permission)) {
                throw ApiException.forbidden("You cannot administer restricted permissions you do not hold.");
            }
        }
        if (permissions.contains("sensitive:approve") && !CurrentUser.isPlatformWorkspace()
                && !CurrentUser.hasExplicitPermission("sensitive:approve")) {
            throw ApiException.forbidden("You cannot administer the financial approval permission.");
        }
    }
}
