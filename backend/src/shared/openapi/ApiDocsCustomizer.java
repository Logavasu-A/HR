package shared.openapi;

import java.util.ArrayList;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.TreeMap;

import io.swagger.v3.oas.models.OpenAPI;
import io.swagger.v3.oas.models.Operation;
import io.swagger.v3.oas.models.PathItem;
import io.swagger.v3.oas.models.media.ArraySchema;
import io.swagger.v3.oas.models.media.BooleanSchema;
import io.swagger.v3.oas.models.media.ComposedSchema;
import io.swagger.v3.oas.models.media.Content;
import io.swagger.v3.oas.models.media.IntegerSchema;
import io.swagger.v3.oas.models.media.MediaType;
import io.swagger.v3.oas.models.media.ObjectSchema;
import io.swagger.v3.oas.models.media.Schema;
import io.swagger.v3.oas.models.media.StringSchema;
import io.swagger.v3.oas.models.parameters.HeaderParameter;
import io.swagger.v3.oas.models.parameters.Parameter;
import io.swagger.v3.oas.models.responses.ApiResponse;
import io.swagger.v3.oas.models.security.SecurityRequirement;
import modules.platform.OwnerWorkspacePrincipal;
import org.springdoc.core.customizers.GlobalOpenApiCustomizer;
import org.springdoc.core.customizers.GlobalOperationCustomizer;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.boot.autoconfigure.condition.ConditionalOnProperty;
import org.springframework.core.ResolvableType;
import org.springframework.stereotype.Component;
import org.springframework.web.method.HandlerMethod;
import shared.common.CrudController;
import shared.common.CrudResourceController;

/** Fills in what is the same for many endpoints: CRUD wording, security, headers, errors and examples. */
@Component
@ConditionalOnProperty(name = "app.docs.enabled", havingValue = "true")
public class ApiDocsCustomizer implements GlobalOperationCustomizer, GlobalOpenApiCustomizer {

    private static final Set<String> PUBLIC = Set.of(
            "POST /api/auth/login", "POST /api/auth/accept-admin-invite", "POST /api/platform/auth/login");
    private static final Set<String> OPEN_MODULES = Set.of("auth", "me", "notifications", "sensitive");
    private static final Set<String> RECORD_ACTIONS = Set.of("approve", "reject", "submit", "pay", "cancel", "hire");
    private static final Set<String> RECYCLED = Set.of("Employee", "AppUser", "Branch", "Department", "Designation",
            "ShiftType", "LeaveType", "ExpenseType");

    private static final Map<String, String> PARAMETERS = Map.ofEntries(
            Map.entry("page", "Page number starting at 0. Leave out to get a plain array."),
            Map.entry("size", "Rows per page, 1 to 200."),
            Map.entry("q", "Search text, at most 120 characters."),
            Map.entry("search", "Search text."),
            Map.entry("id", "Record id."),
            Map.entry("taskId", "Checklist task id."),
            Map.entry("employeeId", "Employee id."),
            Map.entry("companyId", "Company id."),
            Map.entry("year", "Calendar year, for example 2026."),
            Map.entry("month", "Month, 1 to 12."),
            Map.entry("from", "Start of the range (inclusive)."),
            Map.entry("until", "End of the range."),
            Map.entry("to", "End of the range (inclusive)."),
            Map.entry("date", "Balance as on this date."),
            Map.entry("status", "Filter by status."),
            Map.entry("sort", "Sort order."),
            Map.entry("action", "Filter by action name."),
            Map.entry("source", "Filter by where the event came from."),
            Map.entry("outcome", "Filter by outcome."),
            Map.entry("approvalId", "Financial approval id."),
            Map.entry("kind", "Record type."),
            Map.entry("module", "Module whose report is being printed."));

    private final boolean adminView;
    private final boolean financeControls;

    public ApiDocsCustomizer(@Value("${app.platform.admin-view.enabled:false}") boolean adminView,
                             @Value("${app.finance.controls:false}") boolean financeControls) {
        this.adminView = adminView;
        this.financeControls = financeControls;
    }

