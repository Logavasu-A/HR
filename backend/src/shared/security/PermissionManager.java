package shared.security;

import java.util.Set;
import java.util.function.Supplier;

import modules.platform.OwnerWorkspacePrincipal;
import org.springframework.security.authorization.AuthorizationDecision;
import org.springframework.security.authorization.AuthorizationManager;
import org.springframework.security.core.Authentication;
import org.springframework.security.web.access.intercept.RequestAuthorizationContext;
import org.springframework.stereotype.Component;

/**
 * Role-based permission check for every API call.
 *
 * URLs look like /api/{module}/... and each needs the permission "{module}:{action}":
 *   GET                                  -> read
 *   POST .../approve, /reject, /submit   -> approve
 *   any other POST, PUT, DELETE          -> write
 * The modules auth, me and notifications are open to every signed-in user.
 */
@Component
public class PermissionManager implements AuthorizationManager<RequestAuthorizationContext> {

    private static final Set<String> OPEN_MODULES = Set.of("auth", "me", "notifications", "sensitive");
    private static final Set<String> RECORD_ACTIONS = Set.of("approve", "reject", "submit", "pay", "cancel", "hire");

    @Override
    public AuthorizationDecision check(Supplier<Authentication> authentication, RequestAuthorizationContext context) {
        Authentication auth = authentication.get();
        if (auth != null && auth.getPrincipal() instanceof OwnerWorkspacePrincipal) {
            String[] parts = context.getRequest().getServletPath().split("/");
            return new AuthorizationDecision(parts.length >= 3 && OwnerWorkspacePrincipal.supports(parts[2]));
        }
        if (auth == null || !(auth.getPrincipal() instanceof AuthUser user)) {
            return new AuthorizationDecision(false);
        }
        // "", "api", module, ...
        String[] seg = context.getRequest().getRequestURI().split("/");
        var scope = CompanyRecordScope.of(user.permissions());
        if (scope == CompanyRecordScope.DENY) return new AuthorizationDecision(false);
        if (seg.length < 3 || OPEN_MODULES.contains(seg[2])) {
            return new AuthorizationDecision(true);
        }
        String module = seg[2];
        String method = context.getRequest().getMethod();
        if ("recycle-bin".equals(module)) {
            boolean read = CurrentUser.hasExplicitPermission("recycle-bin:read");
            boolean allowed = ("GET".equals(method) || "HEAD".equals(method)) ? read
                    : "POST".equals(method) && read && CurrentUser.hasExplicitPermission("recycle-bin:restore");
            return new AuthorizationDecision(allowed);
        }
        String action;
        String last = seg[seg.length - 1];
        String path = context.getRequest().getServletPath();
        if (path.matches("/api/(core|attendance|leave|expense|payroll)/print-preview")) {
            String permission = "payroll".equals(module) ? "reports:payroll-print" : "reports:print";
            return new AuthorizationDecision("GET".equals(method)
                    && scope.allows(module, "read") && user.can(module + ":read")
                    && user.permissions().contains(permission) && !user.permissions().contains("!" + permission));
        }
        if ("GET".equals(method) || "HEAD".equals(method)) {
            action = "read";
        } else if ("POST".equals(method) && RECORD_ACTIONS.contains(last)) {
            action = last;
        } else {
            action = switch (method) {
                case "POST" -> "create";
                case "PUT", "PATCH" -> "update";
                case "DELETE" -> "delete";
                default -> "write";
            };
        }
        if (path.contains("/bank-details") && (scope != CompanyRecordScope.COMPANY || !user.can("core:" + action))) {
            return new AuthorizationDecision(false);
        }
        if ("POST".equals(method) && context.getRequest().getServletPath().matches("/api/admin/users/[0-9]+/access(/role)?")) action = "update";
        if ("admin".equals(module) && "POST".equals(method) && "decision".equals(last)) action = "read";
        if ("POST".equals(method) && "/api/admin/access/roles".equals(context.getRequest().getServletPath())) action = "read";
        return new AuthorizationDecision(scope.allows(module, action) && PageAccess.allowsRequest(user, seg, action)
                && (!MasterDataAccess.matches(path) || MasterDataAccess.allows(user.permissions(), action)));
    }
}
