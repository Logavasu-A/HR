package shared.openapi;

import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.Set;

import io.swagger.v3.core.converter.ModelConverters;
import io.swagger.v3.core.util.Json;
import io.swagger.v3.oas.models.OpenAPI;
import io.swagger.v3.oas.models.Operation;
import io.swagger.v3.oas.models.media.ObjectSchema;
import io.swagger.v3.oas.models.media.Schema;
import io.swagger.v3.oas.models.media.StringSchema;
import modules.admin.model.AuditLog;
import modules.attendance.model.Attendance;
import modules.expense.model.ExpenseClaim;
import modules.leave.model.LeaveApplication;
import modules.payroll.model.PayrollRun;
import modules.payroll.model.SalarySlip;
import modules.performance.model.Appraisal;
import modules.performance.model.Goal;

/**
 * Schema rules that are not visible as annotations, and example values.
 * Every example is made up: never put real people, accounts or secrets here.
 */
final class ApiSchemas {

    private ApiSchemas() {}

    /** Lists whose controller returns Object, so springdoc cannot see the element type. */
    private static final Map<String, Class<?>> LISTS = Map.of(
            "/api/payroll/runs", PayrollRun.class,
            "/api/payroll/runs/{id}/slips", SalarySlip.class,
            "/api/me/leaves", LeaveApplication.class,
            "/api/me/attendance", Attendance.class,
            "/api/me/payslips", SalarySlip.class,
            "/api/me/expenses", ExpenseClaim.class,
            "/api/me/goals", Goal.class,
            "/api/me/appraisals", Appraisal.class,
            "/api/admin/audit-logs", AuditLog.class);

    /** Set by the server; hidden from request examples and marked read only. */
    private static final Set<String> SERVER_FIELDS = Set.of("createdAt", "updatedAt", "createdBy", "updatedBy",
            "fullName", "totalDays", "totalAmount", "decidedBy", "decidedAt", "finalScore", "slipCount", "totalNet",
            "skipped");

    private static final Map<String, Object> EXAMPLES = Map.ofEntries(
            Map.entry("id", 1), Map.entry("companyCode", "DEMO"), Map.entry("username", "demo.user"),
            Map.entry("password", "Example-Passw0rd"), Map.entry("currentPassword", "Example-Passw0rd"),
            Map.entry("newPassword", "Example-Passw0rd-2"), Map.entry("firstName", "Asha"),
            Map.entry("lastName", "Kumar"), Map.entry("fullName", "Asha Kumar"),
            Map.entry("employeeCode", "EMP-0001"), Map.entry("email", "asha.kumar@example.com"),
            Map.entry("contactEmail", "hr@example.com"), Map.entry("adminEmail", "admin@example.com"),
            Map.entry("phone", "+91 90000 00000"), Map.entry("address", "12 Example Street, Chennai"),
            Map.entry("description", "Sample description"), Map.entry("remarks", "Approved as requested"),
            Map.entry("reason", "Family function"), Map.entry("title", "Improve onboarding time"),
            Map.entry("purpose", "Travel advance"), Map.entry("timezone", "Asia/Kolkata"),
            Map.entry("currency", "INR"), Map.entry("code", "DEMO"), Map.entry("abbr", "BASIC"),
            Map.entry("weeklyOffs", "SATURDAY,SUNDAY"), Map.entry("bankName", "Example Bank"),
            Map.entry("bankAccountNo", "000000000000"), Map.entry("source", "Referral"),
            Map.entry("resumeUrl", "https://example.com/resume.pdf"), Map.entry("permission", "leave:read"),
            Map.entry("note", "Documents verified"), Map.entry("feedback", "Consistent, good work"));

    static void register(OpenAPI api) {
        for (Class<?> type : LISTS.values()) {
            ModelConverters.getInstance().readAll(type).forEach((name, schema) -> {
                if (api.getComponents().getSchemas() == null || !api.getComponents().getSchemas().containsKey(name)) {
                    api.getComponents().addSchemas(name, schema);
                }
            });
        }
        api.getComponents().addSchemas("ApiError", new ObjectSchema()
                .description("Body of an error response.")
                .addProperty("message", new StringSchema().description("Sentence that can be shown to the user.")
                        .example("Record 42 not found"))
                .addProperty("code", new StringSchema()
                        .description("Present on financial control answers, for example STEP_UP_REQUIRED.")));
    }

