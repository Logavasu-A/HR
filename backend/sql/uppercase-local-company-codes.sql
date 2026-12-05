\set ON_ERROR_STOP on
begin;
set local lock_timeout = '5s';
set local search_path = hrms_core, pg_catalog;

\ir ../src/resources/db/migration/V14__uppercase_company_codes.sql

commit;
