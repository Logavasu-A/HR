create table company_access_change (
    id bigint generated always as identity primary key,
    tenant_id uuid not null references company(id),
    user_id bigint not null,
    username varchar(100) not null,
    permission varchar(80) not null,
    effect varchar(8) not null check (effect in ('ALLOW', 'DENY', 'INHERIT')),
    status varchar(8) not null check (status in ('PENDING', 'APPLIED', 'REJECTED')),
    reason varchar(300) not null check (length(btrim(reason)) > 0),
    expires_at timestamptz,
    requester_id bigint not null,
    requester_name varchar(100) not null,
    requested_at timestamptz not null default current_timestamp,
    reviewer_id bigint,
    reviewed_at timestamptz,
    check (reviewer_id is null or reviewer_id <> requester_id),
    check (effect <> 'INHERIT' or expires_at is null),
    check ((status = 'PENDING') = (reviewed_at is null))
);

create index company_access_effective_idx
    on company_access_change (tenant_id, user_id, permission, reviewed_at desc, id desc)
    where status = 'APPLIED';
create index company_access_review_idx on company_access_change (tenant_id, id desc);
create unique index company_access_pending_idx
    on company_access_change (tenant_id, user_id, permission)
    where status = 'PENDING';

create table company_role_access_request (
    id bigint generated always as identity primary key,
    tenant_id uuid not null references company(id),
    role_id bigint,
    target_user_id bigint,
    previous_role_id bigint,
    role_name varchar(100) not null,
    previous jsonb,
    proposed jsonb not null,
    status varchar(8) not null default 'PENDING' check (status in ('PENDING', 'APPLIED', 'REJECTED')),
    reason varchar(300) not null check (length(btrim(reason)) > 0),
    requester_id bigint not null,
    requester_name varchar(100) not null,
    requested_at timestamptz not null default current_timestamp,
    reviewer_id bigint,
    reviewed_at timestamptz,
    check (reviewer_id is null or reviewer_id <> requester_id),
    check ((status = 'PENDING') = (reviewed_at is null))
);
create index company_role_access_review_idx on company_role_access_request (tenant_id, id desc);
create unique index company_role_access_pending_idx
    on company_role_access_request (tenant_id, role_id)
    where status='PENDING' and role_id is not null and target_user_id is null;
create unique index company_role_assignment_pending_idx
    on company_role_access_request (tenant_id, target_user_id)
    where status='PENDING' and target_user_id is not null;
