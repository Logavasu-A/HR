# Enterprise Multi-Tenant Human Resource Management System (HRMS)

> A full-stack, enterprise-grade **Multi-Tenant HRMS & Platform Control Plane** built with **Java 21**, **Spring Boot 3.5.6**, **PostgreSQL 18.7**, and **Vue 3.5 (Vite 6)**.  
> Includes separate platform and company authentication, PostgreSQL Row-Level Security (RLS), a global Control Tower, and employee lifecycle workflows.

---

## Screenshots

The company and people shown are made-up demo data.

### Company dashboard

![Company dashboard](docs/screenshots/company-dashboard.jpg)

Headcount, attrition, pending requests and charts for one company.

### Platform Control Tower

![Platform Control Tower](docs/screenshots/platform-control-tower.jpg)

Totals and monthly activity across all companies.

### Employee list

![Employee list](docs/screenshots/employee-list.jpg)

Searchable employee records with department, designation and status.

### Payroll runs

![Payroll runs](docs/screenshots/payroll-run.jpg)

Monthly payroll runs with status, slip count and total net pay.

---

## 1. System Overview & Dual-Plane Capabilities

The platform operates on a **Dual-Plane Architecture**:

| Plane | Access Route | Target Audience | Core Capabilities |
| :--- | :--- | :--- | :--- |
| **Global Platform Control Plane** | `/platform/*` | Platform Super Admins | Control Tower, tenant registry & onboarding, company status toggles, platform RBAC, immutable security audit logs, and one-click workspace jump. |
| **Company Workspace Plane** | `/*` | HR, Managers, Employees | Employee directory, attendance & shifts, leave management, automated batch payroll, recruitment ATS, expenses, and performance appraisals. |
| **Admin View (Cross-Tenant)** | Topbar Pill `🏢` | Super Admins | Seamlessly inspect and manage any tenant's workspace screens on the fly without logging out or losing platform credentials. |

---

## 2. Request-Response Architecture Flow (Controller ➔ Service ➔ Model)

When a user interacts with the application, the request travels through a strict multi-tier pipeline:

```mermaid
flowchart TD
    subgraph Client["1. FRONTEND TIER (Vue 3 + Vite)"]
        UI["Vue Component (e.g., CrudPage.vue / PayrollRuns.vue)"]
        ServiceJS["API Service (api.js / axios)"]
        UI -->|User submits form / clicks button| ServiceJS
    end

    subgraph SecurityGateway["2. SECURITY & TENANT GATEWAY"]
        JwtFilter["JwtFilter (Validates JWT Signature & Session)"]
        TenancyContext["CompanyTenancy (Binds tenant_id to ThreadLocal)"]
        PermissionMgr["PermissionManager (Enforces RBAC / Role Permissions)"]
        ServiceJS -->|HTTP Request with Bearer Token| JwtFilter
        JwtFilter --> TenancyContext
        TenancyContext --> PermissionMgr
    end

    subgraph BackendLayers["3. BACKEND LAYERS (Spring Boot 3.5.6)"]
        Controller["Controller (@RestController)<br>Listens on endpoints & validates payload (@Valid)"]
        Service["Service (@Service)<br>Executes business rules & transactions (@Transactional)"]
        Repository["Repository (@Repository)<br>Spring Data JPA generates optimized SQL"]
        Model["Model / Entity (@Entity)<br>Java class mapped to PostgreSQL table"]

        PermissionMgr --> Controller
        Controller -->|Invokes service method| Service
        Service -->|Manipulates entities| Model
        Service -->|Queries / persists| Repository
        Repository -->|Hydrates / loads entity| Model
    end

    subgraph Database["4. DATABASE TIER (PostgreSQL 18.7)"]
        Postgres[("PostgreSQL Database<br>(hrms_core and hrms_security)")]
        Repository <-->|SQL Queries & Result Sets| Postgres
    end
```

### Layer Responsibilities

