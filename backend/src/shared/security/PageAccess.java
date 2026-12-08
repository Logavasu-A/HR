package shared.security;

import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.stream.Collectors;

public final class PageAccess {
    private static final List<String> CRUD = List.of("read", "create", "update", "delete");
    private static final String PREFIX = "page-";

    private record Page(String module, String slug, String resource, List<String> actions) {
        private Page(String module, String slug, String resource) {
            this(module, slug, resource, CRUD);
        }

        String permission(String action) {
            return PREFIX + slug + ":" + action;
        }
    }

    private static final List<Page> PAGES = List.of(
            new Page("core", "employees", "employees"),
            new Page("core", "departments", "departments"),
            new Page("core", "designations", "designations"),
            new Page("core", "branches", "branches"),
            new Page("attendance", "attendance", "records"),
            new Page("attendance", "shifts", "shifts"),
            new Page("attendance", "attendance-summary", "summary", List.of("read")),
            new Page("leave", "leave-applications", "applications",
                    List.of("read", "create", "delete", "approve", "reject", "cancel")),
            new Page("leave", "leave-allocations", "allocations"),
            new Page("leave", "leave-types", "types"),
            new Page("leave", "holiday-lists", "holiday-lists"),
            new Page("expense", "expense-claims", "claims",
                    List.of("read", "create", "update", "delete", "approve", "reject", "pay")),
            new Page("expense", "employee-advances", "advances",
                    List.of("read", "create", "update", "delete", "approve", "reject", "pay")),
            new Page("expense", "expense-types", "types"),
            new Page("payroll", "salary-assignments", "assignments"),
            new Page("payroll", "salary-structures", "structures"),
            new Page("payroll", "salary-components", "components"),
            new Page("payroll", "payroll-runs", "runs", List.of("read", "create", "delete", "submit")),
            new Page("recruitment", "job-openings", "openings"),
            new Page("recruitment", "job-applicants", "applicants",
                    List.of("read", "create", "update", "delete", "hire")),
            new Page("recruitment", "interviews", "interviews"),
            new Page("performance", "appraisals", "appraisals",
                    List.of("read", "create", "update", "delete", "submit")),
            new Page("performance", "goals", "goals"),
            new Page("performance", "appraisal-cycles", "cycles")
    );

    private static final Map<String, Page> BY_RESOURCE = PAGES.stream()
            .collect(Collectors.toUnmodifiableMap(page -> page.module() + "/" + page.resource(), page -> page));
    private static final Map<String, Page> BY_PERMISSION = PAGES.stream()
            .flatMap(page -> page.actions().stream().map(action -> Map.entry(page.permission(action), page)))
            .collect(Collectors.toUnmodifiableMap(Map.Entry::getKey, Map.Entry::getValue));
    public static final List<String> OPERATIONS = PAGES.stream()
            .flatMap(page -> page.actions().stream().map(page::permission)).toList();

    private PageAccess() {}

    public static boolean isPagePermission(String permission) {
        return permission.startsWith(PREFIX);
    }

    public static boolean managed(String permission) {
        return BY_PERMISSION.containsKey(permission);
    }

    public static boolean allowedByScope(String permission, CompanyRecordScope scope) {
        Page page = BY_PERMISSION.get(permission);
        return page != null && scope.allows(page.module(), action(permission));
    }

    public static boolean sensitive(String permission) {
        Page page = BY_PERMISSION.get(permission);
        return page != null && ("payroll".equals(page.module())
                || MasterDataAccess.matches("/api/" + page.module() + "/" + page.resource()));
    }

    public static boolean grants(Set<String> permissions, String permission, boolean allowDelegation) {
        Page page = BY_PERMISSION.get(permission);
        if (page == null || permissions.contains("!" + permission)) return false;
        String modulePermission = page.module() + ":" + action(permission);
        if (permissions.contains("!" + modulePermission) || permissions.contains("!" + page.module() + ":*")) {
            return false;
        }
        return permissions.contains(permission) || AuthUser.grants(permissions, modulePermission, allowDelegation);
    }

    public static boolean mayDelegate(AuthUser actor, String permission) {
        if (!actor.canDirectly(permission)) return false;
        if (isPagePermission(permission)) {
            Page page = BY_PERMISSION.get(permission);
            return page != null && allowedByScope(permission, CompanyRecordScope.of(actor.permissions()))
                    && (!MasterDataAccess.matches("/api/" + page.module() + "/" + page.resource())
                        || MasterDataAccess.allows(actor.permissions(), action(permission)));
        }
        // A module grant can affect every corresponding page, including pages with a user-level denial.
        return mayDelegateModule(actor.permissions(), permission);
    }

    static boolean mayDelegateModule(Set<String> permissions, String permission) {
        return AuthUser.grants(permissions, permission, false)
                && PAGES.stream().filter(page -> "*".equals(permission) || permission.startsWith(page.module() + ":"))
                .allMatch(page -> page.actions().stream()
                        .filter(action -> covers(permission, page.module(), action))
                        .noneMatch(action -> permissions.contains("!" + page.permission(action))));
    }

    static boolean allowsRequest(AuthUser user, String[] path, String action) {
        String module = path[2];
        Page page = path.length >= 4 ? BY_RESOURCE.get(module + "/" + path[3]) : null;
        if (page == null || !page.actions().contains(action)) return user.can(module + ":" + action);
        return user.can(page.permission(action));
    }

    private static String action(String permission) {
        return permission.substring(permission.indexOf(':') + 1);
    }

    private static boolean covers(String permission, String module, String action) {
        return AuthUser.grants(Set.of(permission), module + ":" + action);
    }
}
