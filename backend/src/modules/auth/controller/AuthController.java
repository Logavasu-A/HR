package modules.auth.controller;

import io.swagger.v3.oas.annotations.Operation;
import io.swagger.v3.oas.annotations.tags.Tag;
import shared.security.PasswordPolicy;

import modules.auth.model.ChangePasswordRequest;
import modules.auth.model.LoginRequest;

import java.util.LinkedHashMap;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.UUID;
import java.util.function.Consumer;

import org.springframework.http.HttpStatus;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.security.crypto.password.PasswordEncoder;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RestController;

import shared.common.ApiException;
import modules.admin.model.AuditLog;
import modules.admin.repository.AuditLogRepo;
import modules.admin.model.AppUser;
import modules.admin.repository.UserRepo;
import shared.security.JwtService;
import shared.security.CurrentUser;
import shared.security.CompanySessions;
import shared.security.CompanyRecordScope;
import shared.security.CompanyAccess;
import shared.security.LoginThrottle;

import jakarta.servlet.http.HttpServletRequest;
import jakarta.persistence.EntityManagerFactory;
import org.hibernate.SessionFactory;
import shared.tenancy.CompanyTenancy;
import shared.tenancy.TenantDatabaseScope;
import lombok.RequiredArgsConstructor;
import lombok.extern.slf4j.Slf4j;

@Tag(name = "Auth · Company sign-in", description = "Company users: sign in, sign out and password.")
@Slf4j
@RestController
@RequestMapping("/api/auth")
@RequiredArgsConstructor
public class AuthController {

    private final UserRepo users;
    private final EntityManagerFactory entities;
    private final PasswordEncoder encoder;
    private final JwtService jwt;
    private final CompanySessions sessions;
    private final TenantDatabaseScope tenantScope;
    private final AuditLogRepo audit;
    private final JdbcTemplate jdbc;
    private final CompanyAccess access;
    private final LoginThrottle throttle;
    private volatile String unknownUserHash;

    @Operation(summary = "Sign in and get a company token")
    @PostMapping("/login")
    public Map<String, Object> login(@RequestBody LoginRequest req, HttpServletRequest http) {
        String username = req.username() == null ? "" : req.username().trim();
        String companyCode = (req.companyCode() == null || req.companyCode().trim().isEmpty()) ? "initial" : req.companyCode().trim();
        var account = sessions.findAccount(companyCode, username).orElse(null);
        String throttleKey = account != null ? LoginThrottle.accountKey(account.tenantId(), account.userId())
                : "unknown:" + companyCode.toLowerCase(Locale.ROOT) + ":" + username.toLowerCase(Locale.ROOT);
        // Unknown names are limited the same way, so a lock does not reveal which accounts exist.
        if (!throttle.tryAttempt(throttleKey)) {
            throw new ApiException(HttpStatus.TOO_MANY_REQUESTS,
                    "Too many failed sign-in attempts. Try again in 5 minutes.");
        }
        if (account == null) {
            rejectUnknown(companyCode, username, req.password(), http);
            throw invalidLogin();
        }

        if (tenantScope.enabled()) {
            Map<String, Object> result = tenantScope.transaction(account.tenantId(), status -> {
                Map<String, Object> user = verify(users.findById(account.userId()).orElse(null), req, http, audit::save);
                if (user != null) {
                    applyAccess(user, account);
                    enrichCompany(user, account.tenantId());
                }
                return user == null ? null : Map.of("token", jwt.create(account), "user", user);
            });
            if (result == null) throw invalidLogin();
            throttle.clear(throttleKey);
            return result;
        }

        var factory = entities.unwrap(SessionFactory.class);
        Map<String, Object> info;
        CompanyTenancy.attach(account.tenantId());
        try {
            info = factory.fromTransaction(session -> verify(
                    session.find(AppUser.class, account.userId()), req, http, session::persist));
        } finally {
            CompanyTenancy.clear();
        }
        if (info == null) throw invalidLogin();
        throttle.clear(throttleKey);
        enrichCompany(info, account.tenantId());
        Map<String, Object> response = new LinkedHashMap<>();
        response.put("token", jwt.create(account));
        response.put("user", info);
        return response;
    }

