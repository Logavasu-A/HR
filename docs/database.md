# HRMS database handover

The application uses one PostgreSQL database, `hrms`. Business records and accounts live in `hrms_core`, tenant and finance controls live in `hrms_security`, and the historical records retained during consolidation live in `hrms_archive`.

## Core relationships

This diagram shows representative relationships. Tables with multiple references to the same parent, such as an employee's reporting manager, are summarized separately below.

```mermaid
erDiagram
    company ||--o{ employee : owns
    company ||--o{ company_user : owns
    company ||--o{ role : owns
    company ||--o{ company_admin_invitation : issues
    role ||--o{ company_user : grants
    employee o|--o{ company_user : links
    branch o|--o{ employee : locates
    department o|--o{ employee : groups
    designation o|--o{ employee : classifies
    employee ||--o{ attendance : records
    employee ||--o{ leave_application : requests
    employee ||--o{ leave_allocation : receives
    leave_type ||--o{ leave_application : categorizes
    leave_type ||--o{ leave_allocation : categorizes
    payroll_run ||--o{ salary_slip : produces
    employee ||--o{ salary_slip : receives
    employee ||--o{ employee_lifecycle : follows
    employee_lifecycle ||--o{ employee_lifecycle_task : contains
```

| Area | Important tables and their purpose |
|---|---|
| Organization | `company` is the tenant. `employee` links to its branch, department, designation, and optional reporting manager. |
| Access | `company_user` holds the login, `role` and `role_permission` define baseline access, and `company_access_change` records per-user access changes. |
| Leave | `holiday_list` and `holiday` define calendars. `leave_type` defines policy, `leave_allocation` grants a balance, and `leave_application` records requests. |
| Payroll | `salary_component`, `salary_structure`, and `salary_assignment` configure pay. `payroll_run` and `salary_slip` represent processed payroll. |
| Audit and archive | `hrms_core.platform_audit_event` records platform activity. `hrms_archive.original_records` preserves consolidation history and is inaccessible to the application role. |

Use singular `snake_case` table names. For company-owned records, treat `tenant_id` as part of the relationship and review both foreign keys and row-level security when adding a table.

## Verify local upgrades

The local isolation profile uses PostgreSQL roles and policies provisioned separately from standard Flyway startup. Verify the actual schema before applying any maintenance script.

```powershell
psql -X -h 127.0.0.1 -U postgres -d hrms -f backend/sql/check-local-upgrades.sql
```

| Output | Meaning |
|---|---|
| `flyway_history` | `recorded` means Flyway recorded a successful migration. `no entry` is expected for manually applied local upgrades. |
| `catalog_status` | `verified` means the representative objects for that upgrade exist and pass the catalog checks. `incomplete` lists objects that are absent or invalid. |

