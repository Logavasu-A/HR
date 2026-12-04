-- Included by enable-local-access-management.sql in the same transaction.
do $$
begin
    if (select rolcanlogin from pg_roles where rolname='hrms_isolation_auth_lookup') then
        raise exception 'Branch scope requires the dedicated non-login lookup role';
    end if;
end;
$$;

grant select (branch_id) on hrms_core.employee to hrms_isolation_auth_lookup;

create function hrms_security.actor_branch() returns bigint
language sql stable security definer
set search_path = pg_catalog
as $$
    select e.branch_id
    from hrms_security.record_access() a
    join hrms_core.employee e on e.id=a.employee_id and e.tenant_id=hrms_security.current_tenant()
    where a.mode='branch'
$$;
alter function hrms_security.actor_branch() owner to hrms_isolation_auth_lookup;
revoke all on function hrms_security.actor_branch() from public;
grant execute on function hrms_security.actor_branch() to hrms_isolation_app;

do $$
declare
    definition text;
    policy record;
    old_modes text := 'ARRAY[''department''::text, ''direct-reports''::text, ''self''::text]';
    new_modes text := 'ARRAY[''department''::text, ''direct-reports''::text, ''self''::text, ''branch''::text]';
    filter_expression text;
begin
    select pg_get_functiondef('hrms_security.record_access()'::regprocedure) into definition;
    if position('''scope:department'',''scope:direct-reports'',''scope:self''' in definition) = 0 then
        raise exception 'The existing record-access function has an unexpected definition';
    end if;
    execute replace(definition, '''scope:department'',''scope:direct-reports'',''scope:self''',
        '''scope:department'',''scope:direct-reports'',''scope:self'',''scope:branch''');

    select pg_get_functiondef('hrms_security.visible_employees()'::regprocedure) into definition;
    if position('OR (a.mode=''direct-reports'' AND e.reports_to_id=a.employee_id)' in definition) = 0 then
        raise exception 'The existing employee visibility function has an unexpected definition';
    end if;
    execute replace(definition, 'OR (a.mode=''direct-reports'' AND e.reports_to_id=a.employee_id)',
        'OR (a.mode=''direct-reports'' AND e.reports_to_id=a.employee_id)
         OR (a.mode=''branch'' AND e.branch_id=hrms_security.actor_branch())');

    for policy in
        select c.relname, p.polname,
               pg_get_expr(p.polqual, p.polrelid) as filter_sql,
               pg_get_expr(p.polwithcheck, p.polrelid) as check_sql
        from pg_policy p join pg_class c on c.oid=p.polrelid
        where c.relnamespace='hrms_core'::regnamespace and p.polname='company_record_scope'
    loop
        if policy.filter_sql is null or position(old_modes in policy.filter_sql) = 0 then
            raise exception 'Unexpected scope policy on %', policy.relname;
        end if;
        filter_expression := replace(policy.filter_sql, old_modes, new_modes);
        if policy.relname='employee' then
            filter_expression := '(' || filter_expression || ') OR (
                (SELECT mode FROM hrms_security.record_access())=''branch''
                AND branch_id=(SELECT hrms_security.actor_branch()))';
        end if;
        execute format('alter policy %I on hrms_core.%I using (%s)%s',
            policy.polname, policy.relname, filter_expression,
            case when policy.check_sql is null then ''
                 else format(' with check (%s)', replace(policy.check_sql, old_modes, new_modes)) end);
    end loop;
end;
$$;

create policy branch_record_scope on hrms_core.branch as restrictive to hrms_isolation_app
    using ((select mode from hrms_security.record_access()) <> 'branch'
        or id = (select hrms_security.actor_branch()));