    /** Takes as long as a real password check and leaves an audit record when the company exists. */
    private void rejectUnknown(String companyCode, String username, String password, HttpServletRequest http) {
        if (password != null) {
            if (unknownUserHash == null) unknownUserHash = encoder.encode(UUID.randomUUID().toString());
            encoder.matches(password, unknownUserHash);
        }
        var tenant = sessions.findCompany(companyCode).orElse(null);
        if (tenant == null) {
            log.warn("Sign-in failed for an unknown company code from {}", http.getRemoteAddr());
            return;
        }
        AuditLog entry = AuditLog.of(username.length() > 80 ? username.substring(0, 80) : username,
                "LOGIN_FAILED", "POST", "/api/auth/login", 401, http.getRemoteAddr());
        if (tenantScope.enabled()) {
            tenantScope.transaction(tenant, status -> audit.save(entry));
            return;
        }
        CompanyTenancy.attach(tenant);
        try {
            entities.unwrap(SessionFactory.class).inTransaction(session -> session.persist(entry));
        } finally {
            CompanyTenancy.clear();
        }
    }

    private void enrichCompany(Map<String, Object> userMap, UUID tenantId) {
        if (tenantId == null) return;
        userMap.put("companyId", tenantId);
        try {
            List<Map<String, Object>> rows = jdbc.queryForList(
                    "select name, code, currency from company where id = ?", tenantId);
            if (!rows.isEmpty()) {
                userMap.put("companyName", rows.getFirst().get("name"));
                userMap.put("companyCode", rows.getFirst().get("code"));
                userMap.put("companyCurrency", rows.getFirst().get("currency"));
            }
        } catch (Exception ignored) {}
    }

    private void applyAccess(Map<String, Object> info, CompanySessions.Account account) {
        var user = users.findById(account.userId()).orElseThrow(this::invalidLogin);
        var permissions = access.effective(account.tenantId(), account.userId(), user.getRole().getPermissions());
        info.put("permissions", CompanyRecordScope.of(permissions).displayPermissions(permissions));
        info.put("accessManagement", access.enabled());
        info.put("workflows", access.workflowsEnabled());
    }

    private Map<String, Object> verify(AppUser user, LoginRequest request, HttpServletRequest http,
                                       Consumer<AuditLog> writeAudit) {
        boolean matches = user != null && request.password() != null
                && encoder.matches(request.password(), user.getPasswordHash());
        boolean ok = matches && user.isActive();
        writeAudit.accept(AuditLog.of(user == null ? null : user.getUsername(),
                ok ? "LOGIN" : "LOGIN_FAILED", "POST", "/api/auth/login",
                ok ? 200 : 401, http.getRemoteAddr()));
        return ok ? userInfo(user) : null;
    }

    private ApiException invalidLogin() {
        return new ApiException(HttpStatus.UNAUTHORIZED, "Invalid company code or sign-in credentials");
    }

    @Operation(summary = "End the current session")
    @PostMapping("/logout")
    public void logout() {
        sessions.revoke(CurrentUser.get());
    }

    @Operation(summary = "Current user, permissions and company")
    @GetMapping("/me")
    public Map<String, Object> me() {
        AppUser u = users.findById(CurrentUser.get().id())
                .orElseThrow(() -> new ApiException(HttpStatus.UNAUTHORIZED, "Not signed in"));
        Map<String, Object> info = userInfo(u);
        var permissions = CurrentUser.get().permissions();
        info.put("permissions", CompanyRecordScope.of(permissions).displayPermissions(permissions));
        info.put("accessManagement", access.enabled());
        info.put("workflows", access.workflowsEnabled());
        enrichCompany(info, CurrentUser.tenantId());
        return info;
    }

    @Operation(summary = "Change your own password")
    @PostMapping("/change-password")
    public void changePassword(@RequestBody ChangePasswordRequest req) {
        AppUser user = users.findById(CurrentUser.get().id())
                .orElseThrow(() -> new ApiException(HttpStatus.UNAUTHORIZED, "Not signed in"));
        if (req.currentPassword() == null || !encoder.matches(req.currentPassword(), user.getPasswordHash())) {
            throw ApiException.badRequest("Current password is wrong");
        }
        PasswordPolicy.validateCompanyUserPassword(req.newPassword());
        user.setPasswordHash(encoder.encode(req.newPassword()));
        users.save(user);
        var current = CurrentUser.get();
        sessions.revokeOthers(current.id(), current.tenantId(), current.sessionId());
    }

    public static Map<String, Object> userInfo(AppUser u) {
        Map<String, Object> map = new LinkedHashMap<>();
        map.put("id", u.getId());
        map.put("username", u.getUsername());
        map.put("email", u.getEmail());
        map.put("role", u.getRole().getName());
        var scope = CompanyRecordScope.of(u.getRole().getPermissions());
        map.put("recordScope", scope.name());
        map.put("permissions", scope.displayPermissions(u.getRole().getPermissions()));
        if (u.getEmployee() != null) {
            map.put("employeeId", u.getEmployee().getId());
            map.put("employeeName", u.getEmployee().getFullName());
            map.put("employeeCode", u.getEmployee().getEmployeeCode());
        }
        return map;
    }
}
