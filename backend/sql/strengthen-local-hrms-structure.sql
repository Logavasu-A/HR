\set ON_ERROR_STOP on
begin;
set local lock_timeout = '5s';
set local search_path = hrms_core, pg_catalog;

do $$
begin
    if current_database() <> 'hrms'
        or to_regclass('hrms_core.platform_sessions') is null
        or to_regclass('hrms_archive.original_records') is null then
        raise exception 'Expected the consolidated local HRMS database';
    end if;
end;
$$;

\ir ../src/resources/db/migration/V9__index_platform_session_cleanup.sql

alter table hrms_archive.original_records
    add column record_id bigint generated always as identity,
    add constraint original_records_pkey primary key (record_id),
    add constraint original_records_table_name_not_blank check (btrim(table_name) <> ''),
    add constraint original_records_payload_is_object check (jsonb_typeof(payload) = 'object');

comment on schema hrms_core is 'Live HRMS business records, account data, sessions and audit history.';
comment on schema hrms_security is 'Tenant access policies, permission data and security functions.';
comment on schema hrms_archive is 'Restricted historical records preserved during database consolidation.';
comment on table hrms_archive.original_records is 'Original record versions preserved during the HRMS database consolidation.';
comment on column hrms_archive.original_records.table_name is 'Source table name at the time of consolidation.';
comment on column hrms_archive.original_records.payload is 'Original record as a JSON object, preserved with its source field names.';

commit;