    static void enrich(OpenAPI api) {
        api.getPaths().forEach((path, item) -> {
            Class<?> type = LISTS.get(path);
            if (type != null && item.getGet() != null) {
                ApiDocsCustomizer.json(item.getGet(), ApiDocsCustomizer.listOf(type.getSimpleName()));
            }
        });
        var schemas = api.getComponents().getSchemas();
        schemas.forEach((name, schema) -> properties(schema).forEach((field, property) -> {
            if (property.get$ref() != null) return;
            if (SERVER_FIELDS.contains(field)) property.setReadOnly(true);
            Object example = EXAMPLES.get(field);
            boolean text = "string".equals(type(property));
            boolean number = "integer".equals(type(property));
            if (property.getExample() == null && property.getEnum() == null && property.getFormat() == null
                    && ((text && example instanceof String) || (number && example instanceof Integer))) {
                property.setExample(example);
            }
            if (field.equals("password") || field.endsWith("Password") || field.equals("secret")) {
                property.setFormat("password");
                property.setWriteOnly(true);
            }
        }));
        require(schemas, "LoginRequest", "username", "password");
        require(schemas, "ChangePasswordRequest", "currentPassword", "newPassword");
        require(schemas, "RunRequest", "year", "month");
        require(schemas, "ProgressRequest", "progress");
        require(schemas, "SelfRatingRequest", "selfRating");
        length(schemas, "ChangePasswordRequest", "newPassword", 8, 72);
        length(schemas, "AppUser", "password", 8, 72);
        range(schemas, "ProgressRequest", "progress", 0, 100);
        range(schemas, "SelfRatingRequest", "selfRating", 1, 5);
        range(schemas, "RunRequest", "month", 1, 12);
    }

    @SuppressWarnings("unchecked")
    private static Map<String, Schema<?>> properties(Schema<?> schema) {
        return schema.getProperties() == null ? Map.of() : (Map<String, Schema<?>>) (Map<?, ?>) schema.getProperties();
    }

    private static String type(Schema<?> schema) {
        if (schema.getType() != null) return schema.getType();
        return schema.getTypes() == null || schema.getTypes().isEmpty() ? null : schema.getTypes().iterator().next();
    }

    @SuppressWarnings("rawtypes")
    private static void require(Map<String, Schema> schemas, String name, String... fields) {
        Schema<?> schema = schemas.get(name);
        if (schema == null) return;
        for (String field : fields) {
            if (schema.getRequired() == null || !schema.getRequired().contains(field)) schema.addRequiredItem(field);
        }
    }

    @SuppressWarnings("rawtypes")
    private static void length(Map<String, Schema> schemas, String name, String field, int min, int max) {
        Schema<?> schema = schemas.get(name);
        Schema<?> property = schema == null ? null : properties(schema).get(field);
        if (property != null) property.minLength(min).maxLength(max);
    }

    @SuppressWarnings("rawtypes")
    private static void range(Map<String, Schema> schemas, String name, String field, int min, int max) {
        Schema<?> schema = schemas.get(name);
        Schema<?> property = schema == null ? null : properties(schema).get(field);
        if (property != null) {
            property.setMinimum(java.math.BigDecimal.valueOf(min));
            property.setMaximum(java.math.BigDecimal.valueOf(max));
        }
    }

    /**
     * Ready-to-send bodies for "Try it out". The generated sample would fill every nested object and
     * server field, which the API would reject. Relations only need an id.
     */
    private static final Map<String, String> REQUESTS = requests();

