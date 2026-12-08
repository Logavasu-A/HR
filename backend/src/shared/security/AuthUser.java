package shared.security;

import java.util.Set;
import java.util.UUID;

/** The signed-in user, as stored in the security context for each request. */
public record AuthUser(Long id, String username, Long employeeId, String role, Set<String> permissions,
                       UUID tenantId, UUID sessionId) {

    public boolean can(String permission) {
        return grants(permissions, permission);
    }

    public boolean canDirectly(String permission) {
        return grants(permissions, permission, false);
    }

    public static boolean grants(Set<String> permissions, String permission) {
        return grants(permissions, permission, true);
    }

    static boolean grants(Set<String> permissions, String permission, boolean allowDelegation) {
        if (PageAccess.isPagePermission(permission)) return PageAccess.grants(permissions, permission, allowDelegation);
        if (permissions.contains("!" + permission)) return false;
        if (allowDelegation && permissions.contains("@" + permission)) return true;
        if (permission.endsWith(":*") || "*".equals(permission)) {
            String prefix = permission.substring(0, permission.length() - 1);
            if (permissions.stream().anyMatch(value -> value.startsWith("!" + prefix))) return false;
        }
        if (permissions.contains("*") || permissions.contains(permission)) {
            return true;
        }
        int colon = permission.indexOf(':');
        if (colon < 0) return false;
        String module = permission.substring(0, colon);
        String legacy = switch (permission.substring(colon + 1)) {
            case "create", "update", "delete", "cancel", "hire" -> module + ":write";
            case "reject", "submit", "pay" -> module + ":approve";
            default -> null;
        };
        return permissions.contains(module + ":*")
                || (legacy != null && !permissions.contains("!" + legacy) && permissions.contains(legacy));
    }
}
