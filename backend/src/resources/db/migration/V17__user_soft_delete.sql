-- Deleted logins stay switched off, keep their username reserved and can be restored.
alter table company_user
    add column deleted_at timestamptz,
    add column deleted_by varchar(100),
    add constraint company_user_recycle_metadata_check check ((deleted_at is null) = (deleted_by is null)),
    add constraint company_user_deleted_inactive_check check (deleted_at is null or not active);
create index company_user_recycle_list_idx on company_user (tenant_id, deleted_at desc, id) where deleted_at is not null;