    private static Map<String, String> requests() {
        var m = new LinkedHashMap<String, String>();
        m.put("POST /api/auth/login", "{'companyCode':'DEMO','username':'demo.user','password':'Example-Passw0rd'}");
        m.put("POST /api/auth/change-password", "{'currentPassword':'Example-Passw0rd','newPassword':'Example-Passw0rd-2'}");
        m.put("POST /api/auth/accept-admin-invite",
                "{'token':'0000000000000000000000000000000000000000000','password':'Example-Passw0rd'}");
        m.put("POST /api/platform/auth/login", "{'username':'platform.owner','password':'Example-Passw0rd'}");

        record Crud(String path, String body) {}
        for (Crud c : List.of(
                new Crud("/api/core/employees", "{'firstName':'Asha','lastName':'Kumar','email':'asha.kumar@example.com',"
                        + "'gender':'FEMALE','dateOfBirth':'1998-04-12','dateOfJoining':'2026-01-05','status':'ACTIVE',"
                        + "'employmentType':'FULL_TIME','department':{'id':1},'designation':{'id':1},'branch':{'id':1}}"),
                new Crud("/api/core/branches", "{'name':'Chennai','description':'Head office'}"),
                new Crud("/api/core/departments", "{'name':'Engineering','description':'Product development'}"),
                new Crud("/api/core/designations", "{'name':'Software Engineer'}"),
                new Crud("/api/attendance/shifts",
                        "{'name':'General','startTime':'09:30:00','endTime':'18:30:00','graceMinutes':10}"),
                new Crud("/api/attendance/records", "{'employee':{'id':1},'attendanceDate':'2026-01-05',"
                        + "'status':'PRESENT','inTime':'09:30:00','outTime':'18:30:00','shift':{'id':1}}"),
                new Crud("/api/leave/types", "{'name':'Casual Leave','maxDaysPerYear':12,'carryForward':false,"
                        + "'unpaid':false,'allowNegative':false}"),
                new Crud("/api/leave/holiday-lists", "{'name':'Holidays 2026','fromDate':'2026-01-01',"
                        + "'toDate':'2026-12-31','weeklyOffs':'SATURDAY,SUNDAY','defaultList':true,"
                        + "'holidays':[{'holidayDate':'2026-01-26','description':'Republic Day'}]}"),
                new Crud("/api/leave/allocations", "{'employee':{'id':1},'leaveType':{'id':1},"
                        + "'fromDate':'2026-01-01','toDate':'2026-12-31','days':12}"),
                new Crud("/api/expense/types", "{'name':'Travel','description':'Official travel'}"),
                new Crud("/api/expense/claims", "{'employee':{'id':1},'claimDate':'2026-01-10','remarks':'Client visit',"
                        + "'lines':[{'expenseType':{'id':1},'expenseDate':'2026-01-09','description':'Taxi','amount':450}]}"),
                new Crud("/api/expense/advances",
                        "{'employee':{'id':1},'advanceDate':'2026-01-10','amount':5000,'purpose':'Travel advance'}"),
                new Crud("/api/payroll/components",
                        "{'name':'Basic','abbr':'BASIC','type':'EARNING','dependsOnPaymentDays':true}"),
                new Crud("/api/payroll/structures", "{'name':'Staff structure','active':true,"
                        + "'lines':[{'component':{'id':1},'amountType':'PERCENT_OF_BASE','amountValue':100}]}"),
                new Crud("/api/payroll/assignments",
                        "{'employee':{'id':1},'structure':{'id':1},'baseAmount':30000,'fromDate':'2026-01-01'}"),
                new Crud("/api/recruitment/openings", "{'title':'Software Engineer','department':{'id':1},"
                        + "'designation':{'id':1},'vacancies':2,'status':'OPEN','postedOn':'2026-01-05'}"),
                new Crud("/api/recruitment/applicants", "{'jobOpening':{'id':1},'name':'Ravi Example',"
                        + "'email':'ravi@example.com','source':'Referral','status':'APPLIED'}"),
                new Crud("/api/recruitment/interviews", "{'applicant':{'id':1},'interviewer':{'id':1},"
                        + "'scheduledAt':'2026-01-15T11:00:00','mode':'VIDEO','status':'SCHEDULED'}"),
                new Crud("/api/performance/cycles", "{'name':'FY 2026','startDate':'2026-04-01',"
                        + "'endDate':'2027-03-31','status':'PLANNED'}"),
                new Crud("/api/performance/goals", "{'employee':{'id':1},'cycle':{'id':1},"
                        + "'title':'Improve onboarding time','weightage':40,'progress':0,'status':'OPEN'}"),
                new Crud("/api/performance/appraisals",
                        "{'employee':{'id':1},'cycle':{'id':1},'managerRating':4,'feedback':'Good work'}"),
                new Crud("/api/admin/roles",
                        "{'name':'HR Executive','description':'Employee records','permissions':['core:read','core:create']}"),
                new Crud("/api/admin/users", "{'username':'demo.user','email':'demo.user@example.com',"
                        + "'password':'Example-Passw0rd','role':{'id':2},'employee':{'id':1},'active':true}"))) {
            m.put("POST " + c.path(), c.body());
            if (!c.path().endsWith("/applications")) m.put("PUT " + c.path() + "/{id}", c.body());
        }
        String leave = "'leaveType':{'id':1},'fromDate':'2026-02-02','toDate':'2026-02-03','halfDay':false,"
                + "'reason':'Family function'}";
        m.put("POST /api/leave/applications", "{'employee':{'id':1}," + leave);
        m.put("POST /api/me/leaves", "{" + leave);
        m.put("POST /api/me/expenses", "{'claimDate':'2026-01-10','remarks':'Client visit',"
                + "'lines':[{'expenseType':{'id':1},'expenseDate':'2026-01-09','description':'Taxi','amount':450}]}");
        m.put("PUT /api/core/employees/{id}/bank-details", "{'bankName':'Example Bank','bankAccountNo':'000000000000'}");
        m.put("POST /api/core/lifecycle",
                "{'employeeId':1,'kind':'ONBOARDING','effectiveDate':'2026-01-05'}");
        m.put("POST /api/core/lifecycle/{id}/tasks",
                "{'category':'ASSET','title':'Issue laptop'}");
        m.put("PUT /api/core/lifecycle/{id}/tasks/{taskId}",
                "{'completed':true,'note':'Documents verified'}");
        m.put("POST /api/expense/claims/{id}/approve",
                "{'remarks':'Approved as requested'}");
        m.put("POST /api/expense/claims/{id}/reject",
                "{'remarks':'Receipt is missing'}");
        m.put("POST /api/leave/applications/{id}/approve",
                "{'remarks':'Approved as requested'}");
        m.put("POST /api/leave/applications/{id}/reject",
                "{'remarks':'Team is short on those days'}");
        m.put("POST /api/payroll/runs",
                "{'year':2026,'month':1}");
        m.put("POST /api/recruitment/applicants/{id}/hire",
                "{'dateOfJoining':'2026-02-02'}");
        m.put("POST /api/admin/access/roles",
                "{'values':{'name':'HR Executive','description':'Employee records','permissions':['core:read']},'reason':'New role for the HR team'}");
        m.put("POST /api/admin/access/roles/{id}/decision",
                "{'approved':true}");
        m.put("POST /api/admin/access/{id}/decision",
                "{'approved':true}");
        m.put("POST /api/admin/users/{id}/access",
                "{'reason':'Covering for a colleague','changes':[{'permission':'leave:read','effect':'ALLOW','expiresAt':'2027-01-31T18:00:00+05:30'}]}");
        m.put("POST /api/admin/users/{id}/access/role",
                "{'roleId':2,'reason':'Moved to the HR team'}");
        m.put("POST /api/sensitive/approvals/{id}/decision",
                "{'approved':true}");
        m.put("POST /api/sensitive/step-up",
                "{'password':'Example-Passw0rd'}");
        m.put("POST /api/me/appraisals/{id}/self-rating",
                "{'selfRating':4}");
        m.put("POST /api/me/goals/{id}/progress",
                "{'progress':60}");
        m.put("POST /api/me/workflow/delegations",
                "{'delegateId':2,'module':'leave','expiresAt':'2027-01-15T18:00:00+05:30','reason':'Annual leave'}");
        m.put("POST /api/me/workflow/reminder",
                "{'dueAt':'2027-01-04T09:00:00+05:30'}");
        m.put("PUT /api/platform/access/{id}",
                "{'role':'PLATFORM_ADMINISTRATOR','reason':'Joined the operations team'}");
        m.put("POST /api/platform/companies",
                "{'company':{'name':'Demo Company','code':'DEMO','contactEmail':'hr@example.com','timezone':'Asia/Kolkata','currency':'INR'},'adminEmail':'admin@example.com'}");
        m.put("PUT /api/platform/companies/{id}",
                "{'name':'Demo Company','code':'DEMO','contactEmail':'hr@example.com','timezone':'Asia/Kolkata','currency':'INR'}");
        m.put("POST /api/platform/companies/{id}/invitation/local",
                "{'adminEmail':'admin@example.com'}");
        m.put("POST /api/platform/companies/{id}/invitation/resend",
                "{'adminEmail':'admin@example.com'}");
        m.put("POST /api/platform/control-tower/step-up",
                "{'password':'Example-Passw0rd'}");
        m.put("PUT /api/platform/workspace",
                "{'companyId':'00000000-0000-0000-0000-000000000001','reason':'Support request from the company'}");
        return m;
    }

    static void requestExample(Operation operation, String key) {
        String example = REQUESTS.get(key);
        if (example == null || operation.getRequestBody() == null || operation.getRequestBody().getContent() == null) return;
        try {
            Object value = Json.mapper().readValue(example.replace('\'', '"'), Object.class);
            operation.getRequestBody().getContent().values().forEach(media -> media.setExample(value));
        } catch (com.fasterxml.jackson.core.JsonProcessingException e) {
            throw new IllegalStateException("Bad API example for " + key, e);
        }
    }
}