    /** Wording for the CRUD methods every master and record controller inherits. */
    @Override
    public Operation customize(Operation operation, HandlerMethod handler) {
        Class<?> declaring = handler.getMethod().getDeclaringClass();
        if (declaring != CrudResourceController.class && declaring != CrudController.class) return operation;

        Class<?> entity = ResolvableType.forClass(handler.getBeanType()).as(CrudResourceController.class)
                .resolveGeneric(0);
        if (entity == null) return operation;
        String one = entity == modules.admin.model.AppUser.class ? "user" : words(entity.getSimpleName());
        String many = one.endsWith("ch") ? one + "es" : one + "s";
        operation.setOperationId(handler.getMethod().getName() + entity.getSimpleName());
        switch (handler.getMethod().getName()) {
            case "list" -> {
                operation.setSummary("List " + many);
                operation.setDescription("All " + many + " as an array, or one page when `page` is sent. "
                        + "`q` searches the columns shown in the list.");
                json(operation, listOf(entity.getSimpleName()));
            }
            case "get" -> operation.setSummary("Get one " + one);
            case "create" -> operation.setSummary("Create " + article(one) + one);
            case "update" -> {
                operation.setSummary("Update " + article(one) + one);
                operation.setDescription("Replaces the whole record: send every field you want to keep.");
            }
            case "delete" -> {
                operation.setSummary("Delete " + article(one) + one);
                if (RECYCLED.contains(entity.getSimpleName())) {
                    operation.setDescription("Moves the record to the Recycle Bin, from where it can be restored.");
                }
            }
            default -> { }
        }
        return operation;
    }

    @Override
    public void customise(OpenAPI api) {
        if (api.getPaths() == null) return;
        ApiSchemas.register(api);
        // Alphabetical paths keep the JSON stable between restarts.
        var sorted = new io.swagger.v3.oas.models.Paths();
        new TreeMap<>(api.getPaths()).forEach(sorted::addPathItem);
        api.setPaths(sorted);
        api.getPaths().forEach((path, item) -> item.readOperationsMap()
                .forEach((method, operation) -> describe(path, method, operation)));
        ApiSchemas.enrich(api);
    }

    private void describe(String path, PathItem.HttpMethod httpMethod, Operation operation) {
        String method = httpMethod.name();
        String key = method + " " + path;
        String[] parts = path.split("/");
        String module = parts.length > 2 ? parts[2] : "";
        boolean open = PUBLIC.contains(key);
        boolean platform = "platform".equals(module);
        boolean write = !"GET".equals(method);

        if (open) {
            operation.setSecurity(List.of());
        } else if (platform) {
            operation.setSecurity(List.of(new SecurityRequirement().addList(ApiDocsConfig.PLATFORM_TOKEN)));
        } else {
            var security = new ArrayList<SecurityRequirement>();
            security.add(new SecurityRequirement().addList(ApiDocsConfig.COMPANY_TOKEN));
            if (adminView && (OwnerWorkspacePrincipal.supports(module) || "{module}".equals(module))) {
                security.add(new SecurityRequirement().addList(ApiDocsConfig.PLATFORM_TOKEN)
                        .addList(ApiDocsConfig.WORKSPACE));
            }
            operation.setSecurity(security);
        }

        if (operation.getParameters() != null) {
            for (Parameter parameter : operation.getParameters()) {
                if (parameter.getDescription() == null) parameter.setDescription(PARAMETERS.get(parameter.getName()));
            }
        }

        if (!open && !platform && !OPEN_MODULES.contains(module)) {
            append(operation, "**Permission:** " + permission(method, path, module));
        }
        if ("me".equals(module)) {
            append(operation, "Works only on the signed-in user's own data.");
        }

        boolean financial = financeControls && ("payroll".equals(module) || path.endsWith("/bank-details"));
        boolean financialChange = financial && write;
        if (financialChange) {
            operation.addParametersItem(header("X-HRMS-Confirm", "Must be `true` to confirm a financial change.", "true"));
            operation.addParametersItem(header("X-HRMS-Reason", "Why the change is being made.", "Annual salary revision"));
        }

        errors(operation, path, method, open, financial, financialChange);
        ApiSchemas.requestExample(operation, key);
    }

