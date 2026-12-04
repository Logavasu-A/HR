alter table approval_delegation
    add constraint approval_delegation_reason_required check (btrim(reason) <> ''),
    add constraint approval_delegation_duration_limit check (expires_at <= starts_at + interval '720 hours'),
    add constraint approval_delegation_revocation_order check (revoked_at is null or revoked_at >= starts_at);

alter table employee_lifecycle
    add constraint employee_lifecycle_creator_required check (btrim(created_by) <> ''),
    add constraint employee_lifecycle_completion_consistent
        check ((completed_at is null and completed_by is null) or
               (completed_at is not null and completed_by is not null and btrim(completed_by) <> '')),
    add constraint employee_lifecycle_completion_order check (completed_at is null or completed_at >= created_at);

alter table employee_lifecycle_task
    add constraint employee_lifecycle_task_title_required check (btrim(title) <> ''),
    add constraint employee_lifecycle_task_completion_consistent
        check ((completed_at is null and completed_by is null) or
               (completed_at is not null and completed_by is not null and btrim(completed_by) <> ''));

create index leave_application_pending_queue_idx on leave_application (tenant_id, created_at, id)
    where status = 'PENDING';
create index expense_claim_pending_queue_idx on expense_claim (tenant_id, created_at, id)
    where status = 'PENDING';
create index employee_advance_pending_queue_idx on employee_advance (tenant_id, created_at, id)
    where status = 'PENDING';

comment on table approval_delegation is 'Temporary delegation of leave or expense approval and rejection within one tenant.';
comment on table approval_reminder is 'One pending in-app approval reminder per account, consumed when delivered.';
comment on table employee_lifecycle is 'Tenant-scoped employee onboarding and offboarding checklist headers.';
comment on table employee_lifecycle_task is 'Document, asset, access, and clearance tasks for employee lifecycle checklists.';