Use the [local maintenance order](../README.md#local-database-maintenance) to identify the applicable script. If only some objects are missing, investigate the partial upgrade on a restored backup before attempting a repair. This read-only check covers the listed upgrade markers. Use the recovery rehearsal below to verify the restored catalog and compare it with a fresh migration replay.

## Recovery rehearsal

From the repository root, set the source database password in `PGPASSWORD` and run the [local recovery check](../backend/verify-local-recovery.ps1) in PowerShell 7.

```powershell
.\backend\verify-local-recovery.ps1
```

The script reads the local `hrms` database, creates a temporary backup, and starts a separate password-protected PostgreSQL cluster on a loopback port. It checks a full restore against the source catalog and representative company, user, and employee records, checks a schema-only restore, then replays the numbered migration SQL files in an empty database for comparison. It stops the test cluster and removes the temporary files when finished.

The numbered migrations are a schema baseline. The consolidated isolation profile also relies on database roles, grants, policies, and security functions provisioned outside that baseline. A full recovery needs the applicable role definitions and separately managed login credentials. The rehearsal deliberately exports role definitions without role passwords.

On 8 December 2026, the full and schema-only restores each matched 1,090 catalog entries. The full restore also matched company, company-user, and employee record counts and IDs. Replaying the numbered migrations alone left 19 core columns missing, mainly for audit and platform workspace features. That replay had zero forced row-level security tables, compared with 41 in the restored database. Use the isolated setup below for a new local environment.

## Fresh isolated setup

Start with a dedicated PostgreSQL 18 cluster and an empty `hrms` database owned by `postgres`. The installer refuses a database with existing objects or a cluster that already has HRMS roles. Existing installations continue to use the local maintenance scripts.

Set these variables in the terminal session or load them from your secret store before setup.

| Variable | Purpose |
|---|---|
| `HRMS_ISOLATION_RUNTIME_PASSWORD` | Password of at least 24 characters for the restricted application database role. |
| `HRMS_ISOLATION_RLS_KEY` | A random 32-byte secret encoded as 64 hexadecimal characters. Use the same value when starting the backend. |
| `HRMS_BOOTSTRAP_ADMIN_USERNAME` | The initial platform Super Admin username in lowercase. |
| `HRMS_BOOTSTRAP_ADMIN_PASSWORD` | A separate password of at least 12 characters and at most 72 UTF-8 bytes for the Super Admin. |

```powershell
createdb -h 127.0.0.1 -U postgres hrms
psql -X -h 127.0.0.1 -U postgres -d hrms -f backend/sql/bootstrap-local-isolation.sql
psql -X -h 127.0.0.1 -U postgres -d hrms -f backend/sql/check-local-upgrades.sql
```

The installer loads the [data-free V15 isolation baseline](../backend/sql/isolation-schema-v15.sql), creates restricted PostgreSQL roles, and initializes the signing key and first platform account. The baseline includes the workspace and audit columns, RLS policies, and finance controls. It gives the non-login table owner schema usage so PostgreSQL can validate foreign keys during setup. It carries no company data, passwords, signing keys, or historical audit events.

Start the [local backend and frontend](../README.md#step-by-step-execution) with the same runtime password and RLS key. Configure independent JWT signing secrets using `JWT_SECRET` and either `APP_PLATFORM_JWT_SECRET` or `app.platform.jwt-secret` in the ignored local settings file. Also set the HTTPS frontend origin using `APP_PLATFORM_PUBLIC_ORIGIN` or `app.platform.public-origin`. The local profile uses its separate loopback origin for local invitations. Sign in with the Super Admin credentials you supplied and create companies through onboarding. Company and employee records start empty.

The local isolation profile runs with Flyway disabled. The baseline preserves an empty history table without claiming Flyway ran any migrations. Apply each later local upgrade after provisioning. The application needs both of these before it can start.

```powershell
psql -X -h 127.0.0.1 -U postgres -d hrms -f backend/sql/enable-local-employee-soft-delete.sql
psql -X -h 127.0.0.1 -U postgres -d hrms -f backend/sql/enable-local-user-soft-delete.sql
```

The fresh install was tested on PostgreSQL 18 with all core columns present and forced row-level security active on 41 core tables. The backend started, the new Super Admin signed in, and two companies completed invitation onboarding. An employee created in one company was visible only to that company. A direct database session using the application role also returned zero employees without a tenant context.

## Master Recycle Bin

V15 leaves the master row and its identifier in place. A recycled row retains its unique name, and the normal list and detail APIs exclude it until it is restored. A database foreign key blocks recycling while any of the following references exist, including historical references. The same constraints protect new writes that attempt to reference a recycled master.

| Master | Dependencies that block recycling |
|---|---|
| Branch | Employee |
| Department | Employee and job opening |
| Designation | Employee and job opening |
| Shift type | Attendance |
| Leave type | Leave allocation and leave application |
| Expense type | Expense claim line |

Restore clears the deletion marker and keeps the original ID. The audit log preserves the actor, action, record ID, and time for successful recycling and restoration. This release supports View and Restore. Payroll records and transactions retain their existing workflows.

V16 and V17 add employees and users to the Recycle Bin. A deleted employee keeps their history, and database triggers refuse new records that point at them. A deleted user cannot be active.
