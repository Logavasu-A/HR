\set ON_ERROR_STOP on
\getenv runtime_password HRMS_ISOLATION_RUNTIME_PASSWORD
\getenv signing_key HRMS_ISOLATION_RLS_KEY
\getenv owner_username HRMS_BOOTSTRAP_ADMIN_USERNAME
\getenv owner_password HRMS_BOOTSTRAP_ADMIN_PASSWORD
\if :{?runtime_password}
\else
    \set runtime_password ''
\endif
\if :{?signing_key}
\else
    \set signing_key ''
\endif
\if :{?owner_username}
\else
    \set owner_username ''
\endif
\if :{?owner_password}
\else
    \set owner_password ''
\endif

begin;
set local password_encryption = 'scram-sha-256';

do $$
begin
    if current_user <> 'postgres' or current_database() in ('postgres', 'template0', 'template1') then
        raise exception 'Connect as postgres to a dedicated empty HRMS database';
    end if;
    if exists (select from pg_namespace where nspname !~ '^pg_' and nspname not in ('public','information_schema'))
        or exists (select from pg_class where relnamespace = 'public'::regnamespace)
        or exists (select from pg_proc where pronamespace = 'public'::regnamespace)
        or exists (select from pg_type where typnamespace = 'public'::regnamespace)
        or exists (select from pg_extension where extname <> 'plpgsql')
        or exists (select from pg_roles where rolname in (
            'hrms_isolation_app','hrms_isolation_owner','hrms_isolation_auth_lookup',
            'hrms_isolation_metrics','hrms_isolation_audit_reader')) then
        raise exception 'Bootstrap requires an empty database in a cluster without existing HRMS roles';
    end if;
end
$$;

select (length(:'runtime_password') >= 24 and :'signing_key' ~ '^[0-9A-Fa-f]{64}$'
    and :'owner_username' ~ '^[a-z0-9][a-z0-9._-]{0,79}$'
    and length(:'owner_password') >= 12 and octet_length(:'owner_password') <= 72
    and btrim(:'owner_password') <> '' and :'owner_password' !~ E'[\r\n]'
    and :'runtime_password' <> :'owner_password') as bootstrap_inputs_valid \gset
\if :bootstrap_inputs_valid
\else
    do $$ begin raise exception 'Check the bootstrap username, passwords, and 32-byte hex signing key'; end $$;
\endif

create role hrms_isolation_owner nologin;
create role hrms_isolation_auth_lookup nologin;
create role hrms_isolation_metrics nologin;
create role hrms_isolation_audit_reader nologin;
create role hrms_isolation_app login nosuperuser nocreatedb nocreaterole noreplication nobypassrls
    password :'runtime_password';

\ir isolation-schema-v15.sql

insert into hrms_security.signing_key (singleton, secret)
values (true, pg_catalog.decode(:'signing_key', 'hex'));

with owner_account as (
    insert into hrms_core.platform_users (username, password_hash)
    values (:'owner_username', hrms_security.crypt(:'owner_password', hrms_security.gen_salt('bf', 12)))
    returning id
)
insert into hrms_security.platform_roles (user_id, role)
select id, 'GLOBAL_SUPER_ADMIN' from owner_account;

commit;
