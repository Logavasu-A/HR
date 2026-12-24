package shared.security;

import java.util.ArrayList;
import java.util.List;
import java.util.Set;

public final class CompanyPermissions {
    public static final List<String> MODULES = List.of(
            "dashboard", "core", "attendance", "leave", "payroll", "recruitment", "expense", "performance", "admin");
    public static final Set<String> EXPLICIT = Set.of("employee-bank:read", "employee-bank:write", "sensitive:approve",
            "recycle-bin:read", "recycle-bin:restore", "reports:print", "reports:payroll-print");
    public static final List<String> OPERATIONS = operations();

    private CompanyPermissions() {}

    private static List<String> operations() {
        var values = new ArrayList<String>();
        for (String module : MODULES) {
            values.add(module + ":read");
            if (!module.equals("dashboard")) {
                for (String action : List.of("create", "update", "delete")) values.add(module + ":" + action);
            }
        }
        values.addAll(List.of("leave:approve", "leave:reject", "leave:cancel",
                "expense:approve", "expense:reject", "expense:pay",
                "payroll:submit", "recruitment:hire", "performance:submit"));
        values.addAll(MasterDataAccess.OPERATIONS);
        values.addAll(PageAccess.OPERATIONS);
        return List.copyOf(values);
    }

    public static boolean sensitive(String permission) {
        return EXPLICIT.contains(permission) || permission.startsWith("admin:") || permission.startsWith("payroll:")
                || MasterDataAccess.OPERATIONS.contains(permission) || PageAccess.sensitive(permission);
    }

    public static boolean addsSensitiveAccess(Set<String> before, Set<String> after) {
        return (CompanyRecordScope.of(before) != CompanyRecordScope.COMPANY
                && CompanyRecordScope.of(after) == CompanyRecordScope.COMPANY)
                // payroll:approve is a role-only grant, so it is not listed in OPERATIONS.
                || java.util.stream.Stream.of(OPERATIONS.stream().filter(CompanyPermissions::sensitive),
                        EXPLICIT.stream(), java.util.stream.Stream.of("payroll:approve"))
                .flatMap(java.util.function.Function.identity())
                .anyMatch(permission -> held(after, permission) && !held(before, permission));
    }

    private static boolean held(Set<String> permissions, String permission) {
        return CompanyRecordScope.of(permissions) == CompanyRecordScope.COMPANY
                && (EXPLICIT.contains(permission) || MasterDataAccess.OPERATIONS.contains(permission)
                || PageAccess.isPagePermission(permission) ? permissions.contains(permission)
                : AuthUser.grants(permissions, permission));
    }
}
