-- Preserve master identifiers and keep existing unique names reserved while recycled.
alter table branch
    add column deleted_at timestamptz,
    add column deleted_by varchar(100),
    add column is_recycled boolean generated always as (deleted_at is not null) stored,
    add constraint branch_recycle_metadata_check check ((deleted_at is null) = (deleted_by is null)),
    add constraint branch_recycle_reference_key unique (tenant_id, id, is_recycled);
create index branch_recycle_list_idx on branch (tenant_id, deleted_at desc, id) where deleted_at is not null;

alter table department
    add column deleted_at timestamptz,
    add column deleted_by varchar(100),
    add column is_recycled boolean generated always as (deleted_at is not null) stored,
    add constraint department_recycle_metadata_check check ((deleted_at is null) = (deleted_by is null)),
    add constraint department_recycle_reference_key unique (tenant_id, id, is_recycled);
create index department_recycle_list_idx on department (tenant_id, deleted_at desc, id) where deleted_at is not null;

alter table designation
    add column deleted_at timestamptz,
    add column deleted_by varchar(100),
    add column is_recycled boolean generated always as (deleted_at is not null) stored,
    add constraint designation_recycle_metadata_check check ((deleted_at is null) = (deleted_by is null)),
    add constraint designation_recycle_reference_key unique (tenant_id, id, is_recycled);
create index designation_recycle_list_idx on designation (tenant_id, deleted_at desc, id) where deleted_at is not null;

alter table shift_type
    add column deleted_at timestamptz,
    add column deleted_by varchar(100),
    add column is_recycled boolean generated always as (deleted_at is not null) stored,
    add constraint shift_type_recycle_metadata_check check ((deleted_at is null) = (deleted_by is null)),
    add constraint shift_type_recycle_reference_key unique (tenant_id, id, is_recycled);
create index shift_type_recycle_list_idx on shift_type (tenant_id, deleted_at desc, id) where deleted_at is not null;

alter table leave_type
    add column deleted_at timestamptz,
    add column deleted_by varchar(100),
    add column is_recycled boolean generated always as (deleted_at is not null) stored,
    add constraint leave_type_recycle_metadata_check check ((deleted_at is null) = (deleted_by is null)),
    add constraint leave_type_recycle_reference_key unique (tenant_id, id, is_recycled);
create index leave_type_recycle_list_idx on leave_type (tenant_id, deleted_at desc, id) where deleted_at is not null;

alter table expense_type
    add column deleted_at timestamptz,
    add column deleted_by varchar(100),
    add column is_recycled boolean generated always as (deleted_at is not null) stored,
    add constraint expense_type_recycle_metadata_check check ((deleted_at is null) = (deleted_by is null)),
    add constraint expense_type_recycle_reference_key unique (tenant_id, id, is_recycled);
create index expense_type_recycle_list_idx on expense_type (tenant_id, deleted_at desc, id) where deleted_at is not null;

-- These references require a live master, including when a delete races a new reference.
alter table employee
    add column referenced_master_recycled boolean generated always as (false) stored;
alter table job_opening
    add column referenced_master_recycled boolean generated always as (false) stored;
alter table attendance
    add column referenced_master_recycled boolean generated always as (false) stored;
alter table leave_allocation
    add column referenced_master_recycled boolean generated always as (false) stored;
alter table leave_application
    add column referenced_master_recycled boolean generated always as (false) stored;
alter table expense_claim_line
    add column referenced_master_recycled boolean generated always as (false) stored;
alter table employee
    add constraint employee_branch_live_fk
    foreign key (tenant_id, branch_id, referenced_master_recycled)
    references branch (tenant_id, id, is_recycled);
alter table employee
    add constraint employee_department_live_fk
    foreign key (tenant_id, department_id, referenced_master_recycled)
    references department (tenant_id, id, is_recycled);
alter table job_opening
    add constraint job_opening_department_live_fk
    foreign key (tenant_id, department_id, referenced_master_recycled)
    references department (tenant_id, id, is_recycled);
alter table employee
    add constraint employee_designation_live_fk
    foreign key (tenant_id, designation_id, referenced_master_recycled)
    references designation (tenant_id, id, is_recycled);
alter table job_opening
    add constraint job_opening_designation_live_fk
    foreign key (tenant_id, designation_id, referenced_master_recycled)
    references designation (tenant_id, id, is_recycled);
alter table attendance
    add constraint attendance_shift_type_live_fk
    foreign key (tenant_id, shift_id, referenced_master_recycled)
    references shift_type (tenant_id, id, is_recycled);
alter table leave_allocation
    add constraint leave_allocation_leave_type_live_fk
    foreign key (tenant_id, leave_type_id, referenced_master_recycled)
    references leave_type (tenant_id, id, is_recycled);
alter table leave_application
    add constraint leave_application_leave_type_live_fk
    foreign key (tenant_id, leave_type_id, referenced_master_recycled)
    references leave_type (tenant_id, id, is_recycled);
alter table expense_claim_line
    add constraint expense_claim_line_expense_type_live_fk
    foreign key (tenant_id, expense_type_id, referenced_master_recycled)
    references expense_type (tenant_id, id, is_recycled);