1. **Frontend View (`.vue`) & API Service (`api.js`):** Collects form data, attaches the Bearer JWT token, and sends HTTP requests via Axios.
2. **Security & Tenancy Gateway (`JwtFilter`, `CompanyTenancy`, `PermissionManager`):** Decodes the token, verifies session activity in `company_session`, binds `tenant_id` to thread-local storage, and checks permission tuples (e.g. `employee:write` or `*`).
3. **Controller Layer (`@RestController`):** Handles URL mappings (`GET`, `POST`, `PUT`, `DELETE`), performs `@Valid` input checks, and delegates directly to the Service layer.
4. **Service Layer (`@Service`):** Contains business logic (e.g., payroll calculations, leave balance deductions, tax rules) wrapped in transactional boundaries (`@Transactional`).
5. **Repository Layer (`@Repository`):** Uses Spring Data JPA to generate type-safe SQL queries without hand-written SQL strings.
6. **Model / Entity Layer (`@Entity`):** Represents database tables as annotated Java classes (`@Table`, `@Id`, `@ManyToOne`).
7. **Database (PostgreSQL 18):** Stores platform and company records in a single database and enforces tenant isolation through row-level security policies.

---

## 3. Super Admin Authentication & Capabilities

### A. Platform Login Flow (`/platform/login`)

```mermaid
sequenceDiagram
    autonumber
    actor Admin as Super Admin
    participant Browser as OwnerLogin.vue
    participant PlatAPI as PlatformAuthController
    participant PAuth as PlatformAuth
    participant DB as PostgreSQL (hrms_core & hrms_security)

    Admin->>Browser: Enters platform credentials
    Browser->>Browser: Checks Caps Lock, validates inputs
    Browser->>PlatAPI: POST /api/platform/auth/login { username, password }
    PlatAPI->>PAuth: Authenticate platform credentials
    PAuth->>DB: Verify platform account and create a platform session
    PAuth-->>PlatAPI: Issues a platform JWT
    PlatAPI-->>Browser: Returns { token }
    Browser->>Browser: Stores sessionStorage("hrms_platform_token")
    Browser->>PlatAPI: GET /api/platform/session
    PlatAPI-->>Browser: { role: "GLOBAL_SUPER_ADMIN", controlTower: true, adminView: true }
    Browser->>Admin: Redirects to Control Tower (/platform/control-tower)
```

### B. What a Super Admin Can Do

| Domain | Screen / Route | Super Admin Capabilities |
| :--- | :--- | :--- |
| **Global Control Tower** | `/platform/control-tower` | Monitor system-wide KPIs, joiner/leaver counts, cross-tenant attendance rates, and leave trends with year/month filters. |
| **Tenant Registry** | `/platform/companies` | Create new companies, suspend/reactivate tenants, issue 48-hour onboarding invitation links, and trigger one-click workspace jumps. |
| **One-Click Workspace Jump** | Button in Companies list | Immediately opens any selected company's workspace (`/dashboard`, `/employees`, `/attendance`, etc.) without separate credentials. |
| **Security & Access** | `/platform/access` | Manage platform administration roles (`GLOBAL_SUPER_ADMIN`, `SECURITY_ADMINISTRATOR`). |
| **Security Audit Trail** | `/platform/audit` | Search immutable server-wide security events (actor IPs, timestamps, HTTP status codes, endpoints). |
| **Full Workspace Authority** | Company Sidebar | Full unrestricted `*` permissions across all HR modules: onboard employees, approve leaves, run batch payroll, post jobs, and view encrypted bank accounts. |
| **Instant Company Switcher** | Topbar Pill (`🏢`) | Switch between companies on the fly without logging out. |

---

## 4. Technology Stack & Scale

| Layer | Technology | Specification / Version |
| :--- | :--- | :--- |
| **Backend Language** | Java | **Java 21 (LTS)** |
| **Framework** | Spring Boot | **v3.5.6** (Web, Security, Data JPA, Validation, Mail) |
| **Database Engine** | PostgreSQL | **PostgreSQL 18.7** with Row-Level Security (RLS) |
| **Database Migrations** | Flyway | Versioned migrations in `backend/src/resources/db/migration/` (`V1`–`V17`) |
| **Security & Auth** | JJWT & Spring Security | **Dual HMAC-SHA256 JWTs**, BCrypt password hashing |
| **Frontend Framework** | Vue 3 | **v3.5.13** (Composition API, `<script setup>`) |
| **Bundler & Tooling** | Vite | **v6.4.6** |
| **Routing & Client** | Vue Router & Axios | **Vue Router 4.5**, Axios 1.7 |
| **Charts & Styling** | Chart.js & Design System | **Chart.js 4.4**, Custom green and gold design system |

