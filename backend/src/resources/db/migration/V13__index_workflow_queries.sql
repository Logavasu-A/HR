-- Keep the general advance list in tenant order. The pending index serves the approval inbox.
create index if not exists employee_advance_tenant_recent_idx
    on employee_advance (tenant_id, id desc);

-- Match the action-filtered platform activity query and both oldest-first review queues.
create index if not exists platform_audit_event_action_recent_idx
    on platform_audit_event (action, id desc);
create index if not exists company_access_change_pending_queue_idx
    on company_access_change (tenant_id, requested_at, id) where status = 'PENDING';
create index if not exists company_role_access_pending_queue_idx
    on company_role_access_request (tenant_id, requested_at, id) where status = 'PENDING';