    /** Mirrors PermissionManager, in words. */
    private static String permission(String method, String path, String module) {
        if ("recycle-bin".equals(module)) {
            return "GET".equals(method) ? "`recycle-bin:read`" : "`recycle-bin:read` and `recycle-bin:restore`";
        }
        if (path.endsWith("/print-preview")) return "`reports:print` (`reports:payroll-print` for payroll) and module read";
        String last = path.substring(path.lastIndexOf('/') + 1);
        String action = switch (method) {
            case "GET" -> "read";
            case "POST" -> RECORD_ACTIONS.contains(last) ? last : "create";
            case "DELETE" -> "delete";
            default -> "update";
        };
        if (path.matches("/api/admin/users/\\{id}/access(/role)?") && "POST".equals(method)) action = "update";
        if ("admin".equals(module) && "POST".equals(method)
                && ("decision".equals(last) || "/api/admin/access/roles".equals(path))) action = "read";
        String text = "`" + module + ":" + action + "` or the matching page permission";
        if (path.endsWith("/bank-details")) {
            text += ", whole-company scope and `employee-bank:" + ("GET".equals(method) ? "read" : "write") + "`";
        }
        return text;
    }

    private void errors(Operation operation, String path, String method, boolean open, boolean financial,
                        boolean financialChange) {
        boolean write = !"GET".equals(method);
        boolean input = operation.getRequestBody() != null
                || (operation.getParameters() != null && !operation.getParameters().isEmpty());
        if (input) error(operation, "400", "Invalid input or a business rule failed", "name must not be blank");
        if (path.endsWith("/login")) {
            error(operation, "401", "Wrong sign-in details", "Invalid company code or sign-in credentials");
        } else if (!open) {
            error(operation, "401", "Missing, expired or revoked token", null);
            error(operation, "403", "Signed in but not allowed", "You do not have permission to do this.");
        }
        if (path.contains("{")) error(operation, "404", "Record not found", "Record 42 not found");
        if (write && !open) {
            error(operation, "409", "Duplicate, or still used by other records",
                    "This record duplicates an existing one or is still used by other records.");
        }
        if ("POST /api/auth/login".equals(method + " " + path)) {
            error(operation, "429", "Too many failed attempts",
                    "Too many failed sign-in attempts. Try again in 5 minutes.");
        }
        if (financial) {
            error(operation, "428", "Password step-up (or, for changes, confirmation) is needed",
                    "Verify your password to unlock financial access.");
        }
        if (financialChange) {
            error(operation, "202", "Queued for a second reviewer",
                    "A different authorized reviewer must approve this change. Repeat the same change after approval.");
            error(operation, "413", "Change is larger than 128 KB", "Financial change exceeds the permitted size.");
        }
    }

    private static void error(Operation operation, String status, String description, String example) {
        var media = new MediaType().schema(new Schema<>().$ref("#/components/schemas/ApiError"));
        if (example != null) media.example(Map.of("message", example));
        ApiResponse response = new ApiResponse().description(description);
        // 401 comes from Spring Security with an empty body.
        if (!("401".equals(status) && example == null)) {
            response.content(new Content().addMediaType("application/json", media));
        }
        operation.getResponses().putIfAbsent(status, response);
    }

    private static Parameter header(String name, String description, String example) {
        return new HeaderParameter().name(name).description(description).required(false)
                .schema(new StringSchema()).example(example);
    }

    static Schema<?> listOf(String schema) {
        var item = new Schema<>().$ref("#/components/schemas/" + schema);
        Schema<?> page = new ObjectSchema()
                .addProperty("content", new ArraySchema().items(item))
                .addProperty("page", new IntegerSchema().example(0))
                .addProperty("size", new IntegerSchema().example(20))
                .addProperty("totalElements", new IntegerSchema().example(1))
                .addProperty("totalPages", new IntegerSchema().example(1))
                .addProperty("first", new BooleanSchema().example(true))
                .addProperty("last", new BooleanSchema().example(true))
                .title("Page (when page is sent)");
        return new ComposedSchema().addOneOfItem(new ArraySchema().items(item).title("Array")).addOneOfItem(page);
    }

    static void json(Operation operation, Schema<?> schema) {
        ApiResponse ok = operation.getResponses().get("200");
        if (ok != null) {
            ok.setContent(new Content().addMediaType("application/json", new MediaType().schema(schema)));
        }
    }

    private static void append(Operation operation, String text) {
        String before = operation.getDescription();
        operation.setDescription(before == null || before.isBlank() ? text : before + "\n\n" + text);
    }

    private static String words(String camelCase) {
        return camelCase.replaceAll("(?<=[a-z])(?=[A-Z])", " ").toLowerCase(java.util.Locale.ROOT);
    }

    private static String article(String noun) {
        return "aeiou".indexOf(noun.charAt(0)) >= 0 && !noun.startsWith("user") ? "an " : "a ";
    }
}
