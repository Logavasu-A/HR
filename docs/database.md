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

Use the [local maintenance order](../README.md#local-database-maintenance) to identify the applicable script. If only some objects are missing, investigate the partial upgrade on a restored backup before attempting a repair. This check is read-only and covers the listed upgrade markers. A full schema comparison and a restore test are still required to verify parity between environments.
