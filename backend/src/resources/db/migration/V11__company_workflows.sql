create table approval_delegation (
    id bigint generated always as identity primary key,
    tenant_id uuid not null references company(id),
    delegator_id bigint not null,
    delegate_id bigint not null,
    module varchar(12) not null check (module in ('leave', 'expense')),
    starts_at timestamptz not null,
    expires_at timestamptz not null,
    reason varchar(300) not null,
    revoked_at timestamptz,
    check (delegator_id <> delegate_id),
    check (expires_at > starts_at),
    foreign key (tenant_id, delegator_id) references company_user(tenant_id, id) on delete cascade,
    foreign key (tenant_id, delegate_id) references company_user(tenant_id, id) on delete cascade
);
create index approval_delegation_recipient_idx on approval_delegation (tenant_id, delegate_id, expires_at);
create index approval_delegation_sender_idx on approval_delegation (tenant_id, delegator_id);

create table approval_reminder (
    tenant_id uuid not null references company(id),
    user_id bigint not null,
    due_at timestamptz not null,
    primary key (tenant_id, user_id),
    foreign key (tenant_id, user_id) references company_user(tenant_id, id) on delete cascade
);
create index approval_reminder_due_idx on approval_reminder (tenant_id, due_at);

create table employee_lifecycle (
    id bigint generated always as identity primary key,
    tenant_id uuid not null references company(id),
    employee_id bigint not null,
    kind varchar(12) not null check (kind in ('ONBOARDING', 'OFFBOARDING')),
    effective_date date not null,
    created_at timestamptz not null default current_timestamp,
    created_by varchar(100) not null,
    completed_at timestamptz,
    completed_by varchar(100),
    unique (tenant_id, id),
    foreign key (tenant_id, employee_id) references employee(tenant_id, id)
);
create index employee_lifecycle_employee_idx on employee_lifecycle (tenant_id, employee_id);
create unique index employee_lifecycle_open_idx on employee_lifecycle (tenant_id, employee_id) where completed_at is null;

create table employee_lifecycle_task (
    id bigint generated always as identity primary key,
    tenant_id uuid not null references company(id),
    lifecycle_id bigint not null,
    category varchar(12) not null check (category in ('DOCUMENT', 'ASSET', 'ACCESS', 'CLEARANCE', 'OTHER')),
    title varchar(160) not null,
    note varchar(300),
    completed_at timestamptz,
    completed_by varchar(100),
    foreign key (tenant_id, lifecycle_id) references employee_lifecycle(tenant_id, id) on delete cascade
);
create index employee_lifecycle_task_parent_idx on employee_lifecycle_task (tenant_id, lifecycle_id);
