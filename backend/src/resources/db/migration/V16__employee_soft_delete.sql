-- Deleted employees keep their history and can be restored; their employee codes stay reserved.
alter table employee
    add column deleted_at timestamptz,
    add column deleted_by varchar(100),
    add constraint employee_recycle_metadata_check check ((deleted_at is null) = (deleted_by is null));
create index employee_recycle_list_idx on employee (tenant_id, deleted_at desc, id) where deleted_at is not null;

-- Existing history stays editable, but nothing new may point at a deleted employee.
create function reject_deleted_employee() returns trigger language plpgsql as $$
declare
    target bigint := (to_jsonb(new) ->> tg_argv[0])::bigint;
    gone boolean;
begin
    if target is null or (tg_op = 'UPDATE' and target = (to_jsonb(old) ->> tg_argv[0])::bigint) then
        return new;
    end if;
    execute format('select exists(select 1 from %I.employee where id = $1 and deleted_at is not null)', tg_table_schema)
        into gone using target;
    if gone then
        raise exception 'This employee has been deleted. Restore them from the Recycle Bin first.'
            using errcode = 'foreign_key_violation';
    end if;
    return new;
end $$;

do $$
declare
    link text[];
begin
    foreach link slice 1 in array array[
        ['company_user', 'employee_id'], ['employee', 'reports_to_id'],
        ['appraisal', 'employee_id'], ['attendance', 'employee_id'], ['employee_advance', 'employee_id'],
        ['employee_lifecycle', 'employee_id'], ['expense_claim', 'employee_id'], ['goal', 'employee_id'],
        ['interview', 'interviewer_id'], ['leave_allocation', 'employee_id'], ['leave_application', 'employee_id'],
        ['salary_assignment', 'employee_id'], ['salary_slip', 'employee_id']]
    loop
        if to_regclass(link[1]) is not null then
            execute format('create trigger %I before insert or update on %I for each row execute function reject_deleted_employee(%L)',
                link[1] || '_live_employee', link[1], link[2]);
        end if;
    end loop;
end $$;
