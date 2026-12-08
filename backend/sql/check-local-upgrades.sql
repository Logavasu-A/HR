\set ON_ERROR_STOP on
begin read only;

-- Local upgrades may be present even when Flyway did not apply them.
with required_objects(version, object_name, kind) as (
    values
        ('8', 'company_user', 'table'),
        ('9', 'platform_sessions_user_id_idx', 'index'),
        ('9', 'platform_sessions_expires_at_idx', 'index'),
        ('10', 'company_access_change', 'rls table'),
        ('10', 'company_role_access_request', 'rls table'),
        ('10', 'company_role_assignment_pending_idx', 'index'),
        ('11', 'approval_delegation', 'rls table'),
        ('11', 'approval_reminder', 'rls table'),
        ('11', 'employee_lifecycle', 'rls table'),
        ('11', 'employee_lifecycle_task', 'rls table'),
        ('12', 'approval_delegation.approval_delegation_duration_limit', 'check'),
        ('12', 'employee_lifecycle.employee_lifecycle_completion_consistent', 'check'),
        ('12', 'employee_lifecycle_task.employee_lifecycle_task_completion_consistent', 'check'),
        ('12', 'leave_application_pending_queue_idx', 'index'),
        ('12', 'expense_claim_pending_queue_idx', 'index'),
        ('12', 'employee_advance_pending_queue_idx', 'index'),
        ('13', 'employee_advance_tenant_recent_idx', 'index'),
        ('13', 'platform_audit_event_action_recent_idx', 'index'),
        ('13', 'company_access_change_pending_queue_idx', 'index'),
        ('13', 'company_role_access_pending_queue_idx', 'index'),
        ('14', 'company.company_code_uppercase_check', 'check'),
        ('15', 'branch_recycle_list_idx', 'index'),
        ('15', 'department_recycle_list_idx', 'index'),
        ('15', 'designation_recycle_list_idx', 'index'),
        ('15', 'shift_type_recycle_list_idx', 'index'),
        ('15', 'leave_type_recycle_list_idx', 'index'),
        ('15', 'expense_type_recycle_list_idx', 'index'),
        ('15', 'employee.employee_branch_live_fk', 'foreign key'),
        ('15', 'job_opening.job_opening_department_live_fk', 'foreign key'),
        ('15', 'expense_claim_line.expense_claim_line_expense_type_live_fk', 'foreign key')
), core_objects as (
    select c.relname::text as object_name, c.relkind, c.relrowsecurity, c.relforcerowsecurity,
           c.oid, i.indisvalid
    from pg_catalog.pg_class c
    join pg_catalog.pg_namespace n on n.oid = c.relnamespace
    left join pg_catalog.pg_index i on i.indexrelid = c.oid
    where n.nspname = 'hrms_core'
), checks as (
    select r.version, r.object_name,
           coalesce(case r.kind
               when 'table' then c.relkind in ('r', 'p')
               when 'rls table' then c.relkind in ('r', 'p') and c.relrowsecurity and c.relforcerowsecurity
               when 'index' then c.indisvalid
               when 'check' then exists (
                   select from pg_catalog.pg_constraint k
                   where k.conrelid = c.oid and k.conname = split_part(r.object_name, '.', 2)
                     and k.contype = 'c' and k.convalidated
               )
               when 'foreign key' then exists (
                   select from pg_catalog.pg_constraint k
                   where k.conrelid = c.oid and k.conname = split_part(r.object_name, '.', 2)
                     and k.contype = 'f' and k.convalidated
               )
           end, false) as present
    from required_objects r
    left join core_objects c on c.object_name = split_part(r.object_name, '.', 1)
)
select 'V' || version as upgrade,
       case when exists (
           select from hrms_core.flyway_schema_history h where h.version = checks.version and h.success
       ) then 'recorded' else 'no entry' end as flyway_history,
       case when bool_and(present) then 'verified' else 'incomplete' end as catalog_status,
       string_agg(object_name, ', ' order by object_name) filter (where not present) as missing_or_invalid
from checks
group by version
order by version::integer;

commit;