---

## 5. Database Structure

The local application uses one PostgreSQL database named `hrms`.

| Schema | Purpose | Examples |
| :--- | :--- | :--- |
| `hrms_core` | Live company and platform data, sessions, and audit history | `company`, `company_user`, `employee`, `payroll_run`, `platform_workspace` |
| `hrms_security` | Tenant isolation functions, platform roles, and finance controls | `platform_roles`, `finance_approval`, `finance_event` |
| `hrms_archive` | Restricted historical records preserved during consolidation | `original_records` |

The local isolation profile connects as `hrms_isolation_app` and validates the database schema at startup. It has Flyway disabled because it expects an already provisioned database with the RLS policies and restricted role in place. A database that already has the current schema can start directly.

See the [database handover guide](docs/database.md) for the schema diagram, table ownership, and a read-only check that compares recorded migrations with the live local schema.

### Local database maintenance

Run the scripts in [backend/sql](backend/sql) with `psql` as a local database administrator. Back up `hrms` before a one-time schema upgrade. For an existing consolidated local database, apply only the steps it still needs, in order.

| Step | Script | What it applies |
| :--- | :--- | :--- |
| 1 | [Enable Access Management](backend/sql/enable-local-access-management.sql) | V10 access history, approvals, and branch scope policies. Run once. |
| 2 | [Enable workflows](backend/sql/enable-local-workflows.sql) | V11 workflow tables and tenant policies. Run once. |
| 3 | [Harden workflows](backend/sql/harden-local-workflows.sql) | V12 integrity constraints, approval inbox indexes, and column-level write permissions. Run once. |
| 4 | [Index HRMS lookups](backend/sql/index-local-hrms-lookups.sql) | Supporting indexes for foreign keys and frequently used tenant queries. Safe to rerun. |
| 5 | [Index workflow queries](backend/sql/index-local-workflow-queries.sql) | V13 advance, platform activity, and access-review indexes, plus the local financial session lookup index. Safe to rerun. |
| 6 | [Uppercase company codes](backend/sql/uppercase-local-company-codes.sql) | V14 converts existing company codes to uppercase and enforces uppercase storage. Sign-in accepts either case. Run once. |
| 7 | [Enable the master Recycle Bin](backend/sql/enable-local-master-recycle-bin.sql) | V15 adds reversible deletion and database-enforced dependency checks for six master tables. Run once. |
| 8 | [Enable employee soft delete](backend/sql/enable-local-employee-soft-delete.sql) | V16 moves deleted employees to the Recycle Bin and blocks new records for them. Run once. |
| 9 | [Enable user soft delete](backend/sql/enable-local-user-soft-delete.sql) | V17 moves deleted logins to the Recycle Bin and keeps them switched off. Run once. |

For example, run the latest indexing script from the repository root.

```powershell
psql -h 127.0.0.1 -U postgres -d hrms -v ON_ERROR_STOP=1 -f backend/sql/index-local-workflow-queries.sql
```

The two indexing scripts refresh planner statistics. They run separately from Flyway in the local isolation profile.

### Company access management

