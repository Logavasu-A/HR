package shared.security;

import java.util.List;
import java.util.Set;
import java.util.regex.Pattern;

public final class MasterDataAccess {
    public static final String PREFIX = "master-data:";
    public static final List<String> OPERATIONS = List.of(
            PREFIX + "read", PREFIX + "create", PREFIX + "update", PREFIX + "delete");
    private static final Pattern ROUTES = Pattern.compile(
            "/api/(?:core/(?:branches|departments|designations)|attendance/shifts|leave/(?:types|holiday-lists)"
                    + "|expense/types|payroll/(?:components|structures))(?:/\\d+)?");

    private MasterDataAccess() {}

    public static boolean matches(String path) {
        return ROUTES.matcher(path).matches();
    }

    public static boolean allows(Set<String> permissions, String action) {
        String permission = PREFIX + action;
        if (permissions.contains("!" + permission)) return false;
        // A role with explicit master grants uses those grants as an allowlist.
        return permissions.contains(permission) || OPERATIONS.stream().noneMatch(permissions::contains);
    }
}
