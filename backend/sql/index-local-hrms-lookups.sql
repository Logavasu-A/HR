\set ON_ERROR_STOP on
begin;
set local lock_timeout = '5s';
set local search_path = pg_catalog;

do $$
begin
    if current_database() <> 'hrms'
        or to_regclass('hrms_core.company_user') is null
        or to_regclass('hrms_security.platform_roles') is null then
        raise exception 'Expected the consolidated local HRMS database';
    end if;
end;
$$;

-- Tenant-scoped sign-in can match either a username or an email.
create index if not exists company_user_tenant_username_lookup_idx
    on hrms_core.company_user (tenant_id, lower(username));
create index if not exists company_user_tenant_email_lookup_idx
    on hrms_core.company_user (tenant_id, lower(email));

-- Match the equality filters before the date range or sort columns.
create index if not exists attendance_tenant_date_idx
    on hrms_core.attendance (tenant_id, attendance_date desc);
create index if not exists attendance_tenant_employee_date_idx
    on hrms_core.attendance (tenant_id, employee_id, attendance_date desc);
create index if not exists leave_application_tenant_employee_date_idx
    on hrms_core.leave_application (tenant_id, employee_id, from_date desc);
create index if not exists salary_slip_tenant_employee_status_period_idx
    on hrms_core.salary_slip (tenant_id, employee_id, status, period_year desc, period_month desc);
create index if not exists notification_tenant_user_created_idx
    on hrms_core.notification (tenant_id, user_id, created_at desc);
create index if not exists notification_tenant_user_unread_idx
    on hrms_core.notification (tenant_id, user_id) where not is_read;
create index if not exists audit_log_tenant_time_idx
    on hrms_core.audit_log (tenant_id, at desc, id desc);
create index if not exists platform_audit_event_tenant_time_idx
    on hrms_core.platform_audit_event (tenant_id, occurred_at desc, id desc);

-- Check each foreign key against current indexes, including those just created.
-- Longer keys go first so a composite index can also cover a shorter key.
do $$
declare
    fk record;
    column_list text;
    index_name text;
    indexes_added integer := 0;
begin
    for fk in
        select k.conrelid, k.conkey, k.conname, n.nspname, c.relname
        from pg_constraint k
        join pg_class c on c.oid = k.conrelid
        join pg_namespace n on n.oid = c.relnamespace
        where k.contype = 'f'
          and n.nspname in ('hrms_core', 'hrms_security')
        order by cardinality(k.conkey) desc, n.nspname, c.relname, k.conname
    loop
        if exists (
            select 1
            from pg_index i
            join pg_class idx on idx.oid = i.indexrelid
            join pg_am am on am.oid = idx.relam
            where i.indrelid = fk.conrelid
              and i.indisvalid and i.indisready and i.indislive
              and i.indpred is null and am.amname = 'btree'
              and i.indnkeyatts >= cardinality(fk.conkey)
              and array(
                  select key.attnum
                  from unnest(i.indkey::smallint[]) with ordinality as key(attnum, position)
                  where key.position <= cardinality(fk.conkey)
                  order by key.attnum
              ) = array(select attnum from unnest(fk.conkey) as key(attnum) order by attnum)
        ) then
            continue;
        end if;

        select string_agg(quote_ident(a.attname), ', ' order by key.position)
        into column_list
        from unnest(fk.conkey) with ordinality as key(attnum, position)
        join pg_attribute a on a.attrelid = fk.conrelid and a.attnum = key.attnum;

        index_name := fk.conname || '_idx';
        if octet_length(index_name) > 63 then
            index_name := left(index_name, 48) || '_' || left(md5(index_name), 10);
        end if;
        execute format('create index %I on %I.%I (%s)', index_name, fk.nspname, fk.relname, column_list);
        indexes_added := indexes_added + 1;
    end loop;
    raise notice 'Added % missing foreign key indexes', indexes_added;
end;
$$;

commit;

-- Refresh planner statistics after all new indexes are available.
analyze;