**Administration → Recycle Bin** lists deleted master records, employees, and users with their original ID, deletion actor, and time. The account needs the explicit `recycle-bin:read` permission to see it and `recycle-bin:restore` to restore a record. Provision those permissions on the designated recovery role through the database administrator before delegating them through Access management. Wildcards and **Allow entire module** grant neither permission. See the [database handover guide](docs/database.md#master-recycle-bin) for the master dependency rules.

- **Deleting an employee** keeps their history and reserves their employee code. It disables their login and ends their sessions. You cannot delete your own record or someone who still has people reporting to them. Run any final payroll first.
- **Deleting a user** switches the login off and reserves the username. A restored user stays switched off until an administrator activates them.

Master Data uses the underlying page or module permissions. An explicit Master Data grant creates an additional allowlist. For example, a role with only `master-data:read` can view the masters its other permissions expose, while Master Data writes are blocked. An explicit Deny blocks the corresponding action.

Company users need `reports:print` for ordinary report previews or `reports:payroll-print` for payroll report previews, alongside the source module's read permission. Payroll preview requests also require financial re-verification. Provision these explicit grants for designated print roles. **Allow entire module** and wildcard conversion do not add them. The audit log records Master Data changes and successful print-preview authorization, without recording report contents or claiming that the browser finished printing.

Open **Administration → Access management** from a company workspace. Role permissions are the default. A user-specific Deny takes priority, then Allow, then the role default. The backend resolves access for each authenticated request. Existing `:write` grants remain compatible with Create, Edit, and Delete. The role editor allows conversion to individual grants.

**Role permissions** and **User access** follow the workspace navigation. For example, **Core HR → Organization → Departments** shows View, Create, Edit, and Delete. **Overview → Dashboard** shows View. To create a limited role, select the intended page actions and leave the corresponding **Whole module** actions clear. Existing module grants still apply to their pages. Grant View on records needed in form dropdowns, such as Departments and Branches for an employee editor.

1. In **User access**, select a company user. Use **Workspace page preview** to see which pages their access exposes.
2. Set individual actions to **Inherit role**, **Allow**, or **Deny**. Page denials override inherited module grants. A module-level Deny blocks that action across the module. **Allow entire module** stages module-wide grants and keeps page-specific denials in effect.
3. Enter a reason and, if needed, an expiry for the overrides. Click **Review access changes**, check the selected actions, then click **Submit access changes**.

The assigned record scope still applies. Supported scopes include department, branch, direct reports, and self. Sensitive grants and role assignments enter **Access review**, where a different administrator must approve them. Reviewers need the applicable company administration access and the explicit `sensitive:approve` permission. Company access and platform roles are managed separately.

### Sign-in protection and confirmations

Five wrong passwords lock sign-in for that account for five minutes. Actions that are hard to undo, such as approving, marking as paid, revoking a delegation, completing a checklist, checking out, deleting, and signing out, first say what will happen and ask for confirmation.

### Onboarding and company workflows

- **Platform → Companies → Details** shows the first administrator invitation, delivery result, and expiry. A resend can replace the recipient. In the local profile a Super Admin can create a one-time invitation without sending email. Accepting the link creates the first Company Admin and activates the company.
- **Workflows → Approval inbox** combines pending leave, expense claims, employee advances, and access reviews the signed-in user can act on. In-app reminders appear in Notifications. Company-wide approvers can delegate their direct leave or expense approval authority for up to 30 days within their tenant. Delegations exclude payment and sensitive-access approvals and cannot be used to decide the delegate’s own request.
- **Workflows → Reports** provides attendance totals, employee attendance history, leave balances, headcount, and payroll summaries. Run the report before choosing **Export CSV** or **Print all filtered results**. The print preview shows the filters used for the loaded report.
- **Attendance → Monthly summary** and **Payroll runs → Salary slips** can print the current page or the full result. The salary register retrieves every page through the existing payroll API, which enforces financial verification. Employee, expense claim, and supported Master Data lists also offer **Print selected records** after you select rows.
- In print preview, choose **Print / save as PDF**. Reports use A4 portrait or landscape, with repeated column headers and page numbers in supported browsers. The report displays the company name and the HRMS logo.

### List search

Use **Search all records** in company record tables, Users, Roles, Audit log, and the five searchable My Space tables. Search is case-insensitive, accepts up to 120 characters, and treats characters such as `%` and `_` literally. Changing the search returns you to the first page. The pagination count and **Print all filtered results**, where available, use the same search.

Search respects company, branch, and employee access. Attendance search stays within the date range of the list, and payroll search requires financial verification. If a request fails, the table clears the previous results and selection and shows an error. Change or clear the search to try again.

### Remaining enhancement priorities

| Priority | Area | Current status | Remaining work and impact |
| :--- | :--- | :--- | :--- |
| P1 | Access management | Page actions are available for Core HR, Attendance, Leave, Payroll, Recruitment, Expenses, and Performance. Administration, standalone reports, and other workflow pages use their existing permissions. | Extend page-level grants to administrative workflows as needed. |
| P2 | Recycle Bin | View and single-record restore are available for six masters, employees, and users. | Consider bulk restore and richer filters after deciding how conflicts and partial failures should be reported. |
| P2 | Reports | Built-in reports support filtered printing. Company branding currently uses the HRMS logo. | Add saved filters and company branding when there are concrete report owners and layouts to support. |
| P3 | Reporting and workflows | The code provides fixed reports and approval workflows. | Evaluate a report builder, configurable dashboards, and workflow automation against specific operational needs. |
- **Workflows → Employee lifecycle** tracks documents, assets, access, and exit clearance as checklist tasks. Completing offboarding requires all tasks to be done and an authorized administrator. It marks the employee as Left, disables linked logins, and revokes their sessions.

### Tenancy & Platform Core
1. **`company`**: Organization registry (`id`, `name`, `code`, `status`, `timezone`, `currency`, `created_at`).
2. **`company_session`**: Active revocable tenant sessions (`id`, `tenant_id`, `user_id`, `expires_at`).
3. **`company_admin_invitation`**: 48-hour onboarding invitation tokens (`id`, `tenant_id`, `email`, `secret_hash`, `expires_at`).
4. **`platform_users`**: Root platform operators (`id`, `username`, `password_hash`, `active`, `failures`, `locked_until`).
5. **`platform_sessions`**: Root platform sessions (`id`, `user_id`, `expires_at`, `finance_verified_at`).
6. **`platform_audit_event`**: Platform security audit log (`id`, `actor`, `action`, `tenant_id`, `request_path`, `http_status`).

### Identity & Administration
7. **`company_user`**: Company users (`id`, `tenant_id`, `username`, `email`, `password_hash`, `role_id`, `employee_id`, `active`, `deleted_at`, `deleted_by`).
8. **`role`**: Authorization roles (`id`, `tenant_id`, `name`, `description`).
9. **`role_permission`**: Permission tuples (`tenant_id`, `role_id`, `permission`).
10. **`audit_log`**: Workspace transactional audit log (`id`, `tenant_id`, `username`, `action`, `method`, `path`, `status`).
11. **`notification`**: User notification queue (`id`, `tenant_id`, `user_id`, `title`, `message`, `is_read`).

### Core HR & Hierarchy
12. **`branch`**: Physical branches (`id`, `tenant_id`, `name`, `description`).
13. **`department`**: Departments (`id`, `tenant_id`, `name`, `description`).
14. **`designation`**: Position titles (`id`, `tenant_id`, `name`, `description`).
15. **`employee`**: Comprehensive employee profiles (`id`, `tenant_id`, `employee_code`, `first_name`, `last_name`, `email`, `phone`, `date_of_joining`, `status`, `department_id`, `designation_id`, `branch_id`, `reports_to_id`, `holiday_list_id`, `bank_name`, `bank_account_no`, `deleted_at`, `deleted_by`).

### Attendance, Shifts & Leaves
16. **`shift_type`**: Shift hours and grace period parameters (`id`, `tenant_id`, `name`, `start_time`, `end_time`, `grace_minutes`).
17. **`attendance`**: Daily check-in/out logs (`id`, `tenant_id`, `employee_id`, `attendance_date`, `in_time`, `out_time`, `status`, `working_hours`, `shift_id`).
18. **`leave_type`**: Leave categories (`id`, `tenant_id`, `name`, `unpaid`, `max_days_per_year`, `carry_forward`, `allow_negative`).
19. **`leave_allocation`**: Annual quotas (`id`, `tenant_id`, `employee_id`, `leave_type_id`, `from_date`, `to_date`, `days`).
20. **`leave_application`**: Leave bookings and approval status (`id`, `tenant_id`, `employee_id`, `leave_type_id`, `from_date`, `to_date`, `status`, `decided_by`).
21. **`holiday_list`** & 22. **`holiday`**: Statutory and company holiday calendars.

### Payroll & Compensation
23. **`salary_component`**: Allowance and deduction definitions (`id`, `tenant_id`, `name`, `abbr`, `type`, `depends_on_payment_days`).
24. **`salary_structure`** & 25. **`salary_structure_line`**: Component formulas and salary templates.
26. **`salary_assignment`**: Employee base salary contracts (`id`, `tenant_id`, `employee_id`, `structure_id`, `base_amount`, `from_date`).
27. **`payroll_run`**: Batch monthly runs (`id`, `tenant_id`, `period_year`, `period_month`, `status`, `slip_count`, `total_net`).
28. **`salary_slip`** & 29. **`salary_slip_line`**: Itemized pay stubs published to employees.

### Recruitment, Expenses & Performance
30. **`job_opening`**: Requisitions and vacancy descriptions.
31. **`job_applicant`**: Candidate pipeline and resumes.
32. **`interview`**: Interview schedules and scoring.
33. **`expense_type`**: Expense categories (Travel, Lodging, Office).
34. **`expense_claim`** & 35. **`expense_claim_line`**: Reimbursement claims.
36. **`employee_advance`**: Salary advances and installment deductions.
37. **`appraisal_cycle`**: Performance review periods.
38. **`goal`**: Employee OKR objectives and completion rates.
39. **`appraisal`**: Self and manager review scorecards (70% manager rating + 30% goal achievement).

---

## 6. Project Directory Structure

```
hr/
├── backend/
│   ├── mvn.cmd                                # Windows Maven wrapper
│   ├── pom.xml                                # Spring Boot dependencies & build config
│   ├── start-local-isolation.ps1              # Start the local backend
│   ├── publish-backend.ps1                    # Run the backend automatically with Windows
│   ├── deploy/iis/web.config                  # Optional IIS site for the backend and API docs
│   ├── application-local.properties           # Git-ignored local application settings
│   ├── .local/.gitkeep                         # Tracks the local settings directory only
│   ├── sql/                                    # Local schema upgrades and index maintenance
│   └── src/
│       ├── app/
│       │   └── HrmsApplication.java           # Spring Boot main launcher
│       ├── modules/
│       │   ├── admin/                         # Users, roles, permissions, company
│       │   ├── attendance/                    # Attendance records, shifts, summary
│       │   ├── auth/                          # Workspace auth & company switcher
│       │   ├── dashboard/                     # KPI analytics
│       │   ├── employee/                      # Employees, org hierarchy, bank details
│       │   ├── expense/                       # Claims, advances
│       │   ├── leave/                         # Leave types, allocations, requests
│       │   ├── notifications/                 # In-app notifications
│       │   ├── payroll/                       # Structures, runs, slips, tax
│       │   ├── performance/                   # Cycles, goals, appraisals
│       │   ├── platform/                      # Control tower, registry, platform auth
│       │   ├── recruitment/                   # Jobs, applicants, interviews
│       │   └── selfservice/                   # Employee personal space
│       ├── shared/
│       │   ├── common/                        # ApiException, global handler, CrudController
│       │   ├── config/                        # Isolation guards, web configuration
│       │   ├── security/                      # Dual JWT, CompanySessions, FinanceControls
│       │   └── tenancy/                       # TenantDatabaseScope, CompanyTenancy
│       └── resources/
│           ├── application.yml                # Default Spring configuration
│           └── db/migration/                  # Flyway SQL migrations (V1 to V17)
│
└── frontend/
    ├── package.json                           # Dependencies (Vue 3, Vite, Axios, Chart.js)
    ├── vite.config.js                         # Vite dev & proxy config
    ├── index.html                             # Single Page Application entry
    ├── public/                                # Logos and icon (SVG)
    └── src/
        ├── App.vue                            # Root router view
        ├── style.css                          # Design system variables & utilities
        ├── router/index.js                    # Route registrations & auth guards
        ├── shared/                            # Global components, auth.js, api.js
        └── modules/                           # Feature modules (admin, auth, attendance,
                                               # dashboard, employee, leave, payroll, platform)
```

---

## 7. Setup & Run Instructions

### Prerequisites
* **Java:** JDK 21 (Eclipse Temurin, OpenJDK, or GraalVM)
* **Maven:** 3.9 or later
* **Node.js:** Node.js 20 or later with npm 10 or later
* **Database:** PostgreSQL 18 running on port `5432` with the local master database `hrms`

For a new database, follow the [fresh isolated setup](docs/database.md#fresh-isolated-setup). It installs the versioned V15 baseline and sets up the first Super Admin with credentials supplied by the installer. Then run steps 8 and 9 above.

### Credentials Reference

| Portal | URL | Inputs | Access Level |
| :--- | :--- | :--- | :--- |
| **Super Admin Platform Console** | `http://localhost:5173/platform/login` | The configured platform username and password | Root Platform, Control Tower, Cross-Company Workspace access. |
| **Standard Company Workspace** | `http://localhost:5173/login` | Company code and an active company account’s username or email and password | Primary Company Workspace (Employees, Attendance, Payroll, Leave, etc.). |

Platform APIs accept platform sign-ins only. A company account cannot use them, whatever its role.

### Step-by-Step Execution

#### 1. Start the Backend
In a terminal, navigate to `backend` and run:

```powershell
.\start-local-isolation.ps1
```
The launcher reads `HRMS_ISOLATION_RUNTIME_PASSWORD` and `HRMS_ISOLATION_RLS_KEY` from environment variables or from `backend/.local/local-isolation-runtime.secret` and `backend/.local/local-isolation-rls.secret`.

Set `JWT_SECRET`, `app.platform.jwt-secret`, and `app.platform.public-origin` in `backend/application-local.properties`. Use separate JWT signing keys and an HTTPS origin for platform links. Git ignores the local settings file, secrets, and database backups.

Spring Boot listens on `http://127.0.0.1:8081`. Vite forwards `/api` requests to that port. Running the launcher again, or running `.\mvn.cmd spring-boot:run` by itself, reports when HRMS is already running and reuses that instance. To load backend code changes, stop the running backend before starting it again.

### Outgoing email

The configured Gmail sender is `your-sender@gmail.com`. To enable delivery, set `HRMS_MAIL_ENABLED=true` and set `HRMS_SMTP_APP_PASSWORD` to a Gmail App Password in the backend process environment or the ignored local properties file. Restart Spring Boot after changing the settings. Use the public HTTPS frontend origin for invitations sent to remote recipients. [Google App Password help](https://support.google.com/accounts/answer/185833)

#### 2. Start the Frontend
In a second terminal, navigate to `frontend` and run:

```powershell
npm ci
npm run dev
```
Open the frontend at `http://localhost:5173`. If port `5173` or `8081` is already in use, check whether HRMS is already running. Use the existing instance or stop it in its terminal before restarting.

### API documentation (Swagger UI)

Open [http://127.0.0.1:8081/docs](http://127.0.0.1:8081/docs) on the machine that runs the backend. The backend also prints this address in its console when it starts. The APIs are grouped into Company HR, Administration, Self-service, Authentication and Platform, with search and method filters.

To call an API from the page, sign in with the matching `/login` operation, press **Authorize** and paste the token into `companyToken` or `platformToken`. For Admin View, also paste the workspace id into `adminViewWorkspace`. The browser remembers these values, so press **Logout** in that dialog on a shared computer.

The page is controlled by `app.docs.enabled`. It is on in the `local-isolation` profile and off everywhere else. Set the `HRMS_API_DOCS` environment variable to `true` or `false` to change it; the `prod` profile keeps it off. The frontend IIS site forwards only `/api`; the optional [backend IIS site](#publish-the-backend) also publishes this page. Every API keeps its normal sign-in and permission checks.

When you add an endpoint, give it an `@Operation(summary = ...)` (and a `@Tag` on a new controller). CRUD wording, security, error responses and examples are added by [backend/src/shared/openapi](backend/src/shared/openapi).

### Publish the backend

This uses the built-in Windows Task Scheduler, so the backend starts with the PC and needs no open terminal.

1. From `backend`, build the jar:

   ```powershell
   .\mvn.cmd package -DskipTests
   ```

2. Stop any backend running in a terminal, then run this from `backend` in PowerShell opened with **Run as administrator**:

   ```powershell
   powershell -NoProfile -ExecutionPolicy Bypass -File .\publish-backend.ps1
   ```

[`publish-backend.ps1`](backend/publish-backend.ps1) copies the jar to `C:\hrms`, writes the log to `C:\hrms\logs\hrms.log`, and keeps reading settings from `backend`, so do not move that folder. Repeat both steps after changing backend code.

Keep the `local-isolation` profile on a published site: Admin View and database-level company separation depend on it.

**Optional backend IIS site (Swagger page).** Add an IIS site with physical path `backend\deploy\iis` and its own port, for example `8001`. Its [`web.config`](backend/deploy/iis/web.config) forwards every request to `127.0.0.1:8081` and opens the API docs at the site root. It needs the proxy setting described below. Never point IIS at the `backend` folder itself, which holds the passwords. To call APIs from this page, add its addresses to `HRMS_SITE_ORIGIN`, separated by commas. Anyone who can reach this port can read the full API list, so open it in the firewall only if you intend that.

### Publish the frontend on IIS

1. From `frontend`, run `npm ci` and `npm run build`, then deploy the contents of `frontend/dist` to the IIS site's physical directory.
2. In IIS Manager, install URL Rewrite and Application Request Routing (ARR) if needed, then enable **Proxy** under **Application Request Routing Cache → Server Proxy Settings**. [Microsoft IIS reverse proxy guide](https://learn.microsoft.com/en-us/iis/extensions/url-rewrite-module/reverse-proxy-with-url-rewrite-v2-and-application-request-routing)
3. The routing rules are in [`frontend/public/web.config`](frontend/public/web.config), so every build copies them next to `index.html`. If the site has other rules, merge these ahead of any general frontend fallback. The API rule forwards requests to Spring Boot on `127.0.0.1:8081`. The Vue rule serves `index.html` for browser navigation to routes such as `/platform/login`.
4. Set `HRMS_SITE_ORIGIN` in `backend/application-local.properties` to the exact address people type (for example `https://hr.example.com`) and restart the backend; without it sign-in is rejected (`Invalid CORS request`). Set `app.platform.public-origin` to the HTTPS address if this site handles admin invitations. Use the HTTPS binding for sign-in: over plain HTTP, passwords travel unencrypted.

Open `/platform/login` on the IIS site to confirm it loads directly. An unauthenticated request to `/api/auth/me` should return `401` from Spring Boot. A `404` from IIS on that API path means the proxy route is missing.

### Local files and Git

`backend/.local/.gitkeep` keeps the local settings directory in Git. Store runtime secrets, database dumps, and isolated verification builds in `backend/.local/`. Store frontend scratch files in `frontend/.local/`. The ignore rules also cover local application properties, frontend environment files, installed dependencies, build output, temporary Maven verification descriptors, logs, and browser test artifacts. Keep example config files free of real credentials.

---

## 8. Build Verification

Run these commands from the repository root after installing dependencies.

```powershell
# Verify frontend production build
npm --prefix frontend run build

# Verify backend compilation
.\backend\mvn.cmd -f backend\pom.xml compile
```

Run the local workflow integration check in PowerShell 7 against the running local app. Set `PGPASSWORD` and `HRMS_TEST_PLATFORM_PASSWORD` in the terminal environment. The check creates disposable companies, verifies record scope, CRUD, access expiry and review, reports, delegation, reminders, employee lifecycle, and one-time invitations, then removes the test records. It uses the local invitation link and sends no email. [Workflow integration script](backend/verify-local-workflows.ps1)

```powershell
.\backend\verify-local-workflows.ps1 -BaseUrl http://127.0.0.1:5173
```
