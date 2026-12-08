-- Data-free consolidated HRMS schema at V15, including ownership, ACLs and RLS.
-- Install through bootstrap-local-isolation.sql on a dedicated empty PostgreSQL cluster.

--
-- PostgreSQL database dump
--


-- Dumped from database version 18.7
-- Dumped by pg_dump version 18.7

SET statement_timeout = 0;
SET lock_timeout = 0;
SET idle_in_transaction_session_timeout = 0;
SET transaction_timeout = 0;
SET client_encoding = 'UTF8';
SET standard_conforming_strings = on;
SELECT pg_catalog.set_config('search_path', '', false);
SET check_function_bodies = false;
SET xmloption = content;
SET client_min_messages = warning;
SET row_security = off;

--
-- Name: hrms_archive; Type: SCHEMA; Schema: -; Owner: postgres
--

CREATE SCHEMA hrms_archive;


ALTER SCHEMA hrms_archive OWNER TO postgres;

--
-- Name: SCHEMA hrms_archive; Type: COMMENT; Schema: -; Owner: postgres
--

COMMENT ON SCHEMA hrms_archive IS 'Restricted historical records preserved during database consolidation.';


--
-- Name: hrms_core; Type: SCHEMA; Schema: -; Owner: pg_database_owner
--

CREATE SCHEMA hrms_core;


ALTER SCHEMA hrms_core OWNER TO pg_database_owner;

--
-- Name: SCHEMA hrms_core; Type: COMMENT; Schema: -; Owner: pg_database_owner
--

COMMENT ON SCHEMA hrms_core IS 'Live HRMS business records, account data, sessions and audit history.';


--
-- Name: hrms_security; Type: SCHEMA; Schema: -; Owner: hrms_isolation_owner
--

CREATE SCHEMA hrms_security;


ALTER SCHEMA hrms_security OWNER TO hrms_isolation_owner;

--
-- Name: SCHEMA hrms_security; Type: COMMENT; Schema: -; Owner: hrms_isolation_owner
--

COMMENT ON SCHEMA hrms_security IS 'Tenant access policies, permission data and security functions.';


--
-- Name: pgcrypto; Type: EXTENSION; Schema: -; Owner: -
--

CREATE EXTENSION IF NOT EXISTS pgcrypto WITH SCHEMA hrms_security;


--
-- Name: EXTENSION pgcrypto; Type: COMMENT; Schema: -; Owner: 
--

COMMENT ON EXTENSION pgcrypto IS 'cryptographic functions';


--
-- Name: assign_role_permission_company(); Type: FUNCTION; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE FUNCTION hrms_core.assign_role_permission_company() RETURNS trigger
    LANGUAGE plpgsql
    AS $$
begin
    if new.tenant_id is null then
        select tenant_id into new.tenant_id from role where id = new.role_id;
    end if;
    return new;
end;
$$;


ALTER FUNCTION hrms_core.assign_role_permission_company() OWNER TO hrms_isolation_owner;

--
-- Name: revoke_company_sessions(); Type: FUNCTION; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE FUNCTION hrms_core.revoke_company_sessions() RETURNS trigger
    LANGUAGE plpgsql
    AS $$
begin
    delete from company_session where tenant_id = new.id;
    return new;
end;
$$;


ALTER FUNCTION hrms_core.revoke_company_sessions() OWNER TO hrms_isolation_owner;

--
-- Name: actor_branch(); Type: FUNCTION; Schema: hrms_security; Owner: hrms_isolation_auth_lookup
--

CREATE FUNCTION hrms_security.actor_branch() RETURNS bigint
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO 'pg_catalog'
    AS $$
    select e.branch_id
    from hrms_security.record_access() a
    join hrms_core.employee e on e.id=a.employee_id and e.tenant_id=hrms_security.current_tenant()
    where a.mode='branch'
$$;


ALTER FUNCTION hrms_security.actor_branch() OWNER TO hrms_isolation_auth_lookup;

--
-- Name: audit_center(uuid, uuid, text, timestamp with time zone, timestamp with time zone, uuid, text, text, uuid, text, integer); Type: FUNCTION; Schema: hrms_security; Owner: hrms_isolation_audit_reader
--

CREATE FUNCTION hrms_security.audit_center(session_key uuid, actor_key uuid, proof text, from_time timestamp with time zone, until_time timestamp with time zone, company_filter uuid, source_filter text, outcome_filter text, approval_filter uuid, search_filter text, page_start integer) RETURNS jsonb
    LANGUAGE plpgsql STABLE SECURITY DEFINER
    SET search_path TO 'pg_catalog'
    AS $_$
DECLARE tx xid8 := pg_current_xact_id_if_assigned();
BEGIN
    IF tx IS NULL OR session_key IS NULL OR actor_key IS NULL OR proof IS NULL OR proof !~ '^[0-9a-f]{64}$'
       OR proof IS DISTINCT FROM (SELECT encode(hrms_security.hmac(convert_to(
           'audit-center:'||session_key||':'||actor_key||':'||pg_backend_pid()||':'||tx,'UTF8'), secret,'sha256'),'hex')
           FROM hrms_security.signing_key WHERE singleton)
       OR NOT EXISTS (SELECT 1 FROM hrms_core.platform_sessions s JOIN hrms_core.platform_users u ON u.id=s.user_id
                      JOIN hrms_security.platform_roles r ON r.user_id=u.id WHERE s.id=session_key AND u.id=actor_key
                      AND s.expires_at>statement_timestamp() AND u.active AND r.role='GLOBAL_SUPER_ADMIN') THEN
        RAISE EXCEPTION 'Audit Center authorization required' USING ERRCODE='42501';
    END IF;
    IF from_time IS NULL OR until_time IS NULL OR from_time>=until_time OR until_time-from_time>interval '366 days'
       OR page_start IS NULL OR page_start NOT BETWEEN 0 AND 10000 OR length(search_filter)>80
       OR source_filter NOT IN ('','PLATFORM','COMPANY','FINANCE')
       OR outcome_filter NOT IN ('','SUCCESS','DENIED','FAILED') THEN
        RAISE EXCEPTION 'Invalid audit query' USING ERRCODE='22023';
    END IF;

    RETURN (
      WITH entries AS (
        SELECT 'PLATFORM' AS source, 'p:'||p.id AS key, p.occurred_at AS occurred, p.tenant_id,
               p.actor AS actor, p.actor_id::text AS actor_id, p.actor_role, p.workspace_id::text AS workspace,
               p.action, p.request_path AS path, p.request_method AS method, p.request_id, p.remote_address AS ip,
               coalesce(p.http_status, CASE WHEN p.action LIKE '%FAILED' THEN 401
                    WHEN p.action LIKE '%DENIED' THEN 403 ELSE 200 END) AS status,
               NULL::uuid AS approval_id, NULL::text AS approval_state, NULL::text AS reason,
               NULL::text AS maker, NULL::text AS checker
          FROM hrms_core.platform_audit_event p
          WHERE source_filter IN ('','PLATFORM') AND p.occurred_at>=from_time AND p.occurred_at<until_time
            AND (company_filter IS NULL OR p.tenant_id=company_filter) AND approval_filter IS NULL
        UNION ALL
        SELECT 'COMPANY', 'c:'||a.id, a.at AT TIME ZONE 'Asia/Kolkata', a.tenant_id,
               a.username, a.actor_key::text, a.actor_role, NULL, a.action, a.path, a.method,
               coalesce(a.request_id,substring(a.path from '#([0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12})$')::uuid),
               a.ip, coalesce(a.status,200),
               NULL,NULL,NULL,NULL,NULL
          FROM hrms_core.audit_log a
          WHERE source_filter IN ('','COMPANY') AND a.at>=from_time AT TIME ZONE 'Asia/Kolkata'
            AND a.at<until_time AT TIME ZONE 'Asia/Kolkata'
            AND (company_filter IS NULL OR a.tenant_id=company_filter) AND approval_filter IS NULL
        UNION ALL
        SELECT 'FINANCE', 'f:'||f.id, f.occurred_at, f.tenant_id, f.actor, f.actor, f.actor_role,
               nullif(f.workspace,''), f.action, coalesce(a.path,f.path), f.method, f.request_id, f.ip, f.status,
               f.related_id,a.status,a.reason,a.maker,a.checker
          FROM hrms_security.finance_event f
          LEFT JOIN hrms_security.finance_approval a ON (a.tenant_id,a.id)=(f.tenant_id,f.related_id)
          WHERE source_filter IN ('','FINANCE') AND f.occurred_at>=from_time AND f.occurred_at<until_time
            AND (company_filter IS NULL OR f.tenant_id=company_filter)
            AND (approval_filter IS NULL OR f.related_id=approval_filter)
      ), projected AS (
        SELECT e.source,e.key,e.occurred,e.tenant_id,c.name AS company,e.actor,e.actor_id,e.actor_role,e.workspace,
               CASE WHEN e.action IN ('ACCEPT_ADMIN_INVITATION','CONTROL_TOWER_READ','CREATE_COMPANY','EDIT_COMPANY',
                   'ISSUE_ADMIN_INVITATION','OWNER_LOGIN','PLATFORM_LOGIN','PLATFORM_ROLE_CHANGE','REACTIVATE_COMPANY',
                   'REVOKE_ADMIN_INVITATION','SUSPEND_COMPANY','WORKSPACE_CLOSE','WORKSPACE_OPEN','WORKSPACE_REQUEST',
                   'WORKSPACE_REQUEST_DENIED','WORKSPACE_SWITCH','APPROVE','CREATE','DECISION','DELETE','FINANCIAL_DENIAL',
                   'LOGIN','LOGIN_FAILED','READ_BANK_DETAILS','REJECT','SUBMIT','UPDATE','UPDATE_BANK_DETAILS','VIEW',
                   'CHANGE_APPROVED','CHANGE_EXECUTED','CHANGE_QUEUED','CHANGE_REJECTED','FINANCIAL_READ',
                   'STEP_UP_FAILED','STEP_UP_GRANTED','STEP_UP_THROTTLED','FINANCE_STEP_UP','FINANCE_STEP_UP_FAILED',
                   'AUTHORIZATION_DENIED','PLATFORM_REQUEST','AUDIT_CENTER_READ','REQUEST_COMPLETED') THEN e.action
                   ELSE 'REQUEST_COMPLETED' END AS action,
               hrms_security.audit_operation(e.path) AS operation,
               CASE WHEN e.method IN ('GET','POST','PUT','DELETE','PATCH','HEAD') THEN e.method END AS method,
               e.request_id, CASE WHEN ip ~ '^[0-9a-fA-F:.]{2,45}$' THEN ip END AS ip,
               e.status, CASE WHEN e.status<400 THEN 'SUCCESS' WHEN e.status<500 THEN 'DENIED' ELSE 'FAILED' END AS outcome,
               e.approval_id,e.approval_state,e.reason,e.maker,e.checker
          FROM entries e LEFT JOIN hrms_core.company c ON c.id=e.tenant_id
      ), page AS (
        SELECT * FROM projected p WHERE (outcome_filter='' OR p.outcome=outcome_filter)
          AND (search_filter='' OR strpos(lower(concat_ws(' ',p.action,p.operation,p.actor,p.company,
                  p.request_id::text,p.approval_id::text)),lower(search_filter))>0)
        ORDER BY p.occurred DESC,p.key DESC LIMIT 51 OFFSET page_start
      )
      SELECT coalesce(jsonb_agg(to_jsonb(p) ORDER BY p.occurred DESC,p.key DESC),'[]'::jsonb) FROM page p
    );
END;
$_$;


ALTER FUNCTION hrms_security.audit_center(session_key uuid, actor_key uuid, proof text, from_time timestamp with time zone, until_time timestamp with time zone, company_filter uuid, source_filter text, outcome_filter text, approval_filter uuid, search_filter text, page_start integer) OWNER TO hrms_isolation_audit_reader;

--
-- Name: audit_operation(text); Type: FUNCTION; Schema: hrms_security; Owner: postgres
--

CREATE FUNCTION hrms_security.audit_operation(raw text) RETURNS text
    LANGUAGE sql IMMUTABLE
    SET search_path TO 'pg_catalog'
    AS $_$
    SELECT CASE
      WHEN raw ~ '^/api/core/employees/[0-9]+/bank-details([/#?]|$)' THEN 'Employee bank details'
      WHEN raw ~ '^/api/payroll/runs/[0-9]+/submit([/#?]|$)' THEN 'Payroll submission'
      WHEN raw ~ '^/api/payroll/runs/[0-9]+/slips([/#?]|$)' THEN 'Payroll slips'
      WHEN raw ~ '^/api/payroll/runs([/#?]|$)' THEN 'Payroll runs'
      WHEN raw ~ '^/api/payroll/(structures|components|assignments)([/#?]|$)' THEN 'Salary configuration'
      WHEN raw ~ '^/api/me/payslips([/#?]|$)' THEN 'Employee payslips'
      WHEN raw ~ '^/api/sensitive/approvals([/#?]|$)' THEN 'Financial approval'
      WHEN raw ~ '^/api/sensitive/step-up([/#?]|$)' THEN 'Financial verification'
      WHEN raw ~ '^/api/platform/audit([/#?]|$)' THEN 'Audit Center'
      WHEN raw ~ '^/api/platform/control-tower([/#?]|$)' THEN 'Control Tower'
      WHEN raw ~ '^/api/platform/workspace([/#?]|$)' THEN 'Admin View'
      WHEN raw ~ '^/api/platform/access([/#?]|$)' THEN 'Platform role access'
      WHEN raw ~ '^/api/platform/companies([/#?]|$)' THEN 'Company registry'
      WHEN raw ~ '^/api/(platform/)?auth([/#?]|$)' THEN 'Authentication'
      WHEN raw ~ '^/api/core/employees([/#?]|$)' THEN 'Employee records'
      WHEN raw ~ '^/api/core([/#?]|$)' THEN 'Core HR'
      WHEN raw ~ '^/api/admin([/#?]|$)' THEN 'Company administration'
      WHEN raw ~ '^/api/attendance([/#?]|$)' THEN 'Attendance'
      WHEN raw ~ '^/api/leave([/#?]|$)' THEN 'Leave'
      WHEN raw ~ '^/api/expense([/#?]|$)' THEN 'Expenses'
      WHEN raw ~ '^/api/recruitment([/#?]|$)' THEN 'Recruitment'
      WHEN raw ~ '^/api/performance([/#?]|$)' THEN 'Performance'
      WHEN raw ~ '^/api/(dashboard|me|notifications)([/#?]|$)' THEN 'Company workspace'
      ELSE 'Restricted audit metadata' END
$_$;


ALTER FUNCTION hrms_security.audit_operation(raw text) OWNER TO postgres;

--
-- Name: control_tower(date, integer, uuid); Type: FUNCTION; Schema: hrms_security; Owner: hrms_isolation_metrics
--

CREATE FUNCTION hrms_security.control_tower(start_month date, month_count integer, company_filter uuid) RETURNS jsonb
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO 'pg_catalog'
    AS $$
WITH bounds AS (
    SELECT start_month AS first_day, (start_month + make_interval(months => month_count))::date AS last_day
    WHERE month_count IN (1,12) AND extract(day from start_month) = 1
),
companies AS MATERIALIZED (
    SELECT c.id, c.name, c.code, c.status, c.currency, c.timezone
    FROM hrms_core.company c CROSS JOIN bounds
    WHERE company_filter IS NULL OR c.id = company_filter
),
departments AS (
    SELECT e.tenant_id, e.department_id, d.name, count(*) AS employees,
           count(*) FILTER (WHERE e.status = 'ACTIVE') AS active
    FROM hrms_core.employee e JOIN companies c ON c.id = e.tenant_id
    LEFT JOIN hrms_core.department d ON (d.tenant_id,d.id) = (e.tenant_id,e.department_id)
    GROUP BY e.tenant_id,e.department_id,d.name
),
workforce AS (
    SELECT tenant_id, sum(employees) AS employees, sum(active) AS active,
           jsonb_agg(jsonb_build_object('name',coalesce(name,'Unassigned'),'employees',employees,'active',active)
               ORDER BY active DESC, name NULLS LAST, department_id) AS departments
    FROM departments GROUP BY tenant_id
),
open_roles AS (
    SELECT j.tenant_id, count(*) AS openings, sum(coalesce(j.vacancies,1)) AS vacancies
    FROM hrms_core.job_opening j JOIN companies c ON c.id=j.tenant_id WHERE j.status='OPEN' GROUP BY j.tenant_id
),
unread AS (
    SELECT n.tenant_id,count(*) AS notifications
    FROM hrms_core.notification n JOIN companies c ON c.id=n.tenant_id WHERE NOT n.is_read GROUP BY n.tenant_id
),
invitations AS (
    SELECT DISTINCT ON (i.tenant_id) i.tenant_id,
           CASE WHEN i.accepted_at IS NULL AND i.revoked_at IS NULL THEN
               CASE WHEN i.expires_at <= current_timestamp THEN 'EXPIRED'
                    WHEN i.delivery_status='FAILED' THEN 'DELIVERY_FAILED' END END AS alert
    FROM hrms_core.company_admin_invitation i JOIN companies c ON c.id=i.tenant_id
    WHERE c.status='PENDING' ORDER BY i.tenant_id,i.created_at DESC,i.id
),
facts AS (
    SELECT e.tenant_id, date_trunc('month', m.day)::date AS month, m.metric, count(*)::numeric AS value
    FROM hrms_core.employee e JOIN companies c ON c.id=e.tenant_id CROSS JOIN bounds b
    CROSS JOIN LATERAL (VALUES (e.date_of_joining,'joiners'),(e.relieving_date,'leavers')) m(day,metric)
    WHERE m.day >= b.first_day AND m.day < b.last_day GROUP BY 1,2,3
    UNION ALL
    SELECT a.tenant_id,date_trunc('month',a.attendance_date)::date,m.metric,sum(m.value)
    FROM hrms_core.attendance a JOIN companies c ON c.id=a.tenant_id CROSS JOIN bounds b
    CROSS JOIN LATERAL (VALUES ('attendanceRecords',1),('worked',
        CASE WHEN a.status IN ('PRESENT','WORK_FROM_HOME','HALF_DAY') THEN 1 ELSE 0 END),
        ('absences',CASE WHEN a.status='ABSENT' THEN 1 ELSE 0 END)) m(metric,value)
    WHERE a.attendance_date >= b.first_day AND a.attendance_date < b.last_day GROUP BY 1,2,3
    UNION ALL
    SELECT l.tenant_id,date_trunc('month',l.from_date)::date,m.metric,sum(m.value)
    FROM hrms_core.leave_application l JOIN companies c ON c.id=l.tenant_id CROSS JOIN bounds b
    CROSS JOIN LATERAL (VALUES ('leaveRequests',1),('leaveApproved',CASE WHEN l.status='APPROVED' THEN 1 ELSE 0 END),
        ('leavePending',CASE WHEN l.status='PENDING' THEN 1 ELSE 0 END),
        ('leaveDays',CASE WHEN l.status='APPROVED' THEN l.total_days ELSE 0 END)) m(metric,value)
    WHERE l.from_date >= b.first_day AND l.from_date < b.last_day GROUP BY 1,2,3
    UNION ALL
    SELECT j.tenant_id,date_trunc('month',j.posted_on)::date,'jobsPosted',count(*)
    FROM hrms_core.job_opening j JOIN companies c ON c.id=j.tenant_id CROSS JOIN bounds b
    WHERE j.posted_on >= b.first_day AND j.posted_on < b.last_day GROUP BY 1,2
    UNION ALL
    SELECT a.tenant_id,date_trunc('month',a.applied_on)::date,'applicants',count(*)
    FROM hrms_core.job_applicant a JOIN companies c ON c.id=a.tenant_id CROSS JOIN bounds b
    WHERE a.applied_on >= b.first_day AND a.applied_on < b.last_day GROUP BY 1,2
),
company_facts AS (
    SELECT tenant_id,jsonb_object_agg(metric,value) AS counts
    FROM (SELECT tenant_id,metric,sum(value) AS value FROM facts GROUP BY 1,2) per_metric GROUP BY tenant_id
),
monthly_facts AS (
    SELECT month,jsonb_object_agg(metric,value) AS counts
    FROM (SELECT month,metric,sum(value) AS value FROM facts GROUP BY 1,2) per_metric GROUP BY month
),
payroll AS (
    SELECT p.tenant_id,c.currency,p.period_year,p.period_month,count(*) AS runs,
           count(p.total_net) AS valued_runs,sum(p.total_net) AS net
    FROM hrms_core.payroll_run p JOIN companies c ON c.id=p.tenant_id CROSS JOIN bounds b
    WHERE p.status='SUBMITTED' AND p.period_month BETWEEN 1 AND 12
      AND (p.period_year,p.period_month) >= (extract(year from b.first_day),extract(month from b.first_day))
      AND (p.period_year,p.period_month) < (extract(year from b.last_day),extract(month from b.last_day))
    GROUP BY 1,2,3,4
),
company_payroll AS (
    SELECT tenant_id,sum(runs) AS runs,sum(valued_runs) AS valued_runs,sum(net)::text AS net FROM payroll GROUP BY 1
),
monthly_payroll AS (
    SELECT period_year,period_month,jsonb_agg(jsonb_build_object('currency',currency,'net',net,'runs',runs)
        ORDER BY currency) AS amounts
    FROM (SELECT period_year,period_month,currency,sum(net)::text AS net,sum(runs) AS runs
          FROM payroll GROUP BY 1,2,3) per_currency GROUP BY 1,2
),
global_payroll AS (
    SELECT jsonb_agg(jsonb_build_object('currency',currency,'net',net,'runs',runs,'valuedRuns',valued_runs)
                     ORDER BY currency) AS amounts
    FROM (SELECT currency,sum(net)::text AS net,sum(runs) AS runs,sum(valued_runs) AS valued_runs
          FROM payroll GROUP BY currency) per_currency
)
SELECT jsonb_build_object(
    'companies',coalesce((
        SELECT jsonb_agg(jsonb_build_object('id',c.id,'name',c.name,'code',c.code,'status',c.status,'currency',c.currency,
            'timezone',c.timezone,'employees',coalesce(w.employees,0),'activeEmployees',coalesce(w.active,0),
            'departments',coalesce(w.departments,'[]'),'counts',coalesce(f.counts,'{}'),
            'openJobs',coalesce(j.openings,0),'vacancies',coalesce(j.vacancies,0),'unread',coalesce(n.notifications,0),
            'invitationAlert',i.alert,'payrollRuns',coalesce(p.runs,0),'valuedPayrollRuns',coalesce(p.valued_runs,0),'netPayroll',p.net)
            ORDER BY lower(c.name),c.id)
        FROM companies c LEFT JOIN workforce w ON w.tenant_id=c.id LEFT JOIN company_facts f ON f.tenant_id=c.id
        LEFT JOIN open_roles j ON j.tenant_id=c.id LEFT JOIN unread n ON n.tenant_id=c.id
        LEFT JOIN invitations i ON i.tenant_id=c.id LEFT JOIN company_payroll p ON p.tenant_id=c.id
    ),'[]'),
    'payroll',coalesce((SELECT amounts FROM global_payroll),'[]'),
    'months',coalesce((
        SELECT jsonb_agg(jsonb_build_object('month',to_char(m.month,'YYYY-MM'),'counts',coalesce(f.counts,'{}'),
             'payroll',coalesce(p.amounts,'[]')) ORDER BY m.month)
        FROM bounds b CROSS JOIN LATERAL generate_series(b.first_day::timestamp,b.last_day::timestamp - interval '1 month',
                                                       interval '1 month') m(month)
        LEFT JOIN monthly_facts f ON f.month=m.month::date
        LEFT JOIN monthly_payroll p ON (p.period_year,p.period_month)=(extract(year from m.month),extract(month from m.month))
    ),'[]'))
$$;


ALTER FUNCTION hrms_security.control_tower(start_month date, month_count integer, company_filter uuid) OWNER TO hrms_isolation_metrics;

--
-- Name: current_tenant(); Type: FUNCTION; Schema: hrms_security; Owner: hrms_isolation_owner
--

CREATE FUNCTION hrms_security.current_tenant() RETURNS uuid
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO 'pg_catalog'
    AS $$
    SELECT (hrms_security.verified_access_claim())[1]::uuid
$$;


ALTER FUNCTION hrms_security.current_tenant() OWNER TO hrms_isolation_owner;

--
-- Name: invitation_company(text); Type: FUNCTION; Schema: hrms_security; Owner: hrms_isolation_auth_lookup
--

CREATE FUNCTION hrms_security.invitation_company(digest text) RETURNS uuid
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO 'pg_catalog'
    AS $_$
    SELECT i.tenant_id FROM hrms_core.company_admin_invitation i
     WHERE length(digest) = 64 AND digest ~ '^[0-9a-f]+$' AND i.secret_hash = digest
       AND i.accepted_at IS NULL AND i.revoked_at IS NULL AND i.expires_at > current_timestamp
$_$;


ALTER FUNCTION hrms_security.invitation_company(digest text) OWNER TO hrms_isolation_auth_lookup;

--
-- Name: lookup_account(boolean, text, text); Type: FUNCTION; Schema: hrms_security; Owner: hrms_isolation_auth_lookup
--

CREATE FUNCTION hrms_security.lookup_account(allow_additional boolean, company_code text, identifier text) RETURNS TABLE(user_id bigint, tenant_id uuid)
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO 'pg_catalog'
    AS $$
    SELECT u.id, u.tenant_id FROM hrms_core.company_user u JOIN hrms_core.company c ON c.id = u.tenant_id
     WHERE (allow_additional OR c.id = '00000000-0000-0000-0000-000000000001'::uuid)
       AND lower(c.code) = lower(company_code) AND c.status = 'ACTIVE'
       AND (lower(u.username) = lower(identifier) OR lower(u.email) = lower(identifier))
     ORDER BY CASE WHEN lower(u.username) = lower(identifier) THEN 0 ELSE 1 END
     FETCH FIRST 1 ROW WITH TIES
$$;


ALTER FUNCTION hrms_security.lookup_account(allow_additional boolean, company_code text, identifier text) OWNER TO hrms_isolation_auth_lookup;

--
-- Name: record_access(); Type: FUNCTION; Schema: hrms_security; Owner: hrms_isolation_auth_lookup
--

CREATE FUNCTION hrms_security.record_access() RETURNS TABLE(mode text, actor_id bigint, employee_id bigint, department_id bigint)
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO 'pg_catalog'
    AS $$
    WITH claim AS MATERIALIZED (SELECT hrms_security.verified_access_claim() AS v)
    SELECT CASE WHEN claim.v IS NULL THEN 'deny'
          WHEN cardinality(claim.v)=1 THEN 'company'
          WHEN u.id IS NULL THEN 'deny'
          WHEN markers.total=0 THEN 'company'
          WHEN markers.total=1 AND markers.marker IN ('scope:department','scope:direct-reports','scope:self','scope:branch')
            THEN split_part(markers.marker,':',2)
          ELSE 'deny' END,
          u.id,u.employee_id,e.department_id
    FROM claim
    LEFT JOIN hrms_core.company_user u ON (u.tenant_id,u.id)=(claim.v[1]::uuid,claim.v[2]::bigint) AND u.active
    LEFT JOIN hrms_core.employee e ON (e.tenant_id,e.id)=(u.tenant_id,u.employee_id)
    CROSS JOIN LATERAL (
        SELECT count(*) AS total,min(p.permission) AS marker FROM hrms_core.role_permission p
        WHERE (p.tenant_id,p.role_id)=(u.tenant_id,u.role_id) AND p.permission LIKE 'scope:%'
    ) markers
$$;


ALTER FUNCTION hrms_security.record_access() OWNER TO hrms_isolation_auth_lookup;

--
-- Name: session_active(uuid, uuid, bigint); Type: FUNCTION; Schema: hrms_security; Owner: hrms_isolation_auth_lookup
--

CREATE FUNCTION hrms_security.session_active(session_id uuid, company_id uuid, actor_id bigint) RETURNS boolean
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO 'pg_catalog'
    AS $$
    SELECT EXISTS (
        SELECT FROM hrms_core.company_session s JOIN hrms_core.company c ON c.id = s.tenant_id
         WHERE s.id = session_id AND s.tenant_id = company_id AND s.user_id = actor_id
           AND s.expires_at > current_timestamp AND c.status = 'ACTIVE')
$$;


ALTER FUNCTION hrms_security.session_active(session_id uuid, company_id uuid, actor_id bigint) OWNER TO hrms_isolation_auth_lookup;

--
-- Name: verified_access_claim(); Type: FUNCTION; Schema: hrms_security; Owner: hrms_isolation_owner
--

CREATE FUNCTION hrms_security.verified_access_claim() RETURNS text[]
    LANGUAGE plpgsql STABLE SECURITY DEFINER
    SET search_path TO 'pg_catalog'
    AS $_$
DECLARE
    setting text := current_setting('hrms.tenant_binding',true);
    txid xid8 := pg_current_xact_id_if_assigned();
    pieces text[];
    msg text;
    secret_key bytea;
    expected bytea;
    supplied bytea;
    mismatch integer := 0;
BEGIN
    IF txid IS NULL OR setting IS NULL OR length(setting)>121 OR setting !~
       '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}:([1-9][0-9]{0,18}:)?[0-9a-f]{64}$' THEN
        RETURN NULL;
    END IF;
    pieces := string_to_array(setting,':');
    msg := pieces[1] || ':' || pg_backend_pid() || ':' || txid;
    IF cardinality(pieces)=3 THEN msg := 'company-user:' || msg || ':' || pieces[2]; END IF;
    SELECT secret INTO STRICT secret_key FROM hrms_security.signing_key WHERE singleton;
    expected := hrms_security.hmac(convert_to(msg,'UTF8'),secret_key,'sha256');
    supplied := decode(pieces[cardinality(pieces)],'hex');
    FOR position IN 0..31 LOOP
        mismatch := mismatch | (get_byte(expected,position) # get_byte(supplied,position));
    END LOOP;
    RETURN CASE WHEN mismatch=0 THEN pieces[1:cardinality(pieces)-1] ELSE NULL END;
END;
$_$;


ALTER FUNCTION hrms_security.verified_access_claim() OWNER TO hrms_isolation_owner;

--
-- Name: visible_employees(); Type: FUNCTION; Schema: hrms_security; Owner: hrms_isolation_auth_lookup
--

CREATE FUNCTION hrms_security.visible_employees() RETURNS SETOF bigint
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO 'pg_catalog'
    AS $$
    SELECT e.id FROM hrms_security.record_access() a JOIN hrms_core.employee e ON e.tenant_id=hrms_security.current_tenant()
    WHERE e.id=a.employee_id OR (a.mode='department' AND e.department_id=a.department_id)
       OR (a.mode='direct-reports' AND e.reports_to_id=a.employee_id)
         OR (a.mode='branch' AND e.branch_id=hrms_security.actor_branch())
$$;


ALTER FUNCTION hrms_security.visible_employees() OWNER TO hrms_isolation_auth_lookup;

--
-- Name: workspace_lock_session(uuid, uuid); Type: FUNCTION; Schema: hrms_security; Owner: hrms_isolation_owner
--

CREATE FUNCTION hrms_security.workspace_lock_session(owner_session uuid, owner_id uuid) RETURNS boolean
    LANGUAGE sql SECURITY DEFINER
    SET search_path TO 'pg_catalog'
    AS $$
    SELECT EXISTS (
        SELECT FROM hrms_core.platform_sessions s JOIN hrms_core.platform_users u ON u.id = s.user_id
         WHERE s.id = owner_session AND s.user_id = owner_id AND u.active AND s.expires_at > clock_timestamp()
         FOR UPDATE OF s
    )
$$;


ALTER FUNCTION hrms_security.workspace_lock_session(owner_session uuid, owner_id uuid) OWNER TO hrms_isolation_owner;

SET default_tablespace = '';

SET default_table_access_method = heap;

--
-- Name: original_records; Type: TABLE; Schema: hrms_archive; Owner: postgres
--

CREATE TABLE hrms_archive.original_records (
    table_name text CONSTRAINT original_rows_table_name_not_null NOT NULL,
    payload jsonb CONSTRAINT original_rows_payload_not_null NOT NULL,
    record_id bigint NOT NULL,
    CONSTRAINT original_records_payload_is_object CHECK ((jsonb_typeof(payload) = 'object'::text)),
    CONSTRAINT original_records_table_name_not_blank CHECK ((btrim(table_name) <> ''::text))
);


ALTER TABLE hrms_archive.original_records OWNER TO postgres;

--
-- Name: TABLE original_records; Type: COMMENT; Schema: hrms_archive; Owner: postgres
--

COMMENT ON TABLE hrms_archive.original_records IS 'Original record versions preserved during the HRMS database consolidation.';


--
-- Name: COLUMN original_records.table_name; Type: COMMENT; Schema: hrms_archive; Owner: postgres
--

COMMENT ON COLUMN hrms_archive.original_records.table_name IS 'Source table name at the time of consolidation.';


--
-- Name: COLUMN original_records.payload; Type: COMMENT; Schema: hrms_archive; Owner: postgres
--

COMMENT ON COLUMN hrms_archive.original_records.payload IS 'Original record as a JSON object, preserved with its source field names.';


--
-- Name: original_records_record_id_seq; Type: SEQUENCE; Schema: hrms_archive; Owner: postgres
--

ALTER TABLE hrms_archive.original_records ALTER COLUMN record_id ADD GENERATED ALWAYS AS IDENTITY (
    SEQUENCE NAME hrms_archive.original_records_record_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- Name: company_user; Type: TABLE; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE TABLE hrms_core.company_user (
    id bigint CONSTRAINT app_user_id_not_null NOT NULL,
    username character varying(80) CONSTRAINT app_user_username_not_null NOT NULL,
    email character varying(160),
    password_hash character varying(120) CONSTRAINT app_user_password_hash_not_null NOT NULL,
    role_id bigint CONSTRAINT app_user_role_id_not_null NOT NULL,
    employee_id bigint,
    active boolean DEFAULT true CONSTRAINT app_user_active_not_null NOT NULL,
    created_at timestamp without time zone,
    updated_at timestamp without time zone,
    created_by character varying(100),
    updated_by character varying(100),
    tenant_id uuid CONSTRAINT app_user_tenant_id_not_null NOT NULL
);

ALTER TABLE ONLY hrms_core.company_user FORCE ROW LEVEL SECURITY;


ALTER TABLE hrms_core.company_user OWNER TO hrms_isolation_owner;

--
-- Name: app_user_id_seq; Type: SEQUENCE; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE SEQUENCE hrms_core.app_user_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


ALTER SEQUENCE hrms_core.app_user_id_seq OWNER TO hrms_isolation_owner;

--
-- Name: app_user_id_seq; Type: SEQUENCE OWNED BY; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER SEQUENCE hrms_core.app_user_id_seq OWNED BY hrms_core.company_user.id;


--
-- Name: appraisal; Type: TABLE; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE TABLE hrms_core.appraisal (
    id bigint NOT NULL,
    employee_id bigint NOT NULL,
    cycle_id bigint CONSTRAINT appraisal_cycle_id_not_null1 NOT NULL,
    self_rating numeric(3,1),
    manager_rating numeric(3,1),
    final_score numeric(3,1),
    feedback text,
    status character varying(30) NOT NULL,
    created_at timestamp without time zone,
    updated_at timestamp without time zone,
    created_by character varying(100),
    updated_by character varying(100),
    tenant_id uuid NOT NULL
);

ALTER TABLE ONLY hrms_core.appraisal FORCE ROW LEVEL SECURITY;


ALTER TABLE hrms_core.appraisal OWNER TO hrms_isolation_owner;

--
-- Name: appraisal_cycle; Type: TABLE; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE TABLE hrms_core.appraisal_cycle (
    id bigint NOT NULL,
    name character varying(120) NOT NULL,
    start_date date,
    end_date date,
    status character varying(30) NOT NULL,
    created_at timestamp without time zone,
    updated_at timestamp without time zone,
    created_by character varying(100),
    updated_by character varying(100),
    tenant_id uuid NOT NULL
);

ALTER TABLE ONLY hrms_core.appraisal_cycle FORCE ROW LEVEL SECURITY;


ALTER TABLE hrms_core.appraisal_cycle OWNER TO hrms_isolation_owner;

--
-- Name: appraisal_cycle_id_seq; Type: SEQUENCE; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE SEQUENCE hrms_core.appraisal_cycle_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


ALTER SEQUENCE hrms_core.appraisal_cycle_id_seq OWNER TO hrms_isolation_owner;

--
-- Name: appraisal_cycle_id_seq; Type: SEQUENCE OWNED BY; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER SEQUENCE hrms_core.appraisal_cycle_id_seq OWNED BY hrms_core.appraisal_cycle.id;


--
-- Name: appraisal_id_seq; Type: SEQUENCE; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE SEQUENCE hrms_core.appraisal_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


ALTER SEQUENCE hrms_core.appraisal_id_seq OWNER TO hrms_isolation_owner;

--
-- Name: appraisal_id_seq; Type: SEQUENCE OWNED BY; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER SEQUENCE hrms_core.appraisal_id_seq OWNED BY hrms_core.appraisal.id;


--
-- Name: approval_delegation; Type: TABLE; Schema: hrms_core; Owner: postgres
--

CREATE TABLE hrms_core.approval_delegation (
    id bigint NOT NULL,
    tenant_id uuid NOT NULL,
    delegator_id bigint NOT NULL,
    delegate_id bigint NOT NULL,
    module character varying(12) NOT NULL,
    starts_at timestamp with time zone NOT NULL,
    expires_at timestamp with time zone NOT NULL,
    reason character varying(300) NOT NULL,
    revoked_at timestamp with time zone,
    CONSTRAINT approval_delegation_check CHECK ((delegator_id <> delegate_id)),
    CONSTRAINT approval_delegation_check1 CHECK ((expires_at > starts_at)),
    CONSTRAINT approval_delegation_duration_limit CHECK ((expires_at <= (starts_at + '720:00:00'::interval))),
    CONSTRAINT approval_delegation_module_check CHECK (((module)::text = ANY ((ARRAY['leave'::character varying, 'expense'::character varying])::text[]))),
    CONSTRAINT approval_delegation_reason_required CHECK ((btrim((reason)::text) <> ''::text)),
    CONSTRAINT approval_delegation_revocation_order CHECK (((revoked_at IS NULL) OR (revoked_at >= starts_at)))
);

ALTER TABLE ONLY hrms_core.approval_delegation FORCE ROW LEVEL SECURITY;


ALTER TABLE hrms_core.approval_delegation OWNER TO postgres;

--
-- Name: TABLE approval_delegation; Type: COMMENT; Schema: hrms_core; Owner: postgres
--

COMMENT ON TABLE hrms_core.approval_delegation IS 'Temporary delegation of leave or expense approval and rejection within one tenant.';


--
-- Name: approval_delegation_id_seq; Type: SEQUENCE; Schema: hrms_core; Owner: postgres
--

ALTER TABLE hrms_core.approval_delegation ALTER COLUMN id ADD GENERATED ALWAYS AS IDENTITY (
    SEQUENCE NAME hrms_core.approval_delegation_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- Name: approval_reminder; Type: TABLE; Schema: hrms_core; Owner: postgres
--

CREATE TABLE hrms_core.approval_reminder (
    tenant_id uuid NOT NULL,
    user_id bigint NOT NULL,
    due_at timestamp with time zone NOT NULL
);

ALTER TABLE ONLY hrms_core.approval_reminder FORCE ROW LEVEL SECURITY;


ALTER TABLE hrms_core.approval_reminder OWNER TO postgres;

--
-- Name: TABLE approval_reminder; Type: COMMENT; Schema: hrms_core; Owner: postgres
--

COMMENT ON TABLE hrms_core.approval_reminder IS 'One pending in-app approval reminder per account, consumed when delivered.';


--
-- Name: attendance; Type: TABLE; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE TABLE hrms_core.attendance (
    id bigint NOT NULL,
    employee_id bigint NOT NULL,
    attendance_date date NOT NULL,
    status character varying(30) NOT NULL,
    in_time time without time zone,
    out_time time without time zone,
    working_hours numeric(5,2),
    shift_id bigint,
    remarks character varying(500),
    created_at timestamp without time zone,
    updated_at timestamp without time zone,
    created_by character varying(100),
    updated_by character varying(100),
    tenant_id uuid NOT NULL,
    referenced_master_recycled boolean GENERATED ALWAYS AS (false) STORED
);

ALTER TABLE ONLY hrms_core.attendance FORCE ROW LEVEL SECURITY;


ALTER TABLE hrms_core.attendance OWNER TO hrms_isolation_owner;

--
-- Name: attendance_id_seq; Type: SEQUENCE; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE SEQUENCE hrms_core.attendance_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


ALTER SEQUENCE hrms_core.attendance_id_seq OWNER TO hrms_isolation_owner;

--
-- Name: attendance_id_seq; Type: SEQUENCE OWNED BY; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER SEQUENCE hrms_core.attendance_id_seq OWNED BY hrms_core.attendance.id;


--
-- Name: audit_log; Type: TABLE; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE TABLE hrms_core.audit_log (
    id bigint NOT NULL,
    username character varying(80),
    action character varying(30),
    method character varying(10),
    path character varying(300),
    status integer,
    ip character varying(60),
    at timestamp without time zone NOT NULL,
    tenant_id uuid NOT NULL,
    actor_key bigint,
    actor_role text,
    request_id uuid
);

ALTER TABLE ONLY hrms_core.audit_log FORCE ROW LEVEL SECURITY;


ALTER TABLE hrms_core.audit_log OWNER TO hrms_isolation_owner;

--
-- Name: audit_log_id_seq; Type: SEQUENCE; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE SEQUENCE hrms_core.audit_log_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


ALTER SEQUENCE hrms_core.audit_log_id_seq OWNER TO hrms_isolation_owner;

--
-- Name: audit_log_id_seq; Type: SEQUENCE OWNED BY; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER SEQUENCE hrms_core.audit_log_id_seq OWNED BY hrms_core.audit_log.id;


--
-- Name: branch; Type: TABLE; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE TABLE hrms_core.branch (
    id bigint NOT NULL,
    name character varying(120) NOT NULL,
    description character varying(255),
    created_at timestamp without time zone,
    updated_at timestamp without time zone,
    created_by character varying(100),
    updated_by character varying(100),
    tenant_id uuid NOT NULL,
    deleted_at timestamp with time zone,
    deleted_by character varying(100),
    is_recycled boolean GENERATED ALWAYS AS ((deleted_at IS NOT NULL)) STORED,
    CONSTRAINT branch_recycle_metadata_check CHECK (((deleted_at IS NULL) = (deleted_by IS NULL)))
);

ALTER TABLE ONLY hrms_core.branch FORCE ROW LEVEL SECURITY;


ALTER TABLE hrms_core.branch OWNER TO hrms_isolation_owner;

--
-- Name: branch_id_seq; Type: SEQUENCE; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE SEQUENCE hrms_core.branch_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


ALTER SEQUENCE hrms_core.branch_id_seq OWNER TO hrms_isolation_owner;

--
-- Name: branch_id_seq; Type: SEQUENCE OWNED BY; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER SEQUENCE hrms_core.branch_id_seq OWNED BY hrms_core.branch.id;


--
-- Name: company; Type: TABLE; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE TABLE hrms_core.company (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    code character varying(40) NOT NULL,
    name character varying(160) NOT NULL,
    contact_email character varying(254),
    status character varying(16) DEFAULT 'PENDING'::character varying NOT NULL,
    created_at timestamp with time zone DEFAULT CURRENT_TIMESTAMP NOT NULL,
    timezone character varying(80) DEFAULT 'UTC'::character varying NOT NULL,
    currency character varying(3) DEFAULT 'USD'::character varying NOT NULL,
    CONSTRAINT company_code_uppercase_check CHECK (((code)::text = upper((code)::text))),
    CONSTRAINT company_reserved_id_check CHECK ((id <> '00000000-0000-0000-0000-000000000000'::uuid)),
    CONSTRAINT company_status_check CHECK (((status)::text = ANY (ARRAY[('PENDING'::character varying)::text, ('ACTIVE'::character varying)::text, ('SUSPENDED'::character varying)::text])))
);


ALTER TABLE hrms_core.company OWNER TO hrms_isolation_owner;

--
-- Name: company_access_change; Type: TABLE; Schema: hrms_core; Owner: postgres
--

CREATE TABLE hrms_core.company_access_change (
    id bigint NOT NULL,
    tenant_id uuid NOT NULL,
    user_id bigint NOT NULL,
    username character varying(100) NOT NULL,
    permission character varying(80) NOT NULL,
    effect character varying(8) NOT NULL,
    status character varying(8) NOT NULL,
    reason character varying(300) NOT NULL,
    expires_at timestamp with time zone,
    requester_id bigint NOT NULL,
    requester_name character varying(100) NOT NULL,
    requested_at timestamp with time zone DEFAULT CURRENT_TIMESTAMP NOT NULL,
    reviewer_id bigint,
    reviewed_at timestamp with time zone,
    CONSTRAINT company_access_change_check CHECK (((reviewer_id IS NULL) OR (reviewer_id <> requester_id))),
    CONSTRAINT company_access_change_check1 CHECK ((((effect)::text <> 'INHERIT'::text) OR (expires_at IS NULL))),
    CONSTRAINT company_access_change_check2 CHECK ((((status)::text = 'PENDING'::text) = (reviewed_at IS NULL))),
    CONSTRAINT company_access_change_effect_check CHECK (((effect)::text = ANY ((ARRAY['ALLOW'::character varying, 'DENY'::character varying, 'INHERIT'::character varying])::text[]))),
    CONSTRAINT company_access_change_reason_check CHECK ((length(btrim((reason)::text)) > 0)),
    CONSTRAINT company_access_change_status_check CHECK (((status)::text = ANY ((ARRAY['PENDING'::character varying, 'APPLIED'::character varying, 'REJECTED'::character varying])::text[])))
);

ALTER TABLE ONLY hrms_core.company_access_change FORCE ROW LEVEL SECURITY;


ALTER TABLE hrms_core.company_access_change OWNER TO postgres;

--
-- Name: company_access_change_id_seq; Type: SEQUENCE; Schema: hrms_core; Owner: postgres
--

ALTER TABLE hrms_core.company_access_change ALTER COLUMN id ADD GENERATED ALWAYS AS IDENTITY (
    SEQUENCE NAME hrms_core.company_access_change_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- Name: company_admin_invitation; Type: TABLE; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE TABLE hrms_core.company_admin_invitation (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    tenant_id uuid NOT NULL,
    email character varying(80) NOT NULL,
    secret_hash character(64) NOT NULL,
    created_at timestamp with time zone DEFAULT CURRENT_TIMESTAMP NOT NULL,
    expires_at timestamp with time zone NOT NULL,
    accepted_at timestamp with time zone,
    revoked_at timestamp with time zone,
    delivery_status character varying(12) DEFAULT 'PENDING'::character varying NOT NULL,
    CONSTRAINT company_admin_invitation_delivery_check CHECK (((delivery_status)::text = ANY (ARRAY[('PENDING'::character varying)::text, ('SENT'::character varying)::text, ('FAILED'::character varying)::text])))
);

ALTER TABLE ONLY hrms_core.company_admin_invitation FORCE ROW LEVEL SECURITY;


ALTER TABLE hrms_core.company_admin_invitation OWNER TO hrms_isolation_owner;

--
-- Name: company_role_access_request; Type: TABLE; Schema: hrms_core; Owner: postgres
--

CREATE TABLE hrms_core.company_role_access_request (
    id bigint NOT NULL,
    tenant_id uuid NOT NULL,
    role_id bigint,
    target_user_id bigint,
    previous_role_id bigint,
    role_name character varying(100) NOT NULL,
    previous jsonb,
    proposed jsonb NOT NULL,
    status character varying(8) DEFAULT 'PENDING'::character varying NOT NULL,
    reason character varying(300) NOT NULL,
    requester_id bigint NOT NULL,
    requester_name character varying(100) NOT NULL,
    requested_at timestamp with time zone DEFAULT CURRENT_TIMESTAMP NOT NULL,
    reviewer_id bigint,
    reviewed_at timestamp with time zone,
    CONSTRAINT company_role_access_request_check CHECK (((reviewer_id IS NULL) OR (reviewer_id <> requester_id))),
    CONSTRAINT company_role_access_request_check1 CHECK ((((status)::text = 'PENDING'::text) = (reviewed_at IS NULL))),
    CONSTRAINT company_role_access_request_reason_check CHECK ((length(btrim((reason)::text)) > 0)),
    CONSTRAINT company_role_access_request_status_check CHECK (((status)::text = ANY ((ARRAY['PENDING'::character varying, 'APPLIED'::character varying, 'REJECTED'::character varying])::text[])))
);

ALTER TABLE ONLY hrms_core.company_role_access_request FORCE ROW LEVEL SECURITY;


ALTER TABLE hrms_core.company_role_access_request OWNER TO postgres;

--
-- Name: company_role_access_request_id_seq; Type: SEQUENCE; Schema: hrms_core; Owner: postgres
--

ALTER TABLE hrms_core.company_role_access_request ALTER COLUMN id ADD GENERATED ALWAYS AS IDENTITY (
    SEQUENCE NAME hrms_core.company_role_access_request_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- Name: company_session; Type: TABLE; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE TABLE hrms_core.company_session (
    id uuid NOT NULL,
    tenant_id uuid NOT NULL,
    user_id bigint NOT NULL,
    expires_at timestamp with time zone NOT NULL
);

ALTER TABLE ONLY hrms_core.company_session FORCE ROW LEVEL SECURITY;


ALTER TABLE hrms_core.company_session OWNER TO hrms_isolation_owner;

--
-- Name: department; Type: TABLE; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE TABLE hrms_core.department (
    id bigint NOT NULL,
    name character varying(120) NOT NULL,
    description character varying(255),
    created_at timestamp without time zone,
    updated_at timestamp without time zone,
    created_by character varying(100),
    updated_by character varying(100),
    tenant_id uuid NOT NULL,
    deleted_at timestamp with time zone,
    deleted_by character varying(100),
    is_recycled boolean GENERATED ALWAYS AS ((deleted_at IS NOT NULL)) STORED,
    CONSTRAINT department_recycle_metadata_check CHECK (((deleted_at IS NULL) = (deleted_by IS NULL)))
);

ALTER TABLE ONLY hrms_core.department FORCE ROW LEVEL SECURITY;


ALTER TABLE hrms_core.department OWNER TO hrms_isolation_owner;

--
-- Name: department_id_seq; Type: SEQUENCE; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE SEQUENCE hrms_core.department_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


ALTER SEQUENCE hrms_core.department_id_seq OWNER TO hrms_isolation_owner;

--
-- Name: department_id_seq; Type: SEQUENCE OWNED BY; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER SEQUENCE hrms_core.department_id_seq OWNED BY hrms_core.department.id;


--
-- Name: designation; Type: TABLE; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE TABLE hrms_core.designation (
    id bigint NOT NULL,
    name character varying(120) NOT NULL,
    description character varying(255),
    created_at timestamp without time zone,
    updated_at timestamp without time zone,
    created_by character varying(100),
    updated_by character varying(100),
    tenant_id uuid NOT NULL,
    deleted_at timestamp with time zone,
    deleted_by character varying(100),
    is_recycled boolean GENERATED ALWAYS AS ((deleted_at IS NOT NULL)) STORED,
    CONSTRAINT designation_recycle_metadata_check CHECK (((deleted_at IS NULL) = (deleted_by IS NULL)))
);

ALTER TABLE ONLY hrms_core.designation FORCE ROW LEVEL SECURITY;


ALTER TABLE hrms_core.designation OWNER TO hrms_isolation_owner;

--
-- Name: designation_id_seq; Type: SEQUENCE; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE SEQUENCE hrms_core.designation_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


ALTER SEQUENCE hrms_core.designation_id_seq OWNER TO hrms_isolation_owner;

--
-- Name: designation_id_seq; Type: SEQUENCE OWNED BY; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER SEQUENCE hrms_core.designation_id_seq OWNED BY hrms_core.designation.id;


--
-- Name: employee; Type: TABLE; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE TABLE hrms_core.employee (
    id bigint NOT NULL,
    employee_code character varying(30) NOT NULL,
    first_name character varying(100) NOT NULL,
    last_name character varying(100),
    email character varying(160),
    phone character varying(40),
    gender character varying(30),
    date_of_birth date,
    date_of_joining date NOT NULL,
    relieving_date date,
    status character varying(30) NOT NULL,
    employment_type character varying(30),
    department_id bigint,
    designation_id bigint,
    branch_id bigint,
    reports_to_id bigint,
    holiday_list_id bigint,
    address character varying(500),
    bank_name character varying(120),
    bank_account_no character varying(60),
    created_at timestamp without time zone,
    updated_at timestamp without time zone,
    created_by character varying(100),
    updated_by character varying(100),
    tenant_id uuid NOT NULL,
    referenced_master_recycled boolean GENERATED ALWAYS AS (false) STORED
);

ALTER TABLE ONLY hrms_core.employee FORCE ROW LEVEL SECURITY;


ALTER TABLE hrms_core.employee OWNER TO hrms_isolation_owner;

--
-- Name: employee_advance; Type: TABLE; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE TABLE hrms_core.employee_advance (
    id bigint NOT NULL,
    employee_id bigint NOT NULL,
    advance_date date NOT NULL,
    amount numeric(14,2) NOT NULL,
    purpose character varying(500),
    status character varying(30) NOT NULL,
    created_at timestamp without time zone,
    updated_at timestamp without time zone,
    created_by character varying(100),
    updated_by character varying(100),
    tenant_id uuid NOT NULL
);

ALTER TABLE ONLY hrms_core.employee_advance FORCE ROW LEVEL SECURITY;


ALTER TABLE hrms_core.employee_advance OWNER TO hrms_isolation_owner;

--
-- Name: employee_advance_id_seq; Type: SEQUENCE; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE SEQUENCE hrms_core.employee_advance_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


ALTER SEQUENCE hrms_core.employee_advance_id_seq OWNER TO hrms_isolation_owner;

--
-- Name: employee_advance_id_seq; Type: SEQUENCE OWNED BY; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER SEQUENCE hrms_core.employee_advance_id_seq OWNED BY hrms_core.employee_advance.id;


--
-- Name: employee_id_seq; Type: SEQUENCE; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE SEQUENCE hrms_core.employee_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


ALTER SEQUENCE hrms_core.employee_id_seq OWNER TO hrms_isolation_owner;

--
-- Name: employee_id_seq; Type: SEQUENCE OWNED BY; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER SEQUENCE hrms_core.employee_id_seq OWNED BY hrms_core.employee.id;


--
-- Name: employee_lifecycle; Type: TABLE; Schema: hrms_core; Owner: postgres
--

CREATE TABLE hrms_core.employee_lifecycle (
    id bigint NOT NULL,
    tenant_id uuid NOT NULL,
    employee_id bigint NOT NULL,
    kind character varying(12) NOT NULL,
    effective_date date NOT NULL,
    created_at timestamp with time zone DEFAULT CURRENT_TIMESTAMP NOT NULL,
    created_by character varying(100) NOT NULL,
    completed_at timestamp with time zone,
    completed_by character varying(100),
    CONSTRAINT employee_lifecycle_completion_consistent CHECK ((((completed_at IS NULL) AND (completed_by IS NULL)) OR ((completed_at IS NOT NULL) AND (completed_by IS NOT NULL) AND (btrim((completed_by)::text) <> ''::text)))),
    CONSTRAINT employee_lifecycle_completion_order CHECK (((completed_at IS NULL) OR (completed_at >= created_at))),
    CONSTRAINT employee_lifecycle_creator_required CHECK ((btrim((created_by)::text) <> ''::text)),
    CONSTRAINT employee_lifecycle_kind_check CHECK (((kind)::text = ANY ((ARRAY['ONBOARDING'::character varying, 'OFFBOARDING'::character varying])::text[])))
);

ALTER TABLE ONLY hrms_core.employee_lifecycle FORCE ROW LEVEL SECURITY;


ALTER TABLE hrms_core.employee_lifecycle OWNER TO postgres;

--
-- Name: TABLE employee_lifecycle; Type: COMMENT; Schema: hrms_core; Owner: postgres
--

COMMENT ON TABLE hrms_core.employee_lifecycle IS 'Tenant-scoped employee onboarding and offboarding checklist headers.';


--
-- Name: employee_lifecycle_id_seq; Type: SEQUENCE; Schema: hrms_core; Owner: postgres
--

ALTER TABLE hrms_core.employee_lifecycle ALTER COLUMN id ADD GENERATED ALWAYS AS IDENTITY (
    SEQUENCE NAME hrms_core.employee_lifecycle_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- Name: employee_lifecycle_task; Type: TABLE; Schema: hrms_core; Owner: postgres
--

CREATE TABLE hrms_core.employee_lifecycle_task (
    id bigint NOT NULL,
    tenant_id uuid NOT NULL,
    lifecycle_id bigint NOT NULL,
    category character varying(12) NOT NULL,
    title character varying(160) NOT NULL,
    note character varying(300),
    completed_at timestamp with time zone,
    completed_by character varying(100),
    CONSTRAINT employee_lifecycle_task_category_check CHECK (((category)::text = ANY ((ARRAY['DOCUMENT'::character varying, 'ASSET'::character varying, 'ACCESS'::character varying, 'CLEARANCE'::character varying, 'OTHER'::character varying])::text[]))),
    CONSTRAINT employee_lifecycle_task_completion_consistent CHECK ((((completed_at IS NULL) AND (completed_by IS NULL)) OR ((completed_at IS NOT NULL) AND (completed_by IS NOT NULL) AND (btrim((completed_by)::text) <> ''::text)))),
    CONSTRAINT employee_lifecycle_task_title_required CHECK ((btrim((title)::text) <> ''::text))
);

ALTER TABLE ONLY hrms_core.employee_lifecycle_task FORCE ROW LEVEL SECURITY;


ALTER TABLE hrms_core.employee_lifecycle_task OWNER TO postgres;

--
-- Name: TABLE employee_lifecycle_task; Type: COMMENT; Schema: hrms_core; Owner: postgres
--

COMMENT ON TABLE hrms_core.employee_lifecycle_task IS 'Document, asset, access, and clearance tasks for employee lifecycle checklists.';


--
-- Name: employee_lifecycle_task_id_seq; Type: SEQUENCE; Schema: hrms_core; Owner: postgres
--

ALTER TABLE hrms_core.employee_lifecycle_task ALTER COLUMN id ADD GENERATED ALWAYS AS IDENTITY (
    SEQUENCE NAME hrms_core.employee_lifecycle_task_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- Name: expense_claim; Type: TABLE; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE TABLE hrms_core.expense_claim (
    id bigint NOT NULL,
    employee_id bigint NOT NULL,
    claim_date date NOT NULL,
    status character varying(30) NOT NULL,
    total_amount numeric(14,2),
    remarks character varying(500),
    decided_by character varying(100),
    decided_at timestamp without time zone,
    created_at timestamp without time zone,
    updated_at timestamp without time zone,
    created_by character varying(100),
    updated_by character varying(100),
    tenant_id uuid NOT NULL
);

ALTER TABLE ONLY hrms_core.expense_claim FORCE ROW LEVEL SECURITY;


ALTER TABLE hrms_core.expense_claim OWNER TO hrms_isolation_owner;

--
-- Name: expense_claim_id_seq; Type: SEQUENCE; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE SEQUENCE hrms_core.expense_claim_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


ALTER SEQUENCE hrms_core.expense_claim_id_seq OWNER TO hrms_isolation_owner;

--
-- Name: expense_claim_id_seq; Type: SEQUENCE OWNED BY; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER SEQUENCE hrms_core.expense_claim_id_seq OWNED BY hrms_core.expense_claim.id;


--
-- Name: expense_claim_line; Type: TABLE; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE TABLE hrms_core.expense_claim_line (
    id bigint NOT NULL,
    claim_id bigint,
    expense_type_id bigint,
    expense_date date,
    description character varying(500),
    amount numeric(14,2) NOT NULL,
    tenant_id uuid NOT NULL,
    referenced_master_recycled boolean GENERATED ALWAYS AS (false) STORED
);

ALTER TABLE ONLY hrms_core.expense_claim_line FORCE ROW LEVEL SECURITY;


ALTER TABLE hrms_core.expense_claim_line OWNER TO hrms_isolation_owner;

--
-- Name: expense_claim_line_id_seq; Type: SEQUENCE; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE SEQUENCE hrms_core.expense_claim_line_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


ALTER SEQUENCE hrms_core.expense_claim_line_id_seq OWNER TO hrms_isolation_owner;

--
-- Name: expense_claim_line_id_seq; Type: SEQUENCE OWNED BY; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER SEQUENCE hrms_core.expense_claim_line_id_seq OWNED BY hrms_core.expense_claim_line.id;


--
-- Name: expense_type; Type: TABLE; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE TABLE hrms_core.expense_type (
    id bigint NOT NULL,
    name character varying(120) NOT NULL,
    description character varying(255),
    created_at timestamp without time zone,
    updated_at timestamp without time zone,
    created_by character varying(100),
    updated_by character varying(100),
    tenant_id uuid NOT NULL,
    deleted_at timestamp with time zone,
    deleted_by character varying(100),
    is_recycled boolean GENERATED ALWAYS AS ((deleted_at IS NOT NULL)) STORED,
    CONSTRAINT expense_type_recycle_metadata_check CHECK (((deleted_at IS NULL) = (deleted_by IS NULL)))
);

ALTER TABLE ONLY hrms_core.expense_type FORCE ROW LEVEL SECURITY;


ALTER TABLE hrms_core.expense_type OWNER TO hrms_isolation_owner;

--
-- Name: expense_type_id_seq; Type: SEQUENCE; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE SEQUENCE hrms_core.expense_type_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


ALTER SEQUENCE hrms_core.expense_type_id_seq OWNER TO hrms_isolation_owner;

--
-- Name: expense_type_id_seq; Type: SEQUENCE OWNED BY; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER SEQUENCE hrms_core.expense_type_id_seq OWNED BY hrms_core.expense_type.id;


--
-- Name: flyway_schema_history; Type: TABLE; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE TABLE hrms_core.flyway_schema_history (
    installed_rank integer NOT NULL,
    version character varying(50),
    description character varying(200) NOT NULL,
    type character varying(20) NOT NULL,
    script character varying(1000) NOT NULL,
    checksum integer,
    installed_by character varying(100) NOT NULL,
    installed_on timestamp without time zone DEFAULT now() NOT NULL,
    execution_time integer NOT NULL,
    success boolean NOT NULL
);


ALTER TABLE hrms_core.flyway_schema_history OWNER TO hrms_isolation_owner;

--
-- Name: goal; Type: TABLE; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE TABLE hrms_core.goal (
    id bigint NOT NULL,
    employee_id bigint NOT NULL,
    cycle_id bigint,
    title character varying(200) NOT NULL,
    description text,
    weightage numeric(5,2),
    progress integer,
    status character varying(30) NOT NULL,
    created_at timestamp without time zone,
    updated_at timestamp without time zone,
    created_by character varying(100),
    updated_by character varying(100),
    tenant_id uuid NOT NULL
);

ALTER TABLE ONLY hrms_core.goal FORCE ROW LEVEL SECURITY;


ALTER TABLE hrms_core.goal OWNER TO hrms_isolation_owner;

--
-- Name: goal_id_seq; Type: SEQUENCE; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE SEQUENCE hrms_core.goal_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


ALTER SEQUENCE hrms_core.goal_id_seq OWNER TO hrms_isolation_owner;

--
-- Name: goal_id_seq; Type: SEQUENCE OWNED BY; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER SEQUENCE hrms_core.goal_id_seq OWNED BY hrms_core.goal.id;


--
-- Name: holiday; Type: TABLE; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE TABLE hrms_core.holiday (
    id bigint NOT NULL,
    holiday_list_id bigint,
    holiday_date date NOT NULL,
    description character varying(255),
    tenant_id uuid NOT NULL
);

ALTER TABLE ONLY hrms_core.holiday FORCE ROW LEVEL SECURITY;


ALTER TABLE hrms_core.holiday OWNER TO hrms_isolation_owner;

--
-- Name: holiday_id_seq; Type: SEQUENCE; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE SEQUENCE hrms_core.holiday_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


ALTER SEQUENCE hrms_core.holiday_id_seq OWNER TO hrms_isolation_owner;

--
-- Name: holiday_id_seq; Type: SEQUENCE OWNED BY; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER SEQUENCE hrms_core.holiday_id_seq OWNED BY hrms_core.holiday.id;


--
-- Name: holiday_list; Type: TABLE; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE TABLE hrms_core.holiday_list (
    id bigint NOT NULL,
    name character varying(120) NOT NULL,
    from_date date NOT NULL,
    to_date date NOT NULL,
    weekly_offs character varying(100),
    default_list boolean DEFAULT false NOT NULL,
    created_at timestamp without time zone,
    updated_at timestamp without time zone,
    created_by character varying(100),
    updated_by character varying(100),
    tenant_id uuid NOT NULL
);

ALTER TABLE ONLY hrms_core.holiday_list FORCE ROW LEVEL SECURITY;


ALTER TABLE hrms_core.holiday_list OWNER TO hrms_isolation_owner;

--
-- Name: holiday_list_id_seq; Type: SEQUENCE; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE SEQUENCE hrms_core.holiday_list_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


ALTER SEQUENCE hrms_core.holiday_list_id_seq OWNER TO hrms_isolation_owner;

--
-- Name: holiday_list_id_seq; Type: SEQUENCE OWNED BY; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER SEQUENCE hrms_core.holiday_list_id_seq OWNED BY hrms_core.holiday_list.id;


--
-- Name: interview; Type: TABLE; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE TABLE hrms_core.interview (
    id bigint NOT NULL,
    applicant_id bigint NOT NULL,
    scheduled_at timestamp without time zone,
    interviewer_id bigint,
    mode character varying(30),
    status character varying(30) NOT NULL,
    feedback text,
    rating integer,
    created_at timestamp without time zone,
    updated_at timestamp without time zone,
    created_by character varying(100),
    updated_by character varying(100),
    tenant_id uuid NOT NULL
);

ALTER TABLE ONLY hrms_core.interview FORCE ROW LEVEL SECURITY;


ALTER TABLE hrms_core.interview OWNER TO hrms_isolation_owner;

--
-- Name: interview_id_seq; Type: SEQUENCE; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE SEQUENCE hrms_core.interview_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


ALTER SEQUENCE hrms_core.interview_id_seq OWNER TO hrms_isolation_owner;

--
-- Name: interview_id_seq; Type: SEQUENCE OWNED BY; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER SEQUENCE hrms_core.interview_id_seq OWNED BY hrms_core.interview.id;


--
-- Name: job_applicant; Type: TABLE; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE TABLE hrms_core.job_applicant (
    id bigint NOT NULL,
    job_opening_id bigint,
    name character varying(200) NOT NULL,
    email character varying(160),
    phone character varying(40),
    source character varying(100),
    resume_url character varying(500),
    status character varying(30) NOT NULL,
    rating integer,
    applied_on date,
    offered_ctc numeric(14,2),
    notes text,
    created_at timestamp without time zone,
    updated_at timestamp without time zone,
    created_by character varying(100),
    updated_by character varying(100),
    tenant_id uuid NOT NULL
);

ALTER TABLE ONLY hrms_core.job_applicant FORCE ROW LEVEL SECURITY;


ALTER TABLE hrms_core.job_applicant OWNER TO hrms_isolation_owner;

--
-- Name: job_applicant_id_seq; Type: SEQUENCE; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE SEQUENCE hrms_core.job_applicant_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


ALTER SEQUENCE hrms_core.job_applicant_id_seq OWNER TO hrms_isolation_owner;

--
-- Name: job_applicant_id_seq; Type: SEQUENCE OWNED BY; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER SEQUENCE hrms_core.job_applicant_id_seq OWNED BY hrms_core.job_applicant.id;


--
-- Name: job_opening; Type: TABLE; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE TABLE hrms_core.job_opening (
    id bigint NOT NULL,
    title character varying(200) NOT NULL,
    department_id bigint,
    designation_id bigint,
    vacancies integer,
    description text,
    status character varying(30) NOT NULL,
    posted_on date,
    closes_on date,
    created_at timestamp without time zone,
    updated_at timestamp without time zone,
    created_by character varying(100),
    updated_by character varying(100),
    tenant_id uuid NOT NULL,
    referenced_master_recycled boolean GENERATED ALWAYS AS (false) STORED
);

ALTER TABLE ONLY hrms_core.job_opening FORCE ROW LEVEL SECURITY;


ALTER TABLE hrms_core.job_opening OWNER TO hrms_isolation_owner;

--
-- Name: job_opening_id_seq; Type: SEQUENCE; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE SEQUENCE hrms_core.job_opening_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


ALTER SEQUENCE hrms_core.job_opening_id_seq OWNER TO hrms_isolation_owner;

--
-- Name: job_opening_id_seq; Type: SEQUENCE OWNED BY; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER SEQUENCE hrms_core.job_opening_id_seq OWNED BY hrms_core.job_opening.id;


--
-- Name: leave_allocation; Type: TABLE; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE TABLE hrms_core.leave_allocation (
    id bigint NOT NULL,
    employee_id bigint NOT NULL,
    leave_type_id bigint NOT NULL,
    from_date date NOT NULL,
    to_date date NOT NULL,
    days numeric(6,1) NOT NULL,
    created_at timestamp without time zone,
    updated_at timestamp without time zone,
    created_by character varying(100),
    updated_by character varying(100),
    tenant_id uuid NOT NULL,
    referenced_master_recycled boolean GENERATED ALWAYS AS (false) STORED
);

ALTER TABLE ONLY hrms_core.leave_allocation FORCE ROW LEVEL SECURITY;


ALTER TABLE hrms_core.leave_allocation OWNER TO hrms_isolation_owner;

--
-- Name: leave_allocation_id_seq; Type: SEQUENCE; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE SEQUENCE hrms_core.leave_allocation_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


ALTER SEQUENCE hrms_core.leave_allocation_id_seq OWNER TO hrms_isolation_owner;

--
-- Name: leave_allocation_id_seq; Type: SEQUENCE OWNED BY; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER SEQUENCE hrms_core.leave_allocation_id_seq OWNED BY hrms_core.leave_allocation.id;


--
-- Name: leave_application; Type: TABLE; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE TABLE hrms_core.leave_application (
    id bigint NOT NULL,
    employee_id bigint NOT NULL,
    leave_type_id bigint NOT NULL,
    from_date date NOT NULL,
    to_date date NOT NULL,
    half_day boolean DEFAULT false NOT NULL,
    total_days numeric(6,1) NOT NULL,
    reason text,
    status character varying(30) NOT NULL,
    decided_by character varying(100),
    decided_at timestamp without time zone,
    remarks character varying(500),
    created_at timestamp without time zone,
    updated_at timestamp without time zone,
    created_by character varying(100),
    updated_by character varying(100),
    tenant_id uuid NOT NULL,
    referenced_master_recycled boolean GENERATED ALWAYS AS (false) STORED
);

ALTER TABLE ONLY hrms_core.leave_application FORCE ROW LEVEL SECURITY;


ALTER TABLE hrms_core.leave_application OWNER TO hrms_isolation_owner;

--
-- Name: leave_application_id_seq; Type: SEQUENCE; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE SEQUENCE hrms_core.leave_application_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


ALTER SEQUENCE hrms_core.leave_application_id_seq OWNER TO hrms_isolation_owner;

--
-- Name: leave_application_id_seq; Type: SEQUENCE OWNED BY; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER SEQUENCE hrms_core.leave_application_id_seq OWNED BY hrms_core.leave_application.id;


--
-- Name: leave_type; Type: TABLE; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE TABLE hrms_core.leave_type (
    id bigint NOT NULL,
    name character varying(120) NOT NULL,
    max_days_per_year numeric(6,1),
    carry_forward boolean DEFAULT false NOT NULL,
    unpaid boolean DEFAULT false NOT NULL,
    allow_negative boolean DEFAULT false NOT NULL,
    created_at timestamp without time zone,
    updated_at timestamp without time zone,
    created_by character varying(100),
    updated_by character varying(100),
    tenant_id uuid NOT NULL,
    deleted_at timestamp with time zone,
    deleted_by character varying(100),
    is_recycled boolean GENERATED ALWAYS AS ((deleted_at IS NOT NULL)) STORED,
    CONSTRAINT leave_type_recycle_metadata_check CHECK (((deleted_at IS NULL) = (deleted_by IS NULL)))
);

ALTER TABLE ONLY hrms_core.leave_type FORCE ROW LEVEL SECURITY;


ALTER TABLE hrms_core.leave_type OWNER TO hrms_isolation_owner;

--
-- Name: leave_type_id_seq; Type: SEQUENCE; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE SEQUENCE hrms_core.leave_type_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


ALTER SEQUENCE hrms_core.leave_type_id_seq OWNER TO hrms_isolation_owner;

--
-- Name: leave_type_id_seq; Type: SEQUENCE OWNED BY; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER SEQUENCE hrms_core.leave_type_id_seq OWNED BY hrms_core.leave_type.id;


--
-- Name: notification; Type: TABLE; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE TABLE hrms_core.notification (
    id bigint NOT NULL,
    user_id bigint NOT NULL,
    title character varying(200) NOT NULL,
    message text,
    is_read boolean DEFAULT false NOT NULL,
    created_at timestamp without time zone NOT NULL,
    tenant_id uuid NOT NULL
);

ALTER TABLE ONLY hrms_core.notification FORCE ROW LEVEL SECURITY;


ALTER TABLE hrms_core.notification OWNER TO hrms_isolation_owner;

--
-- Name: notification_id_seq; Type: SEQUENCE; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE SEQUENCE hrms_core.notification_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


ALTER SEQUENCE hrms_core.notification_id_seq OWNER TO hrms_isolation_owner;

--
-- Name: notification_id_seq; Type: SEQUENCE OWNED BY; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER SEQUENCE hrms_core.notification_id_seq OWNED BY hrms_core.notification.id;


--
-- Name: payroll_run; Type: TABLE; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE TABLE hrms_core.payroll_run (
    id bigint NOT NULL,
    period_year integer NOT NULL,
    period_month integer NOT NULL,
    status character varying(30) NOT NULL,
    slip_count integer,
    total_net numeric(16,2),
    created_at timestamp without time zone,
    updated_at timestamp without time zone,
    created_by character varying(100),
    updated_by character varying(100),
    tenant_id uuid NOT NULL
);

ALTER TABLE ONLY hrms_core.payroll_run FORCE ROW LEVEL SECURITY;


ALTER TABLE hrms_core.payroll_run OWNER TO hrms_isolation_owner;

--
-- Name: payroll_run_id_seq; Type: SEQUENCE; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE SEQUENCE hrms_core.payroll_run_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


ALTER SEQUENCE hrms_core.payroll_run_id_seq OWNER TO hrms_isolation_owner;

--
-- Name: payroll_run_id_seq; Type: SEQUENCE OWNED BY; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER SEQUENCE hrms_core.payroll_run_id_seq OWNED BY hrms_core.payroll_run.id;


--
-- Name: platform_audit_event; Type: TABLE; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE TABLE hrms_core.platform_audit_event (
    id bigint NOT NULL,
    actor character varying(255) NOT NULL,
    tenant_id uuid,
    action character varying(64) NOT NULL,
    occurred_at timestamp with time zone DEFAULT CURRENT_TIMESTAMP NOT NULL,
    actor_id uuid,
    workspace_id uuid,
    previous_tenant_id uuid,
    reason character varying(300),
    request_method character varying(8),
    request_path character varying(500),
    http_status smallint,
    request_id uuid,
    remote_address character varying(60),
    actor_role text,
    CONSTRAINT platform_audit_event_http_status_check CHECK (((http_status >= 100) AND (http_status <= 599)))
);


ALTER TABLE hrms_core.platform_audit_event OWNER TO hrms_isolation_owner;

--
-- Name: platform_audit_event_id_seq; Type: SEQUENCE; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE hrms_core.platform_audit_event ALTER COLUMN id ADD GENERATED ALWAYS AS IDENTITY (
    SEQUENCE NAME hrms_core.platform_audit_event_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- Name: platform_sessions; Type: TABLE; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE TABLE hrms_core.platform_sessions (
    id uuid NOT NULL,
    user_id uuid NOT NULL,
    expires_at timestamp with time zone NOT NULL,
    finance_verified_at timestamp with time zone
);


ALTER TABLE hrms_core.platform_sessions OWNER TO hrms_isolation_owner;

--
-- Name: platform_users; Type: TABLE; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE TABLE hrms_core.platform_users (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    username character varying(80) NOT NULL,
    password_hash character varying(60) NOT NULL,
    active boolean DEFAULT true NOT NULL,
    failures integer DEFAULT 0 NOT NULL,
    locked_until timestamp with time zone,
    created_at timestamp with time zone DEFAULT CURRENT_TIMESTAMP NOT NULL,
    CONSTRAINT platform_users_password_hash_check CHECK (((password_hash)::text ~~ '$2%'::text)),
    CONSTRAINT platform_users_username_check CHECK (((username)::text = lower((username)::text)))
);


ALTER TABLE hrms_core.platform_users OWNER TO hrms_isolation_owner;

--
-- Name: platform_workspace; Type: TABLE; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE TABLE hrms_core.platform_workspace (
    session_id uuid NOT NULL,
    id uuid NOT NULL,
    company_id uuid CONSTRAINT platform_workspace_tenant_id_not_null NOT NULL,
    reason character varying(300) NOT NULL,
    opened_at timestamp with time zone DEFAULT CURRENT_TIMESTAMP NOT NULL,
    CONSTRAINT platform_workspace_reason_check CHECK ((length(btrim((reason)::text)) >= 5))
);


ALTER TABLE hrms_core.platform_workspace OWNER TO hrms_isolation_owner;

--
-- Name: role; Type: TABLE; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE TABLE hrms_core.role (
    id bigint NOT NULL,
    name character varying(60) NOT NULL,
    description character varying(255),
    created_at timestamp without time zone,
    updated_at timestamp without time zone,
    created_by character varying(100),
    updated_by character varying(100),
    tenant_id uuid NOT NULL
);

ALTER TABLE ONLY hrms_core.role FORCE ROW LEVEL SECURITY;


ALTER TABLE hrms_core.role OWNER TO hrms_isolation_owner;

--
-- Name: role_id_seq; Type: SEQUENCE; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE SEQUENCE hrms_core.role_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


ALTER SEQUENCE hrms_core.role_id_seq OWNER TO hrms_isolation_owner;

--
-- Name: role_id_seq; Type: SEQUENCE OWNED BY; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER SEQUENCE hrms_core.role_id_seq OWNED BY hrms_core.role.id;


--
-- Name: role_permission; Type: TABLE; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE TABLE hrms_core.role_permission (
    role_id bigint NOT NULL,
    permission character varying(100) NOT NULL,
    tenant_id uuid NOT NULL
);

ALTER TABLE ONLY hrms_core.role_permission FORCE ROW LEVEL SECURITY;


ALTER TABLE hrms_core.role_permission OWNER TO hrms_isolation_owner;

--
-- Name: salary_assignment; Type: TABLE; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE TABLE hrms_core.salary_assignment (
    id bigint NOT NULL,
    employee_id bigint NOT NULL,
    structure_id bigint NOT NULL,
    base_amount numeric(14,2) NOT NULL,
    from_date date NOT NULL,
    created_at timestamp without time zone,
    updated_at timestamp without time zone,
    created_by character varying(100),
    updated_by character varying(100),
    tenant_id uuid NOT NULL
);

ALTER TABLE ONLY hrms_core.salary_assignment FORCE ROW LEVEL SECURITY;


ALTER TABLE hrms_core.salary_assignment OWNER TO hrms_isolation_owner;

--
-- Name: salary_assignment_id_seq; Type: SEQUENCE; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE SEQUENCE hrms_core.salary_assignment_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


ALTER SEQUENCE hrms_core.salary_assignment_id_seq OWNER TO hrms_isolation_owner;

--
-- Name: salary_assignment_id_seq; Type: SEQUENCE OWNED BY; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER SEQUENCE hrms_core.salary_assignment_id_seq OWNED BY hrms_core.salary_assignment.id;


--
-- Name: salary_component; Type: TABLE; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE TABLE hrms_core.salary_component (
    id bigint NOT NULL,
    name character varying(120) NOT NULL,
    abbr character varying(20),
    type character varying(30) NOT NULL,
    depends_on_payment_days boolean DEFAULT true NOT NULL,
    created_at timestamp without time zone,
    updated_at timestamp without time zone,
    created_by character varying(100),
    updated_by character varying(100),
    tenant_id uuid NOT NULL
);

ALTER TABLE ONLY hrms_core.salary_component FORCE ROW LEVEL SECURITY;


ALTER TABLE hrms_core.salary_component OWNER TO hrms_isolation_owner;

--
-- Name: salary_component_id_seq; Type: SEQUENCE; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE SEQUENCE hrms_core.salary_component_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


ALTER SEQUENCE hrms_core.salary_component_id_seq OWNER TO hrms_isolation_owner;

--
-- Name: salary_component_id_seq; Type: SEQUENCE OWNED BY; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER SEQUENCE hrms_core.salary_component_id_seq OWNED BY hrms_core.salary_component.id;


--
-- Name: salary_slip; Type: TABLE; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE TABLE hrms_core.salary_slip (
    id bigint NOT NULL,
    run_id bigint NOT NULL,
    employee_id bigint NOT NULL,
    period_year integer NOT NULL,
    period_month integer NOT NULL,
    working_days numeric(6,1),
    payment_days numeric(6,1),
    lwp_days numeric(6,1),
    gross_pay numeric(14,2),
    total_deduction numeric(14,2),
    net_pay numeric(14,2),
    status character varying(30) NOT NULL,
    created_at timestamp without time zone,
    updated_at timestamp without time zone,
    created_by character varying(100),
    updated_by character varying(100),
    tenant_id uuid NOT NULL
);

ALTER TABLE ONLY hrms_core.salary_slip FORCE ROW LEVEL SECURITY;


ALTER TABLE hrms_core.salary_slip OWNER TO hrms_isolation_owner;

--
-- Name: salary_slip_id_seq; Type: SEQUENCE; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE SEQUENCE hrms_core.salary_slip_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


ALTER SEQUENCE hrms_core.salary_slip_id_seq OWNER TO hrms_isolation_owner;

--
-- Name: salary_slip_id_seq; Type: SEQUENCE OWNED BY; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER SEQUENCE hrms_core.salary_slip_id_seq OWNED BY hrms_core.salary_slip.id;


--
-- Name: salary_slip_line; Type: TABLE; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE TABLE hrms_core.salary_slip_line (
    id bigint NOT NULL,
    slip_id bigint,
    component_name character varying(120) NOT NULL,
    type character varying(30) NOT NULL,
    amount numeric(14,2) NOT NULL,
    tenant_id uuid NOT NULL
);

ALTER TABLE ONLY hrms_core.salary_slip_line FORCE ROW LEVEL SECURITY;


ALTER TABLE hrms_core.salary_slip_line OWNER TO hrms_isolation_owner;

--
-- Name: salary_slip_line_id_seq; Type: SEQUENCE; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE SEQUENCE hrms_core.salary_slip_line_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


ALTER SEQUENCE hrms_core.salary_slip_line_id_seq OWNER TO hrms_isolation_owner;

--
-- Name: salary_slip_line_id_seq; Type: SEQUENCE OWNED BY; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER SEQUENCE hrms_core.salary_slip_line_id_seq OWNED BY hrms_core.salary_slip_line.id;


--
-- Name: salary_structure; Type: TABLE; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE TABLE hrms_core.salary_structure (
    id bigint NOT NULL,
    name character varying(120) NOT NULL,
    active boolean DEFAULT true NOT NULL,
    created_at timestamp without time zone,
    updated_at timestamp without time zone,
    created_by character varying(100),
    updated_by character varying(100),
    tenant_id uuid NOT NULL
);

ALTER TABLE ONLY hrms_core.salary_structure FORCE ROW LEVEL SECURITY;


ALTER TABLE hrms_core.salary_structure OWNER TO hrms_isolation_owner;

--
-- Name: salary_structure_id_seq; Type: SEQUENCE; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE SEQUENCE hrms_core.salary_structure_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


ALTER SEQUENCE hrms_core.salary_structure_id_seq OWNER TO hrms_isolation_owner;

--
-- Name: salary_structure_id_seq; Type: SEQUENCE OWNED BY; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER SEQUENCE hrms_core.salary_structure_id_seq OWNED BY hrms_core.salary_structure.id;


--
-- Name: salary_structure_line; Type: TABLE; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE TABLE hrms_core.salary_structure_line (
    id bigint NOT NULL,
    structure_id bigint,
    component_id bigint NOT NULL,
    amount_type character varying(30) NOT NULL,
    amount_value numeric(14,2) NOT NULL,
    tenant_id uuid NOT NULL
);

ALTER TABLE ONLY hrms_core.salary_structure_line FORCE ROW LEVEL SECURITY;


ALTER TABLE hrms_core.salary_structure_line OWNER TO hrms_isolation_owner;

--
-- Name: salary_structure_line_id_seq; Type: SEQUENCE; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE SEQUENCE hrms_core.salary_structure_line_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


ALTER SEQUENCE hrms_core.salary_structure_line_id_seq OWNER TO hrms_isolation_owner;

--
-- Name: salary_structure_line_id_seq; Type: SEQUENCE OWNED BY; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER SEQUENCE hrms_core.salary_structure_line_id_seq OWNED BY hrms_core.salary_structure_line.id;


--
-- Name: shift_type; Type: TABLE; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE TABLE hrms_core.shift_type (
    id bigint NOT NULL,
    name character varying(120) NOT NULL,
    start_time time without time zone,
    end_time time without time zone,
    grace_minutes integer,
    created_at timestamp without time zone,
    updated_at timestamp without time zone,
    created_by character varying(100),
    updated_by character varying(100),
    tenant_id uuid NOT NULL,
    deleted_at timestamp with time zone,
    deleted_by character varying(100),
    is_recycled boolean GENERATED ALWAYS AS ((deleted_at IS NOT NULL)) STORED,
    CONSTRAINT shift_type_recycle_metadata_check CHECK (((deleted_at IS NULL) = (deleted_by IS NULL)))
);

ALTER TABLE ONLY hrms_core.shift_type FORCE ROW LEVEL SECURITY;


ALTER TABLE hrms_core.shift_type OWNER TO hrms_isolation_owner;

--
-- Name: shift_type_id_seq; Type: SEQUENCE; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE SEQUENCE hrms_core.shift_type_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


ALTER SEQUENCE hrms_core.shift_type_id_seq OWNER TO hrms_isolation_owner;

--
-- Name: shift_type_id_seq; Type: SEQUENCE OWNED BY; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER SEQUENCE hrms_core.shift_type_id_seq OWNED BY hrms_core.shift_type.id;


--
-- Name: finance_approval; Type: TABLE; Schema: hrms_security; Owner: hrms_isolation_owner
--

CREATE TABLE hrms_security.finance_approval (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    tenant_id uuid NOT NULL,
    maker text NOT NULL,
    method text NOT NULL,
    path text NOT NULL,
    fingerprint character varying(64) NOT NULL,
    reason text NOT NULL,
    status text DEFAULT 'PENDING'::text NOT NULL,
    checker text,
    created_at timestamp with time zone DEFAULT clock_timestamp() NOT NULL,
    expires_at timestamp with time zone DEFAULT (clock_timestamp() + '24:00:00'::interval) NOT NULL,
    CONSTRAINT finance_approval_method_check CHECK ((method = ANY (ARRAY['POST'::text, 'PUT'::text, 'DELETE'::text]))),
    CONSTRAINT finance_approval_reason_check CHECK ((reason = ANY (ARRAY['REGULAR_PROCESSING'::text, 'RECORD_CORRECTION'::text, 'AUTHORIZED_CHANGE'::text]))),
    CONSTRAINT finance_approval_status_check CHECK ((status = ANY (ARRAY['PENDING'::text, 'APPROVED'::text, 'REJECTED'::text, 'EXECUTED'::text]))),
    CONSTRAINT finance_checker_state CHECK (((status = 'PENDING'::text) = (checker IS NULL))),
    CONSTRAINT finance_separate_checker CHECK (((checker IS NULL) OR (checker <> maker)))
);

ALTER TABLE ONLY hrms_security.finance_approval FORCE ROW LEVEL SECURITY;


ALTER TABLE hrms_security.finance_approval OWNER TO hrms_isolation_owner;

--
-- Name: finance_event; Type: TABLE; Schema: hrms_security; Owner: hrms_isolation_owner
--

CREATE TABLE hrms_security.finance_event (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    tenant_id uuid NOT NULL,
    actor text NOT NULL,
    actor_role text NOT NULL,
    session_id uuid NOT NULL,
    workspace text NOT NULL,
    action text NOT NULL,
    related_id uuid,
    path text NOT NULL,
    method text NOT NULL,
    status integer NOT NULL,
    ip text,
    request_id uuid NOT NULL,
    occurred_at timestamp with time zone DEFAULT clock_timestamp() NOT NULL
);

ALTER TABLE ONLY hrms_security.finance_event FORCE ROW LEVEL SECURITY;


ALTER TABLE hrms_security.finance_event OWNER TO hrms_isolation_owner;

--
-- Name: platform_roles; Type: TABLE; Schema: hrms_security; Owner: hrms_isolation_owner
--

CREATE TABLE hrms_security.platform_roles (
    user_id uuid CONSTRAINT platform_role_user_id_not_null NOT NULL,
    role text CONSTRAINT platform_role_role_not_null NOT NULL,
    CONSTRAINT platform_role_role_check CHECK ((role = ANY (ARRAY['GLOBAL_SUPER_ADMIN'::text, 'PLATFORM_ADMINISTRATOR'::text, 'SECURITY_ADMINISTRATOR'::text])))
);


ALTER TABLE hrms_security.platform_roles OWNER TO hrms_isolation_owner;

--
-- Name: signing_key; Type: TABLE; Schema: hrms_security; Owner: hrms_isolation_owner
--

CREATE TABLE hrms_security.signing_key (
    singleton boolean NOT NULL,
    secret bytea NOT NULL,
    CONSTRAINT signing_key_secret_check CHECK ((octet_length(secret) = 32)),
    CONSTRAINT signing_key_singleton_check CHECK (singleton)
);


ALTER TABLE hrms_security.signing_key OWNER TO hrms_isolation_owner;

--
-- Name: appraisal id; Type: DEFAULT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.appraisal ALTER COLUMN id SET DEFAULT nextval('hrms_core.appraisal_id_seq'::regclass);


--
-- Name: appraisal_cycle id; Type: DEFAULT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.appraisal_cycle ALTER COLUMN id SET DEFAULT nextval('hrms_core.appraisal_cycle_id_seq'::regclass);


--
-- Name: attendance id; Type: DEFAULT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.attendance ALTER COLUMN id SET DEFAULT nextval('hrms_core.attendance_id_seq'::regclass);


--
-- Name: audit_log id; Type: DEFAULT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.audit_log ALTER COLUMN id SET DEFAULT nextval('hrms_core.audit_log_id_seq'::regclass);


--
-- Name: branch id; Type: DEFAULT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.branch ALTER COLUMN id SET DEFAULT nextval('hrms_core.branch_id_seq'::regclass);


--
-- Name: company_user id; Type: DEFAULT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.company_user ALTER COLUMN id SET DEFAULT nextval('hrms_core.app_user_id_seq'::regclass);


--
-- Name: department id; Type: DEFAULT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.department ALTER COLUMN id SET DEFAULT nextval('hrms_core.department_id_seq'::regclass);


--
-- Name: designation id; Type: DEFAULT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.designation ALTER COLUMN id SET DEFAULT nextval('hrms_core.designation_id_seq'::regclass);


--
-- Name: employee id; Type: DEFAULT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.employee ALTER COLUMN id SET DEFAULT nextval('hrms_core.employee_id_seq'::regclass);


--
-- Name: employee_advance id; Type: DEFAULT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.employee_advance ALTER COLUMN id SET DEFAULT nextval('hrms_core.employee_advance_id_seq'::regclass);


--
-- Name: expense_claim id; Type: DEFAULT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.expense_claim ALTER COLUMN id SET DEFAULT nextval('hrms_core.expense_claim_id_seq'::regclass);


--
-- Name: expense_claim_line id; Type: DEFAULT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.expense_claim_line ALTER COLUMN id SET DEFAULT nextval('hrms_core.expense_claim_line_id_seq'::regclass);


--
-- Name: expense_type id; Type: DEFAULT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.expense_type ALTER COLUMN id SET DEFAULT nextval('hrms_core.expense_type_id_seq'::regclass);


--
-- Name: goal id; Type: DEFAULT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.goal ALTER COLUMN id SET DEFAULT nextval('hrms_core.goal_id_seq'::regclass);


--
-- Name: holiday id; Type: DEFAULT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.holiday ALTER COLUMN id SET DEFAULT nextval('hrms_core.holiday_id_seq'::regclass);


--
-- Name: holiday_list id; Type: DEFAULT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.holiday_list ALTER COLUMN id SET DEFAULT nextval('hrms_core.holiday_list_id_seq'::regclass);


--
-- Name: interview id; Type: DEFAULT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.interview ALTER COLUMN id SET DEFAULT nextval('hrms_core.interview_id_seq'::regclass);


--
-- Name: job_applicant id; Type: DEFAULT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.job_applicant ALTER COLUMN id SET DEFAULT nextval('hrms_core.job_applicant_id_seq'::regclass);


--
-- Name: job_opening id; Type: DEFAULT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.job_opening ALTER COLUMN id SET DEFAULT nextval('hrms_core.job_opening_id_seq'::regclass);


--
-- Name: leave_allocation id; Type: DEFAULT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.leave_allocation ALTER COLUMN id SET DEFAULT nextval('hrms_core.leave_allocation_id_seq'::regclass);


--
-- Name: leave_application id; Type: DEFAULT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.leave_application ALTER COLUMN id SET DEFAULT nextval('hrms_core.leave_application_id_seq'::regclass);


--
-- Name: leave_type id; Type: DEFAULT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.leave_type ALTER COLUMN id SET DEFAULT nextval('hrms_core.leave_type_id_seq'::regclass);


--
-- Name: notification id; Type: DEFAULT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.notification ALTER COLUMN id SET DEFAULT nextval('hrms_core.notification_id_seq'::regclass);


--
-- Name: payroll_run id; Type: DEFAULT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.payroll_run ALTER COLUMN id SET DEFAULT nextval('hrms_core.payroll_run_id_seq'::regclass);


--
-- Name: role id; Type: DEFAULT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.role ALTER COLUMN id SET DEFAULT nextval('hrms_core.role_id_seq'::regclass);


--
-- Name: salary_assignment id; Type: DEFAULT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.salary_assignment ALTER COLUMN id SET DEFAULT nextval('hrms_core.salary_assignment_id_seq'::regclass);


--
-- Name: salary_component id; Type: DEFAULT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.salary_component ALTER COLUMN id SET DEFAULT nextval('hrms_core.salary_component_id_seq'::regclass);


--
-- Name: salary_slip id; Type: DEFAULT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.salary_slip ALTER COLUMN id SET DEFAULT nextval('hrms_core.salary_slip_id_seq'::regclass);


--
-- Name: salary_slip_line id; Type: DEFAULT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.salary_slip_line ALTER COLUMN id SET DEFAULT nextval('hrms_core.salary_slip_line_id_seq'::regclass);


--
-- Name: salary_structure id; Type: DEFAULT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.salary_structure ALTER COLUMN id SET DEFAULT nextval('hrms_core.salary_structure_id_seq'::regclass);


--
-- Name: salary_structure_line id; Type: DEFAULT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.salary_structure_line ALTER COLUMN id SET DEFAULT nextval('hrms_core.salary_structure_line_id_seq'::regclass);


--
-- Name: shift_type id; Type: DEFAULT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.shift_type ALTER COLUMN id SET DEFAULT nextval('hrms_core.shift_type_id_seq'::regclass);


--
-- Name: original_records original_records_pkey; Type: CONSTRAINT; Schema: hrms_archive; Owner: postgres
--

ALTER TABLE ONLY hrms_archive.original_records
    ADD CONSTRAINT original_records_pkey PRIMARY KEY (record_id);


--
-- Name: company_user app_user_pkey; Type: CONSTRAINT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.company_user
    ADD CONSTRAINT app_user_pkey PRIMARY KEY (id);


--
-- Name: company_user app_user_tenant_id_id_key; Type: CONSTRAINT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.company_user
    ADD CONSTRAINT app_user_tenant_id_id_key UNIQUE (tenant_id, id);


--
-- Name: company_user app_user_tenant_id_username_key; Type: CONSTRAINT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.company_user
    ADD CONSTRAINT app_user_tenant_id_username_key UNIQUE (tenant_id, username);


--
-- Name: appraisal_cycle appraisal_cycle_pkey; Type: CONSTRAINT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.appraisal_cycle
    ADD CONSTRAINT appraisal_cycle_pkey PRIMARY KEY (id);


--
-- Name: appraisal_cycle appraisal_cycle_tenant_id_id_key; Type: CONSTRAINT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.appraisal_cycle
    ADD CONSTRAINT appraisal_cycle_tenant_id_id_key UNIQUE (tenant_id, id);


--
-- Name: appraisal appraisal_pkey; Type: CONSTRAINT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.appraisal
    ADD CONSTRAINT appraisal_pkey PRIMARY KEY (id);


--
-- Name: approval_delegation approval_delegation_pkey; Type: CONSTRAINT; Schema: hrms_core; Owner: postgres
--

ALTER TABLE ONLY hrms_core.approval_delegation
    ADD CONSTRAINT approval_delegation_pkey PRIMARY KEY (id);


--
-- Name: approval_reminder approval_reminder_pkey; Type: CONSTRAINT; Schema: hrms_core; Owner: postgres
--

ALTER TABLE ONLY hrms_core.approval_reminder
    ADD CONSTRAINT approval_reminder_pkey PRIMARY KEY (tenant_id, user_id);


--
-- Name: attendance attendance_employee_id_attendance_date_key; Type: CONSTRAINT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.attendance
    ADD CONSTRAINT attendance_employee_id_attendance_date_key UNIQUE (employee_id, attendance_date);


--
-- Name: attendance attendance_pkey; Type: CONSTRAINT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.attendance
    ADD CONSTRAINT attendance_pkey PRIMARY KEY (id);


--
-- Name: audit_log audit_log_pkey; Type: CONSTRAINT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.audit_log
    ADD CONSTRAINT audit_log_pkey PRIMARY KEY (id);


--
-- Name: branch branch_pkey; Type: CONSTRAINT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.branch
    ADD CONSTRAINT branch_pkey PRIMARY KEY (id);


--
-- Name: branch branch_recycle_reference_key; Type: CONSTRAINT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.branch
    ADD CONSTRAINT branch_recycle_reference_key UNIQUE (tenant_id, id, is_recycled);


--
-- Name: branch branch_tenant_id_id_key; Type: CONSTRAINT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.branch
    ADD CONSTRAINT branch_tenant_id_id_key UNIQUE (tenant_id, id);


--
-- Name: branch branch_tenant_id_name_key; Type: CONSTRAINT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.branch
    ADD CONSTRAINT branch_tenant_id_name_key UNIQUE (tenant_id, name);


--
-- Name: company_access_change company_access_change_pkey; Type: CONSTRAINT; Schema: hrms_core; Owner: postgres
--

ALTER TABLE ONLY hrms_core.company_access_change
    ADD CONSTRAINT company_access_change_pkey PRIMARY KEY (id);


--
-- Name: company_admin_invitation company_admin_invitation_pkey; Type: CONSTRAINT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.company_admin_invitation
    ADD CONSTRAINT company_admin_invitation_pkey PRIMARY KEY (id);


--
-- Name: company_admin_invitation company_admin_invitation_secret_hash_key; Type: CONSTRAINT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.company_admin_invitation
    ADD CONSTRAINT company_admin_invitation_secret_hash_key UNIQUE (secret_hash);


--
-- Name: company company_code_key; Type: CONSTRAINT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.company
    ADD CONSTRAINT company_code_key UNIQUE (code);


--
-- Name: company company_pkey; Type: CONSTRAINT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.company
    ADD CONSTRAINT company_pkey PRIMARY KEY (id);


--
-- Name: company_role_access_request company_role_access_request_pkey; Type: CONSTRAINT; Schema: hrms_core; Owner: postgres
--

ALTER TABLE ONLY hrms_core.company_role_access_request
    ADD CONSTRAINT company_role_access_request_pkey PRIMARY KEY (id);


--
-- Name: company_session company_session_pkey; Type: CONSTRAINT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.company_session
    ADD CONSTRAINT company_session_pkey PRIMARY KEY (id);


--
-- Name: department department_pkey; Type: CONSTRAINT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.department
    ADD CONSTRAINT department_pkey PRIMARY KEY (id);


--
-- Name: department department_recycle_reference_key; Type: CONSTRAINT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.department
    ADD CONSTRAINT department_recycle_reference_key UNIQUE (tenant_id, id, is_recycled);


--
-- Name: department department_tenant_id_id_key; Type: CONSTRAINT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.department
    ADD CONSTRAINT department_tenant_id_id_key UNIQUE (tenant_id, id);


--
-- Name: department department_tenant_id_name_key; Type: CONSTRAINT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.department
    ADD CONSTRAINT department_tenant_id_name_key UNIQUE (tenant_id, name);


--
-- Name: designation designation_pkey; Type: CONSTRAINT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.designation
    ADD CONSTRAINT designation_pkey PRIMARY KEY (id);


--
-- Name: designation designation_recycle_reference_key; Type: CONSTRAINT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.designation
    ADD CONSTRAINT designation_recycle_reference_key UNIQUE (tenant_id, id, is_recycled);


--
-- Name: designation designation_tenant_id_id_key; Type: CONSTRAINT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.designation
    ADD CONSTRAINT designation_tenant_id_id_key UNIQUE (tenant_id, id);


--
-- Name: designation designation_tenant_id_name_key; Type: CONSTRAINT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.designation
    ADD CONSTRAINT designation_tenant_id_name_key UNIQUE (tenant_id, name);


--
-- Name: employee_advance employee_advance_pkey; Type: CONSTRAINT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.employee_advance
    ADD CONSTRAINT employee_advance_pkey PRIMARY KEY (id);


--
-- Name: employee_lifecycle employee_lifecycle_pkey; Type: CONSTRAINT; Schema: hrms_core; Owner: postgres
--

ALTER TABLE ONLY hrms_core.employee_lifecycle
    ADD CONSTRAINT employee_lifecycle_pkey PRIMARY KEY (id);


--
-- Name: employee_lifecycle_task employee_lifecycle_task_pkey; Type: CONSTRAINT; Schema: hrms_core; Owner: postgres
--

ALTER TABLE ONLY hrms_core.employee_lifecycle_task
    ADD CONSTRAINT employee_lifecycle_task_pkey PRIMARY KEY (id);


--
-- Name: employee_lifecycle employee_lifecycle_tenant_id_id_key; Type: CONSTRAINT; Schema: hrms_core; Owner: postgres
--

ALTER TABLE ONLY hrms_core.employee_lifecycle
    ADD CONSTRAINT employee_lifecycle_tenant_id_id_key UNIQUE (tenant_id, id);


--
-- Name: employee employee_pkey; Type: CONSTRAINT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.employee
    ADD CONSTRAINT employee_pkey PRIMARY KEY (id);


--
-- Name: employee employee_tenant_id_employee_code_key; Type: CONSTRAINT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.employee
    ADD CONSTRAINT employee_tenant_id_employee_code_key UNIQUE (tenant_id, employee_code);


--
-- Name: employee employee_tenant_id_id_key; Type: CONSTRAINT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.employee
    ADD CONSTRAINT employee_tenant_id_id_key UNIQUE (tenant_id, id);


--
-- Name: expense_claim_line expense_claim_line_pkey; Type: CONSTRAINT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.expense_claim_line
    ADD CONSTRAINT expense_claim_line_pkey PRIMARY KEY (id);


--
-- Name: expense_claim expense_claim_pkey; Type: CONSTRAINT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.expense_claim
    ADD CONSTRAINT expense_claim_pkey PRIMARY KEY (id);


--
-- Name: expense_claim expense_claim_tenant_id_id_key; Type: CONSTRAINT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.expense_claim
    ADD CONSTRAINT expense_claim_tenant_id_id_key UNIQUE (tenant_id, id);


--
-- Name: expense_type expense_type_pkey; Type: CONSTRAINT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.expense_type
    ADD CONSTRAINT expense_type_pkey PRIMARY KEY (id);


--
-- Name: expense_type expense_type_recycle_reference_key; Type: CONSTRAINT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.expense_type
    ADD CONSTRAINT expense_type_recycle_reference_key UNIQUE (tenant_id, id, is_recycled);


--
-- Name: expense_type expense_type_tenant_id_id_key; Type: CONSTRAINT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.expense_type
    ADD CONSTRAINT expense_type_tenant_id_id_key UNIQUE (tenant_id, id);


--
-- Name: expense_type expense_type_tenant_id_name_key; Type: CONSTRAINT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.expense_type
    ADD CONSTRAINT expense_type_tenant_id_name_key UNIQUE (tenant_id, name);


--
-- Name: flyway_schema_history flyway_schema_history_pk; Type: CONSTRAINT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.flyway_schema_history
    ADD CONSTRAINT flyway_schema_history_pk PRIMARY KEY (installed_rank);


--
-- Name: goal goal_pkey; Type: CONSTRAINT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.goal
    ADD CONSTRAINT goal_pkey PRIMARY KEY (id);


--
-- Name: holiday_list holiday_list_pkey; Type: CONSTRAINT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.holiday_list
    ADD CONSTRAINT holiday_list_pkey PRIMARY KEY (id);


--
-- Name: holiday_list holiday_list_tenant_id_id_key; Type: CONSTRAINT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.holiday_list
    ADD CONSTRAINT holiday_list_tenant_id_id_key UNIQUE (tenant_id, id);


--
-- Name: holiday holiday_pkey; Type: CONSTRAINT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.holiday
    ADD CONSTRAINT holiday_pkey PRIMARY KEY (id);


--
-- Name: interview interview_pkey; Type: CONSTRAINT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.interview
    ADD CONSTRAINT interview_pkey PRIMARY KEY (id);


--
-- Name: job_applicant job_applicant_pkey; Type: CONSTRAINT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.job_applicant
    ADD CONSTRAINT job_applicant_pkey PRIMARY KEY (id);


--
-- Name: job_applicant job_applicant_tenant_id_id_key; Type: CONSTRAINT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.job_applicant
    ADD CONSTRAINT job_applicant_tenant_id_id_key UNIQUE (tenant_id, id);


--
-- Name: job_opening job_opening_pkey; Type: CONSTRAINT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.job_opening
    ADD CONSTRAINT job_opening_pkey PRIMARY KEY (id);


--
-- Name: job_opening job_opening_tenant_id_id_key; Type: CONSTRAINT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.job_opening
    ADD CONSTRAINT job_opening_tenant_id_id_key UNIQUE (tenant_id, id);


--
-- Name: leave_allocation leave_allocation_pkey; Type: CONSTRAINT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.leave_allocation
    ADD CONSTRAINT leave_allocation_pkey PRIMARY KEY (id);


--
-- Name: leave_application leave_application_pkey; Type: CONSTRAINT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.leave_application
    ADD CONSTRAINT leave_application_pkey PRIMARY KEY (id);


--
-- Name: leave_type leave_type_pkey; Type: CONSTRAINT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.leave_type
    ADD CONSTRAINT leave_type_pkey PRIMARY KEY (id);


--
-- Name: leave_type leave_type_recycle_reference_key; Type: CONSTRAINT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.leave_type
    ADD CONSTRAINT leave_type_recycle_reference_key UNIQUE (tenant_id, id, is_recycled);


--
-- Name: leave_type leave_type_tenant_id_id_key; Type: CONSTRAINT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.leave_type
    ADD CONSTRAINT leave_type_tenant_id_id_key UNIQUE (tenant_id, id);


--
-- Name: leave_type leave_type_tenant_id_name_key; Type: CONSTRAINT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.leave_type
    ADD CONSTRAINT leave_type_tenant_id_name_key UNIQUE (tenant_id, name);


--
-- Name: notification notification_pkey; Type: CONSTRAINT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.notification
    ADD CONSTRAINT notification_pkey PRIMARY KEY (id);


--
-- Name: payroll_run payroll_run_pkey; Type: CONSTRAINT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.payroll_run
    ADD CONSTRAINT payroll_run_pkey PRIMARY KEY (id);


--
-- Name: payroll_run payroll_run_tenant_id_id_key; Type: CONSTRAINT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.payroll_run
    ADD CONSTRAINT payroll_run_tenant_id_id_key UNIQUE (tenant_id, id);


--
-- Name: payroll_run payroll_run_tenant_id_period_year_period_month_key; Type: CONSTRAINT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.payroll_run
    ADD CONSTRAINT payroll_run_tenant_id_period_year_period_month_key UNIQUE (tenant_id, period_year, period_month);


--
-- Name: platform_audit_event platform_audit_event_pkey; Type: CONSTRAINT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.platform_audit_event
    ADD CONSTRAINT platform_audit_event_pkey PRIMARY KEY (id);


--
-- Name: platform_sessions platform_sessions_pkey; Type: CONSTRAINT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.platform_sessions
    ADD CONSTRAINT platform_sessions_pkey PRIMARY KEY (id);


--
-- Name: platform_users platform_users_pkey; Type: CONSTRAINT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.platform_users
    ADD CONSTRAINT platform_users_pkey PRIMARY KEY (id);


--
-- Name: platform_users platform_users_username_key; Type: CONSTRAINT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.platform_users
    ADD CONSTRAINT platform_users_username_key UNIQUE (username);


--
-- Name: platform_workspace platform_workspace_id_key; Type: CONSTRAINT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.platform_workspace
    ADD CONSTRAINT platform_workspace_id_key UNIQUE (id);


--
-- Name: platform_workspace platform_workspace_pkey; Type: CONSTRAINT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.platform_workspace
    ADD CONSTRAINT platform_workspace_pkey PRIMARY KEY (session_id);


--
-- Name: role_permission role_permission_pkey; Type: CONSTRAINT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.role_permission
    ADD CONSTRAINT role_permission_pkey PRIMARY KEY (role_id, permission);


--
-- Name: role role_pkey; Type: CONSTRAINT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.role
    ADD CONSTRAINT role_pkey PRIMARY KEY (id);


--
-- Name: role role_tenant_id_id_key; Type: CONSTRAINT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.role
    ADD CONSTRAINT role_tenant_id_id_key UNIQUE (tenant_id, id);


--
-- Name: role role_tenant_id_name_key; Type: CONSTRAINT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.role
    ADD CONSTRAINT role_tenant_id_name_key UNIQUE (tenant_id, name);


--
-- Name: salary_assignment salary_assignment_pkey; Type: CONSTRAINT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.salary_assignment
    ADD CONSTRAINT salary_assignment_pkey PRIMARY KEY (id);


--
-- Name: salary_component salary_component_pkey; Type: CONSTRAINT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.salary_component
    ADD CONSTRAINT salary_component_pkey PRIMARY KEY (id);


--
-- Name: salary_component salary_component_tenant_id_id_key; Type: CONSTRAINT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.salary_component
    ADD CONSTRAINT salary_component_tenant_id_id_key UNIQUE (tenant_id, id);


--
-- Name: salary_component salary_component_tenant_id_name_key; Type: CONSTRAINT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.salary_component
    ADD CONSTRAINT salary_component_tenant_id_name_key UNIQUE (tenant_id, name);


--
-- Name: salary_slip_line salary_slip_line_pkey; Type: CONSTRAINT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.salary_slip_line
    ADD CONSTRAINT salary_slip_line_pkey PRIMARY KEY (id);


--
-- Name: salary_slip salary_slip_pkey; Type: CONSTRAINT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.salary_slip
    ADD CONSTRAINT salary_slip_pkey PRIMARY KEY (id);


--
-- Name: salary_slip salary_slip_tenant_id_id_key; Type: CONSTRAINT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.salary_slip
    ADD CONSTRAINT salary_slip_tenant_id_id_key UNIQUE (tenant_id, id);


--
-- Name: salary_structure_line salary_structure_line_pkey; Type: CONSTRAINT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.salary_structure_line
    ADD CONSTRAINT salary_structure_line_pkey PRIMARY KEY (id);


--
-- Name: salary_structure salary_structure_pkey; Type: CONSTRAINT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.salary_structure
    ADD CONSTRAINT salary_structure_pkey PRIMARY KEY (id);


--
-- Name: salary_structure salary_structure_tenant_id_id_key; Type: CONSTRAINT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.salary_structure
    ADD CONSTRAINT salary_structure_tenant_id_id_key UNIQUE (tenant_id, id);


--
-- Name: salary_structure salary_structure_tenant_id_name_key; Type: CONSTRAINT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.salary_structure
    ADD CONSTRAINT salary_structure_tenant_id_name_key UNIQUE (tenant_id, name);


--
-- Name: shift_type shift_type_pkey; Type: CONSTRAINT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.shift_type
    ADD CONSTRAINT shift_type_pkey PRIMARY KEY (id);


--
-- Name: shift_type shift_type_recycle_reference_key; Type: CONSTRAINT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.shift_type
    ADD CONSTRAINT shift_type_recycle_reference_key UNIQUE (tenant_id, id, is_recycled);


--
-- Name: shift_type shift_type_tenant_id_id_key; Type: CONSTRAINT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.shift_type
    ADD CONSTRAINT shift_type_tenant_id_id_key UNIQUE (tenant_id, id);


--
-- Name: shift_type shift_type_tenant_id_name_key; Type: CONSTRAINT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.shift_type
    ADD CONSTRAINT shift_type_tenant_id_name_key UNIQUE (tenant_id, name);


--
-- Name: finance_approval finance_approval_pkey; Type: CONSTRAINT; Schema: hrms_security; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_security.finance_approval
    ADD CONSTRAINT finance_approval_pkey PRIMARY KEY (id);


--
-- Name: finance_event finance_event_pkey; Type: CONSTRAINT; Schema: hrms_security; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_security.finance_event
    ADD CONSTRAINT finance_event_pkey PRIMARY KEY (id);


--
-- Name: platform_roles platform_role_pkey; Type: CONSTRAINT; Schema: hrms_security; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_security.platform_roles
    ADD CONSTRAINT platform_role_pkey PRIMARY KEY (user_id);


--
-- Name: signing_key signing_key_pkey; Type: CONSTRAINT; Schema: hrms_security; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_security.signing_key
    ADD CONSTRAINT signing_key_pkey PRIMARY KEY (singleton);


--
-- Name: app_user_employee_id_tenant_fkey_idx; Type: INDEX; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE INDEX app_user_employee_id_tenant_fkey_idx ON hrms_core.company_user USING btree (tenant_id, employee_id);


--
-- Name: app_user_role_id_tenant_fkey_idx; Type: INDEX; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE INDEX app_user_role_id_tenant_fkey_idx ON hrms_core.company_user USING btree (tenant_id, role_id);


--
-- Name: appraisal_cycle_id_tenant_fkey_idx; Type: INDEX; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE INDEX appraisal_cycle_id_tenant_fkey_idx ON hrms_core.appraisal USING btree (tenant_id, cycle_id);


--
-- Name: appraisal_employee_id_tenant_fkey_idx; Type: INDEX; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE INDEX appraisal_employee_id_tenant_fkey_idx ON hrms_core.appraisal USING btree (tenant_id, employee_id);


--
-- Name: approval_delegation_recipient_idx; Type: INDEX; Schema: hrms_core; Owner: postgres
--

CREATE INDEX approval_delegation_recipient_idx ON hrms_core.approval_delegation USING btree (tenant_id, delegate_id, expires_at);


--
-- Name: approval_delegation_sender_idx; Type: INDEX; Schema: hrms_core; Owner: postgres
--

CREATE INDEX approval_delegation_sender_idx ON hrms_core.approval_delegation USING btree (tenant_id, delegator_id);


--
-- Name: approval_reminder_due_idx; Type: INDEX; Schema: hrms_core; Owner: postgres
--

CREATE INDEX approval_reminder_due_idx ON hrms_core.approval_reminder USING btree (tenant_id, due_at);


--
-- Name: attendance_shift_id_tenant_fkey_idx; Type: INDEX; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE INDEX attendance_shift_id_tenant_fkey_idx ON hrms_core.attendance USING btree (tenant_id, shift_id);


--
-- Name: attendance_tenant_date_idx; Type: INDEX; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE INDEX attendance_tenant_date_idx ON hrms_core.attendance USING btree (tenant_id, attendance_date DESC);


--
-- Name: attendance_tenant_employee_date_idx; Type: INDEX; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE INDEX attendance_tenant_employee_date_idx ON hrms_core.attendance USING btree (tenant_id, employee_id, attendance_date DESC);


--
-- Name: audit_center_company_time; Type: INDEX; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE INDEX audit_center_company_time ON hrms_core.audit_log USING btree (at DESC, id DESC);


--
-- Name: audit_center_platform_time; Type: INDEX; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE INDEX audit_center_platform_time ON hrms_core.platform_audit_event USING btree (occurred_at DESC, id DESC);


--
-- Name: audit_log_tenant_time_idx; Type: INDEX; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE INDEX audit_log_tenant_time_idx ON hrms_core.audit_log USING btree (tenant_id, at DESC, id DESC);


--
-- Name: branch_recycle_list_idx; Type: INDEX; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE INDEX branch_recycle_list_idx ON hrms_core.branch USING btree (tenant_id, deleted_at DESC, id) WHERE (deleted_at IS NOT NULL);


--
-- Name: company_access_change_pending_queue_idx; Type: INDEX; Schema: hrms_core; Owner: postgres
--

CREATE INDEX company_access_change_pending_queue_idx ON hrms_core.company_access_change USING btree (tenant_id, requested_at, id) WHERE ((status)::text = 'PENDING'::text);


--
-- Name: company_access_effective_idx; Type: INDEX; Schema: hrms_core; Owner: postgres
--

CREATE INDEX company_access_effective_idx ON hrms_core.company_access_change USING btree (tenant_id, user_id, permission, reviewed_at DESC, id DESC) WHERE ((status)::text = 'APPLIED'::text);


--
-- Name: company_access_pending_idx; Type: INDEX; Schema: hrms_core; Owner: postgres
--

CREATE UNIQUE INDEX company_access_pending_idx ON hrms_core.company_access_change USING btree (tenant_id, user_id, permission) WHERE ((status)::text = 'PENDING'::text);


--
-- Name: company_access_review_idx; Type: INDEX; Schema: hrms_core; Owner: postgres
--

CREATE INDEX company_access_review_idx ON hrms_core.company_access_change USING btree (tenant_id, id DESC);


--
-- Name: company_admin_invitation_company_idx; Type: INDEX; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE INDEX company_admin_invitation_company_idx ON hrms_core.company_admin_invitation USING btree (tenant_id, created_at DESC);


--
-- Name: company_admin_invitation_outstanding_idx; Type: INDEX; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE UNIQUE INDEX company_admin_invitation_outstanding_idx ON hrms_core.company_admin_invitation USING btree (tenant_id) WHERE ((accepted_at IS NULL) AND (revoked_at IS NULL));


--
-- Name: company_code_casefold_idx; Type: INDEX; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE UNIQUE INDEX company_code_casefold_idx ON hrms_core.company USING btree (lower((code)::text));


--
-- Name: company_role_access_pending_idx; Type: INDEX; Schema: hrms_core; Owner: postgres
--

CREATE UNIQUE INDEX company_role_access_pending_idx ON hrms_core.company_role_access_request USING btree (tenant_id, role_id) WHERE (((status)::text = 'PENDING'::text) AND (role_id IS NOT NULL) AND (target_user_id IS NULL));


--
-- Name: company_role_access_pending_queue_idx; Type: INDEX; Schema: hrms_core; Owner: postgres
--

CREATE INDEX company_role_access_pending_queue_idx ON hrms_core.company_role_access_request USING btree (tenant_id, requested_at, id) WHERE ((status)::text = 'PENDING'::text);


--
-- Name: company_role_access_review_idx; Type: INDEX; Schema: hrms_core; Owner: postgres
--

CREATE INDEX company_role_access_review_idx ON hrms_core.company_role_access_request USING btree (tenant_id, id DESC);


--
-- Name: company_role_assignment_pending_idx; Type: INDEX; Schema: hrms_core; Owner: postgres
--

CREATE UNIQUE INDEX company_role_assignment_pending_idx ON hrms_core.company_role_access_request USING btree (tenant_id, target_user_id) WHERE (((status)::text = 'PENDING'::text) AND (target_user_id IS NOT NULL));


--
-- Name: company_session_expires_idx; Type: INDEX; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE INDEX company_session_expires_idx ON hrms_core.company_session USING btree (expires_at);


--
-- Name: company_session_user_idx; Type: INDEX; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE INDEX company_session_user_idx ON hrms_core.company_session USING btree (tenant_id, user_id);


--
-- Name: company_user_tenant_email_lookup_idx; Type: INDEX; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE INDEX company_user_tenant_email_lookup_idx ON hrms_core.company_user USING btree (tenant_id, lower((email)::text));


--
-- Name: company_user_tenant_username_lookup_idx; Type: INDEX; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE INDEX company_user_tenant_username_lookup_idx ON hrms_core.company_user USING btree (tenant_id, lower((username)::text));


--
-- Name: department_recycle_list_idx; Type: INDEX; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE INDEX department_recycle_list_idx ON hrms_core.department USING btree (tenant_id, deleted_at DESC, id) WHERE (deleted_at IS NOT NULL);


--
-- Name: designation_recycle_list_idx; Type: INDEX; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE INDEX designation_recycle_list_idx ON hrms_core.designation USING btree (tenant_id, deleted_at DESC, id) WHERE (deleted_at IS NOT NULL);


--
-- Name: employee_advance_employee_id_tenant_fkey_idx; Type: INDEX; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE INDEX employee_advance_employee_id_tenant_fkey_idx ON hrms_core.employee_advance USING btree (tenant_id, employee_id);


--
-- Name: employee_advance_pending_queue_idx; Type: INDEX; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE INDEX employee_advance_pending_queue_idx ON hrms_core.employee_advance USING btree (tenant_id, created_at, id) WHERE ((status)::text = 'PENDING'::text);


--
-- Name: employee_advance_tenant_recent_idx; Type: INDEX; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE INDEX employee_advance_tenant_recent_idx ON hrms_core.employee_advance USING btree (tenant_id, id DESC);


--
-- Name: employee_branch_id_tenant_fkey_idx; Type: INDEX; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE INDEX employee_branch_id_tenant_fkey_idx ON hrms_core.employee USING btree (tenant_id, branch_id);


--
-- Name: employee_department_id_tenant_fkey_idx; Type: INDEX; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE INDEX employee_department_id_tenant_fkey_idx ON hrms_core.employee USING btree (tenant_id, department_id);


--
-- Name: employee_designation_id_tenant_fkey_idx; Type: INDEX; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE INDEX employee_designation_id_tenant_fkey_idx ON hrms_core.employee USING btree (tenant_id, designation_id);


--
-- Name: employee_holiday_list_id_tenant_fkey_idx; Type: INDEX; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE INDEX employee_holiday_list_id_tenant_fkey_idx ON hrms_core.employee USING btree (tenant_id, holiday_list_id);


--
-- Name: employee_lifecycle_employee_idx; Type: INDEX; Schema: hrms_core; Owner: postgres
--

CREATE INDEX employee_lifecycle_employee_idx ON hrms_core.employee_lifecycle USING btree (tenant_id, employee_id);


--
-- Name: employee_lifecycle_open_idx; Type: INDEX; Schema: hrms_core; Owner: postgres
--

CREATE UNIQUE INDEX employee_lifecycle_open_idx ON hrms_core.employee_lifecycle USING btree (tenant_id, employee_id) WHERE (completed_at IS NULL);


--
-- Name: employee_lifecycle_task_parent_idx; Type: INDEX; Schema: hrms_core; Owner: postgres
--

CREATE INDEX employee_lifecycle_task_parent_idx ON hrms_core.employee_lifecycle_task USING btree (tenant_id, lifecycle_id);


--
-- Name: employee_reports_to_id_tenant_fkey_idx; Type: INDEX; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE INDEX employee_reports_to_id_tenant_fkey_idx ON hrms_core.employee USING btree (tenant_id, reports_to_id);


--
-- Name: expense_claim_employee_id_tenant_fkey_idx; Type: INDEX; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE INDEX expense_claim_employee_id_tenant_fkey_idx ON hrms_core.expense_claim USING btree (tenant_id, employee_id);


--
-- Name: expense_claim_line_claim_id_tenant_fkey_idx; Type: INDEX; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE INDEX expense_claim_line_claim_id_tenant_fkey_idx ON hrms_core.expense_claim_line USING btree (tenant_id, claim_id);


--
-- Name: expense_claim_line_expense_type_id_tenant_fkey_idx; Type: INDEX; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE INDEX expense_claim_line_expense_type_id_tenant_fkey_idx ON hrms_core.expense_claim_line USING btree (tenant_id, expense_type_id);


--
-- Name: expense_claim_pending_queue_idx; Type: INDEX; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE INDEX expense_claim_pending_queue_idx ON hrms_core.expense_claim USING btree (tenant_id, created_at, id) WHERE ((status)::text = 'PENDING'::text);


--
-- Name: expense_type_recycle_list_idx; Type: INDEX; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE INDEX expense_type_recycle_list_idx ON hrms_core.expense_type USING btree (tenant_id, deleted_at DESC, id) WHERE (deleted_at IS NOT NULL);


--
-- Name: flyway_schema_history_s_idx; Type: INDEX; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE INDEX flyway_schema_history_s_idx ON hrms_core.flyway_schema_history USING btree (success);


--
-- Name: goal_cycle_id_tenant_fkey_idx; Type: INDEX; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE INDEX goal_cycle_id_tenant_fkey_idx ON hrms_core.goal USING btree (tenant_id, cycle_id);


--
-- Name: goal_employee_id_tenant_fkey_idx; Type: INDEX; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE INDEX goal_employee_id_tenant_fkey_idx ON hrms_core.goal USING btree (tenant_id, employee_id);


--
-- Name: holiday_holiday_list_id_tenant_fkey_idx; Type: INDEX; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE INDEX holiday_holiday_list_id_tenant_fkey_idx ON hrms_core.holiday USING btree (tenant_id, holiday_list_id);


--
-- Name: idx_app_user_active; Type: INDEX; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE INDEX idx_app_user_active ON hrms_core.company_user USING btree (active);


--
-- Name: idx_app_user_employee; Type: INDEX; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE INDEX idx_app_user_employee ON hrms_core.company_user USING btree (employee_id);


--
-- Name: idx_app_user_role; Type: INDEX; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE INDEX idx_app_user_role ON hrms_core.company_user USING btree (role_id);


--
-- Name: idx_app_user_username_lower; Type: INDEX; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE INDEX idx_app_user_username_lower ON hrms_core.company_user USING btree (lower((username)::text));


--
-- Name: idx_appraisal_cycle; Type: INDEX; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE INDEX idx_appraisal_cycle ON hrms_core.appraisal USING btree (cycle_id);


--
-- Name: idx_appraisal_cycle_status; Type: INDEX; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE INDEX idx_appraisal_cycle_status ON hrms_core.appraisal_cycle USING btree (status);


--
-- Name: idx_appraisal_emp_id; Type: INDEX; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE INDEX idx_appraisal_emp_id ON hrms_core.appraisal USING btree (employee_id, id DESC);


--
-- Name: idx_appraisal_status; Type: INDEX; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE INDEX idx_appraisal_status ON hrms_core.appraisal USING btree (status);


--
-- Name: idx_attendance_date; Type: INDEX; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE INDEX idx_attendance_date ON hrms_core.attendance USING btree (attendance_date);


--
-- Name: idx_attendance_date_desc; Type: INDEX; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE INDEX idx_attendance_date_desc ON hrms_core.attendance USING btree (attendance_date DESC);


--
-- Name: idx_attendance_emp_date_desc; Type: INDEX; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE INDEX idx_attendance_emp_date_desc ON hrms_core.attendance USING btree (employee_id, attendance_date DESC);


--
-- Name: idx_attendance_shift; Type: INDEX; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE INDEX idx_attendance_shift ON hrms_core.attendance USING btree (shift_id);


--
-- Name: idx_attendance_status; Type: INDEX; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE INDEX idx_attendance_status ON hrms_core.attendance USING btree (status);


--
-- Name: idx_audit_log_action; Type: INDEX; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE INDEX idx_audit_log_action ON hrms_core.audit_log USING btree (action);


--
-- Name: idx_audit_log_at; Type: INDEX; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE INDEX idx_audit_log_at ON hrms_core.audit_log USING btree (at DESC);


--
-- Name: idx_audit_log_username; Type: INDEX; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE INDEX idx_audit_log_username ON hrms_core.audit_log USING btree (username);


--
-- Name: idx_employee_advance_emp; Type: INDEX; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE INDEX idx_employee_advance_emp ON hrms_core.employee_advance USING btree (employee_id);


--
-- Name: idx_employee_advance_status; Type: INDEX; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE INDEX idx_employee_advance_status ON hrms_core.employee_advance USING btree (status);


--
-- Name: idx_employee_branch; Type: INDEX; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE INDEX idx_employee_branch ON hrms_core.employee USING btree (branch_id);


--
-- Name: idx_employee_department; Type: INDEX; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE INDEX idx_employee_department ON hrms_core.employee USING btree (department_id);


--
-- Name: idx_employee_designation; Type: INDEX; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE INDEX idx_employee_designation ON hrms_core.employee USING btree (designation_id);


--
-- Name: idx_employee_holiday_list; Type: INDEX; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE INDEX idx_employee_holiday_list ON hrms_core.employee USING btree (holiday_list_id);


--
-- Name: idx_employee_joining_date; Type: INDEX; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE INDEX idx_employee_joining_date ON hrms_core.employee USING btree (date_of_joining);


--
-- Name: idx_employee_relieving_date; Type: INDEX; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE INDEX idx_employee_relieving_date ON hrms_core.employee USING btree (relieving_date);


--
-- Name: idx_employee_reports_to; Type: INDEX; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE INDEX idx_employee_reports_to ON hrms_core.employee USING btree (reports_to_id);


--
-- Name: idx_employee_status; Type: INDEX; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE INDEX idx_employee_status ON hrms_core.employee USING btree (status);


--
-- Name: idx_expense_claim_emp_date; Type: INDEX; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE INDEX idx_expense_claim_emp_date ON hrms_core.expense_claim USING btree (employee_id, claim_date DESC);


--
-- Name: idx_expense_claim_line_claim; Type: INDEX; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE INDEX idx_expense_claim_line_claim ON hrms_core.expense_claim_line USING btree (claim_id);


--
-- Name: idx_expense_claim_line_type; Type: INDEX; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE INDEX idx_expense_claim_line_type ON hrms_core.expense_claim_line USING btree (expense_type_id);


--
-- Name: idx_expense_claim_status; Type: INDEX; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE INDEX idx_expense_claim_status ON hrms_core.expense_claim USING btree (status);


--
-- Name: idx_goal_cycle; Type: INDEX; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE INDEX idx_goal_cycle ON hrms_core.goal USING btree (cycle_id);


--
-- Name: idx_goal_emp_id; Type: INDEX; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE INDEX idx_goal_emp_id ON hrms_core.goal USING btree (employee_id, id DESC);


--
-- Name: idx_goal_status; Type: INDEX; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE INDEX idx_goal_status ON hrms_core.goal USING btree (status);


--
-- Name: idx_holiday_list_date; Type: INDEX; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE INDEX idx_holiday_list_date ON hrms_core.holiday USING btree (holiday_list_id, holiday_date);


--
-- Name: idx_holiday_list_default; Type: INDEX; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE INDEX idx_holiday_list_default ON hrms_core.holiday_list USING btree (default_list);


--
-- Name: idx_interview_applicant; Type: INDEX; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE INDEX idx_interview_applicant ON hrms_core.interview USING btree (applicant_id);


--
-- Name: idx_interview_interviewer; Type: INDEX; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE INDEX idx_interview_interviewer ON hrms_core.interview USING btree (interviewer_id);


--
-- Name: idx_interview_scheduled; Type: INDEX; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE INDEX idx_interview_scheduled ON hrms_core.interview USING btree (scheduled_at);


--
-- Name: idx_job_applicant_opening; Type: INDEX; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE INDEX idx_job_applicant_opening ON hrms_core.job_applicant USING btree (job_opening_id);


--
-- Name: idx_job_applicant_status; Type: INDEX; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE INDEX idx_job_applicant_status ON hrms_core.job_applicant USING btree (status);


--
-- Name: idx_job_opening_dept; Type: INDEX; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE INDEX idx_job_opening_dept ON hrms_core.job_opening USING btree (department_id);


--
-- Name: idx_job_opening_desig; Type: INDEX; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE INDEX idx_job_opening_desig ON hrms_core.job_opening USING btree (designation_id);


--
-- Name: idx_job_opening_status; Type: INDEX; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE INDEX idx_job_opening_status ON hrms_core.job_opening USING btree (status);


--
-- Name: idx_leave_alloc_employee_dates; Type: INDEX; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE INDEX idx_leave_alloc_employee_dates ON hrms_core.leave_allocation USING btree (employee_id, from_date, to_date);


--
-- Name: idx_leave_alloc_type; Type: INDEX; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE INDEX idx_leave_alloc_type ON hrms_core.leave_allocation USING btree (leave_type_id);


--
-- Name: idx_leave_app_emp_from; Type: INDEX; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE INDEX idx_leave_app_emp_from ON hrms_core.leave_application USING btree (employee_id, from_date DESC);


--
-- Name: idx_leave_app_emp_status; Type: INDEX; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE INDEX idx_leave_app_emp_status ON hrms_core.leave_application USING btree (employee_id, status);


--
-- Name: idx_leave_app_employee; Type: INDEX; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE INDEX idx_leave_app_employee ON hrms_core.leave_application USING btree (employee_id);


--
-- Name: idx_leave_app_status_dates; Type: INDEX; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE INDEX idx_leave_app_status_dates ON hrms_core.leave_application USING btree (status, from_date, to_date);


--
-- Name: idx_leave_app_type; Type: INDEX; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE INDEX idx_leave_app_type ON hrms_core.leave_application USING btree (leave_type_id);


--
-- Name: idx_notification_user; Type: INDEX; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE INDEX idx_notification_user ON hrms_core.notification USING btree (user_id, is_read);


--
-- Name: idx_notification_user_created; Type: INDEX; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE INDEX idx_notification_user_created ON hrms_core.notification USING btree (user_id, created_at DESC);


--
-- Name: idx_payroll_run_period; Type: INDEX; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE INDEX idx_payroll_run_period ON hrms_core.payroll_run USING btree (period_year DESC, period_month DESC);


--
-- Name: idx_salary_assign_emp_from; Type: INDEX; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE INDEX idx_salary_assign_emp_from ON hrms_core.salary_assignment USING btree (employee_id, from_date DESC);


--
-- Name: idx_salary_assign_struct; Type: INDEX; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE INDEX idx_salary_assign_struct ON hrms_core.salary_assignment USING btree (structure_id);


--
-- Name: idx_salary_slip_emp_status_period; Type: INDEX; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE INDEX idx_salary_slip_emp_status_period ON hrms_core.salary_slip USING btree (employee_id, status, period_year DESC, period_month DESC);


--
-- Name: idx_salary_slip_employee; Type: INDEX; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE INDEX idx_salary_slip_employee ON hrms_core.salary_slip USING btree (employee_id);


--
-- Name: idx_salary_slip_line_slip; Type: INDEX; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE INDEX idx_salary_slip_line_slip ON hrms_core.salary_slip_line USING btree (slip_id);


--
-- Name: idx_salary_slip_run; Type: INDEX; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE INDEX idx_salary_slip_run ON hrms_core.salary_slip USING btree (run_id);


--
-- Name: idx_salary_struct_line_comp; Type: INDEX; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE INDEX idx_salary_struct_line_comp ON hrms_core.salary_structure_line USING btree (component_id);


--
-- Name: idx_salary_struct_line_struct; Type: INDEX; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE INDEX idx_salary_struct_line_struct ON hrms_core.salary_structure_line USING btree (structure_id);


--
-- Name: interview_applicant_id_tenant_fkey_idx; Type: INDEX; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE INDEX interview_applicant_id_tenant_fkey_idx ON hrms_core.interview USING btree (tenant_id, applicant_id);


--
-- Name: interview_interviewer_id_tenant_fkey_idx; Type: INDEX; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE INDEX interview_interviewer_id_tenant_fkey_idx ON hrms_core.interview USING btree (tenant_id, interviewer_id);


--
-- Name: job_applicant_job_opening_id_tenant_fkey_idx; Type: INDEX; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE INDEX job_applicant_job_opening_id_tenant_fkey_idx ON hrms_core.job_applicant USING btree (tenant_id, job_opening_id);


--
-- Name: job_opening_department_id_tenant_fkey_idx; Type: INDEX; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE INDEX job_opening_department_id_tenant_fkey_idx ON hrms_core.job_opening USING btree (tenant_id, department_id);


--
-- Name: job_opening_designation_id_tenant_fkey_idx; Type: INDEX; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE INDEX job_opening_designation_id_tenant_fkey_idx ON hrms_core.job_opening USING btree (tenant_id, designation_id);


--
-- Name: leave_allocation_employee_id_tenant_fkey_idx; Type: INDEX; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE INDEX leave_allocation_employee_id_tenant_fkey_idx ON hrms_core.leave_allocation USING btree (tenant_id, employee_id);


--
-- Name: leave_allocation_leave_type_id_tenant_fkey_idx; Type: INDEX; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE INDEX leave_allocation_leave_type_id_tenant_fkey_idx ON hrms_core.leave_allocation USING btree (tenant_id, leave_type_id);


--
-- Name: leave_application_leave_type_id_tenant_fkey_idx; Type: INDEX; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE INDEX leave_application_leave_type_id_tenant_fkey_idx ON hrms_core.leave_application USING btree (tenant_id, leave_type_id);


--
-- Name: leave_application_pending_queue_idx; Type: INDEX; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE INDEX leave_application_pending_queue_idx ON hrms_core.leave_application USING btree (tenant_id, created_at, id) WHERE ((status)::text = 'PENDING'::text);


--
-- Name: leave_application_tenant_employee_date_idx; Type: INDEX; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE INDEX leave_application_tenant_employee_date_idx ON hrms_core.leave_application USING btree (tenant_id, employee_id, from_date DESC);


--
-- Name: leave_type_recycle_list_idx; Type: INDEX; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE INDEX leave_type_recycle_list_idx ON hrms_core.leave_type USING btree (tenant_id, deleted_at DESC, id) WHERE (deleted_at IS NOT NULL);


--
-- Name: notification_tenant_user_created_idx; Type: INDEX; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE INDEX notification_tenant_user_created_idx ON hrms_core.notification USING btree (tenant_id, user_id, created_at DESC);


--
-- Name: notification_tenant_user_unread_idx; Type: INDEX; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE INDEX notification_tenant_user_unread_idx ON hrms_core.notification USING btree (tenant_id, user_id) WHERE (NOT is_read);


--
-- Name: platform_audit_event_action_recent_idx; Type: INDEX; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE INDEX platform_audit_event_action_recent_idx ON hrms_core.platform_audit_event USING btree (action, id DESC);


--
-- Name: platform_audit_event_previous_tenant_id_fkey_idx; Type: INDEX; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE INDEX platform_audit_event_previous_tenant_id_fkey_idx ON hrms_core.platform_audit_event USING btree (previous_tenant_id);


--
-- Name: platform_audit_event_tenant_time_idx; Type: INDEX; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE INDEX platform_audit_event_tenant_time_idx ON hrms_core.platform_audit_event USING btree (tenant_id, occurred_at DESC, id DESC);


--
-- Name: platform_audit_workspace_idx; Type: INDEX; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE INDEX platform_audit_workspace_idx ON hrms_core.platform_audit_event USING btree (workspace_id, id DESC) WHERE (workspace_id IS NOT NULL);


--
-- Name: platform_sessions_expires_at_idx; Type: INDEX; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE INDEX platform_sessions_expires_at_idx ON hrms_core.platform_sessions USING btree (expires_at);


--
-- Name: platform_sessions_user_id_idx; Type: INDEX; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE INDEX platform_sessions_user_id_idx ON hrms_core.platform_sessions USING btree (user_id);


--
-- Name: platform_workspace_tenant_id_fkey_idx; Type: INDEX; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE INDEX platform_workspace_tenant_id_fkey_idx ON hrms_core.platform_workspace USING btree (company_id);


--
-- Name: role_permission_role_id_tenant_fkey_idx; Type: INDEX; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE INDEX role_permission_role_id_tenant_fkey_idx ON hrms_core.role_permission USING btree (tenant_id, role_id);


--
-- Name: salary_assignment_employee_id_tenant_fkey_idx; Type: INDEX; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE INDEX salary_assignment_employee_id_tenant_fkey_idx ON hrms_core.salary_assignment USING btree (tenant_id, employee_id);


--
-- Name: salary_assignment_structure_id_tenant_fkey_idx; Type: INDEX; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE INDEX salary_assignment_structure_id_tenant_fkey_idx ON hrms_core.salary_assignment USING btree (tenant_id, structure_id);


--
-- Name: salary_slip_line_slip_id_tenant_fkey_idx; Type: INDEX; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE INDEX salary_slip_line_slip_id_tenant_fkey_idx ON hrms_core.salary_slip_line USING btree (tenant_id, slip_id);


--
-- Name: salary_slip_run_id_tenant_fkey_idx; Type: INDEX; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE INDEX salary_slip_run_id_tenant_fkey_idx ON hrms_core.salary_slip USING btree (tenant_id, run_id);


--
-- Name: salary_slip_tenant_employee_status_period_idx; Type: INDEX; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE INDEX salary_slip_tenant_employee_status_period_idx ON hrms_core.salary_slip USING btree (tenant_id, employee_id, status, period_year DESC, period_month DESC);


--
-- Name: salary_structure_line_component_id_tenant_fkey_idx; Type: INDEX; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE INDEX salary_structure_line_component_id_tenant_fkey_idx ON hrms_core.salary_structure_line USING btree (tenant_id, component_id);


--
-- Name: salary_structure_line_structure_id_tenant_fkey_idx; Type: INDEX; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE INDEX salary_structure_line_structure_id_tenant_fkey_idx ON hrms_core.salary_structure_line USING btree (tenant_id, structure_id);


--
-- Name: shift_type_recycle_list_idx; Type: INDEX; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE INDEX shift_type_recycle_list_idx ON hrms_core.shift_type USING btree (tenant_id, deleted_at DESC, id) WHERE (deleted_at IS NOT NULL);


--
-- Name: audit_center_finance_time; Type: INDEX; Schema: hrms_security; Owner: hrms_isolation_owner
--

CREATE INDEX audit_center_finance_time ON hrms_security.finance_event USING btree (occurred_at DESC, id DESC);


--
-- Name: finance_approval_match; Type: INDEX; Schema: hrms_security; Owner: hrms_isolation_owner
--

CREATE INDEX finance_approval_match ON hrms_security.finance_approval USING btree (tenant_id, maker, path, method, fingerprint, created_at DESC);


--
-- Name: finance_approval_queue; Type: INDEX; Schema: hrms_security; Owner: hrms_isolation_owner
--

CREATE INDEX finance_approval_queue ON hrms_security.finance_approval USING btree (tenant_id, created_at DESC);


--
-- Name: finance_event_granted_session_idx; Type: INDEX; Schema: hrms_security; Owner: hrms_isolation_owner
--

CREATE INDEX finance_event_granted_session_idx ON hrms_security.finance_event USING btree (tenant_id, actor, session_id, workspace, occurred_at DESC) WHERE (action = 'STEP_UP_GRANTED'::text);


--
-- Name: finance_event_step; Type: INDEX; Schema: hrms_security; Owner: hrms_isolation_owner
--

CREATE INDEX finance_event_step ON hrms_security.finance_event USING btree (tenant_id, actor, action, occurred_at DESC);


--
-- Name: one_global_super_admin; Type: INDEX; Schema: hrms_security; Owner: hrms_isolation_owner
--

CREATE UNIQUE INDEX one_global_super_admin ON hrms_security.platform_roles USING btree (role) WHERE (role = 'GLOBAL_SUPER_ADMIN'::text);


--
-- Name: company company_status_revoke_sessions; Type: TRIGGER; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE TRIGGER company_status_revoke_sessions AFTER UPDATE OF status ON hrms_core.company FOR EACH ROW WHEN (((old.status)::text IS DISTINCT FROM (new.status)::text)) EXECUTE FUNCTION hrms_core.revoke_company_sessions();


--
-- Name: role_permission role_permission_assign_company; Type: TRIGGER; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE TRIGGER role_permission_assign_company BEFORE INSERT ON hrms_core.role_permission FOR EACH ROW EXECUTE FUNCTION hrms_core.assign_role_permission_company();


--
-- Name: company_user app_user_employee_id_tenant_fkey; Type: FK CONSTRAINT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.company_user
    ADD CONSTRAINT app_user_employee_id_tenant_fkey FOREIGN KEY (tenant_id, employee_id) REFERENCES hrms_core.employee(tenant_id, id);


--
-- Name: company_user app_user_role_id_tenant_fkey; Type: FK CONSTRAINT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.company_user
    ADD CONSTRAINT app_user_role_id_tenant_fkey FOREIGN KEY (tenant_id, role_id) REFERENCES hrms_core.role(tenant_id, id);


--
-- Name: company_user app_user_tenant_id_fkey; Type: FK CONSTRAINT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.company_user
    ADD CONSTRAINT app_user_tenant_id_fkey FOREIGN KEY (tenant_id) REFERENCES hrms_core.company(id);


--
-- Name: appraisal appraisal_cycle_id_tenant_fkey; Type: FK CONSTRAINT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.appraisal
    ADD CONSTRAINT appraisal_cycle_id_tenant_fkey FOREIGN KEY (tenant_id, cycle_id) REFERENCES hrms_core.appraisal_cycle(tenant_id, id);


--
-- Name: appraisal_cycle appraisal_cycle_tenant_id_fkey; Type: FK CONSTRAINT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.appraisal_cycle
    ADD CONSTRAINT appraisal_cycle_tenant_id_fkey FOREIGN KEY (tenant_id) REFERENCES hrms_core.company(id);


--
-- Name: appraisal appraisal_employee_id_tenant_fkey; Type: FK CONSTRAINT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.appraisal
    ADD CONSTRAINT appraisal_employee_id_tenant_fkey FOREIGN KEY (tenant_id, employee_id) REFERENCES hrms_core.employee(tenant_id, id);


--
-- Name: appraisal appraisal_tenant_id_fkey; Type: FK CONSTRAINT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.appraisal
    ADD CONSTRAINT appraisal_tenant_id_fkey FOREIGN KEY (tenant_id) REFERENCES hrms_core.company(id);


--
-- Name: approval_delegation approval_delegation_tenant_id_delegate_id_fkey; Type: FK CONSTRAINT; Schema: hrms_core; Owner: postgres
--

ALTER TABLE ONLY hrms_core.approval_delegation
    ADD CONSTRAINT approval_delegation_tenant_id_delegate_id_fkey FOREIGN KEY (tenant_id, delegate_id) REFERENCES hrms_core.company_user(tenant_id, id) ON DELETE CASCADE;


--
-- Name: approval_delegation approval_delegation_tenant_id_delegator_id_fkey; Type: FK CONSTRAINT; Schema: hrms_core; Owner: postgres
--

ALTER TABLE ONLY hrms_core.approval_delegation
    ADD CONSTRAINT approval_delegation_tenant_id_delegator_id_fkey FOREIGN KEY (tenant_id, delegator_id) REFERENCES hrms_core.company_user(tenant_id, id) ON DELETE CASCADE;


--
-- Name: approval_delegation approval_delegation_tenant_id_fkey; Type: FK CONSTRAINT; Schema: hrms_core; Owner: postgres
--

ALTER TABLE ONLY hrms_core.approval_delegation
    ADD CONSTRAINT approval_delegation_tenant_id_fkey FOREIGN KEY (tenant_id) REFERENCES hrms_core.company(id);


--
-- Name: approval_reminder approval_reminder_tenant_id_fkey; Type: FK CONSTRAINT; Schema: hrms_core; Owner: postgres
--

ALTER TABLE ONLY hrms_core.approval_reminder
    ADD CONSTRAINT approval_reminder_tenant_id_fkey FOREIGN KEY (tenant_id) REFERENCES hrms_core.company(id);


--
-- Name: approval_reminder approval_reminder_tenant_id_user_id_fkey; Type: FK CONSTRAINT; Schema: hrms_core; Owner: postgres
--

ALTER TABLE ONLY hrms_core.approval_reminder
    ADD CONSTRAINT approval_reminder_tenant_id_user_id_fkey FOREIGN KEY (tenant_id, user_id) REFERENCES hrms_core.company_user(tenant_id, id) ON DELETE CASCADE;


--
-- Name: attendance attendance_employee_id_tenant_fkey; Type: FK CONSTRAINT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.attendance
    ADD CONSTRAINT attendance_employee_id_tenant_fkey FOREIGN KEY (tenant_id, employee_id) REFERENCES hrms_core.employee(tenant_id, id);


--
-- Name: attendance attendance_shift_id_tenant_fkey; Type: FK CONSTRAINT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.attendance
    ADD CONSTRAINT attendance_shift_id_tenant_fkey FOREIGN KEY (tenant_id, shift_id) REFERENCES hrms_core.shift_type(tenant_id, id);


--
-- Name: attendance attendance_shift_type_live_fk; Type: FK CONSTRAINT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.attendance
    ADD CONSTRAINT attendance_shift_type_live_fk FOREIGN KEY (tenant_id, shift_id, referenced_master_recycled) REFERENCES hrms_core.shift_type(tenant_id, id, is_recycled);


--
-- Name: attendance attendance_tenant_id_fkey; Type: FK CONSTRAINT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.attendance
    ADD CONSTRAINT attendance_tenant_id_fkey FOREIGN KEY (tenant_id) REFERENCES hrms_core.company(id);


--
-- Name: audit_log audit_log_tenant_id_fkey; Type: FK CONSTRAINT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.audit_log
    ADD CONSTRAINT audit_log_tenant_id_fkey FOREIGN KEY (tenant_id) REFERENCES hrms_core.company(id);


--
-- Name: branch branch_tenant_id_fkey; Type: FK CONSTRAINT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.branch
    ADD CONSTRAINT branch_tenant_id_fkey FOREIGN KEY (tenant_id) REFERENCES hrms_core.company(id);


--
-- Name: company_access_change company_access_change_tenant_id_fkey; Type: FK CONSTRAINT; Schema: hrms_core; Owner: postgres
--

ALTER TABLE ONLY hrms_core.company_access_change
    ADD CONSTRAINT company_access_change_tenant_id_fkey FOREIGN KEY (tenant_id) REFERENCES hrms_core.company(id);


--
-- Name: company_admin_invitation company_admin_invitation_tenant_id_fkey; Type: FK CONSTRAINT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.company_admin_invitation
    ADD CONSTRAINT company_admin_invitation_tenant_id_fkey FOREIGN KEY (tenant_id) REFERENCES hrms_core.company(id);


--
-- Name: company_role_access_request company_role_access_request_tenant_id_fkey; Type: FK CONSTRAINT; Schema: hrms_core; Owner: postgres
--

ALTER TABLE ONLY hrms_core.company_role_access_request
    ADD CONSTRAINT company_role_access_request_tenant_id_fkey FOREIGN KEY (tenant_id) REFERENCES hrms_core.company(id);


--
-- Name: company_session company_session_tenant_id_user_id_fkey; Type: FK CONSTRAINT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.company_session
    ADD CONSTRAINT company_session_tenant_id_user_id_fkey FOREIGN KEY (tenant_id, user_id) REFERENCES hrms_core.company_user(tenant_id, id) ON DELETE CASCADE;


--
-- Name: department department_tenant_id_fkey; Type: FK CONSTRAINT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.department
    ADD CONSTRAINT department_tenant_id_fkey FOREIGN KEY (tenant_id) REFERENCES hrms_core.company(id);


--
-- Name: designation designation_tenant_id_fkey; Type: FK CONSTRAINT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.designation
    ADD CONSTRAINT designation_tenant_id_fkey FOREIGN KEY (tenant_id) REFERENCES hrms_core.company(id);


--
-- Name: employee_advance employee_advance_employee_id_tenant_fkey; Type: FK CONSTRAINT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.employee_advance
    ADD CONSTRAINT employee_advance_employee_id_tenant_fkey FOREIGN KEY (tenant_id, employee_id) REFERENCES hrms_core.employee(tenant_id, id);


--
-- Name: employee_advance employee_advance_tenant_id_fkey; Type: FK CONSTRAINT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.employee_advance
    ADD CONSTRAINT employee_advance_tenant_id_fkey FOREIGN KEY (tenant_id) REFERENCES hrms_core.company(id);


--
-- Name: employee employee_branch_id_tenant_fkey; Type: FK CONSTRAINT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.employee
    ADD CONSTRAINT employee_branch_id_tenant_fkey FOREIGN KEY (tenant_id, branch_id) REFERENCES hrms_core.branch(tenant_id, id);


--
-- Name: employee employee_branch_live_fk; Type: FK CONSTRAINT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.employee
    ADD CONSTRAINT employee_branch_live_fk FOREIGN KEY (tenant_id, branch_id, referenced_master_recycled) REFERENCES hrms_core.branch(tenant_id, id, is_recycled);


--
-- Name: employee employee_department_id_tenant_fkey; Type: FK CONSTRAINT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.employee
    ADD CONSTRAINT employee_department_id_tenant_fkey FOREIGN KEY (tenant_id, department_id) REFERENCES hrms_core.department(tenant_id, id);


--
-- Name: employee employee_department_live_fk; Type: FK CONSTRAINT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.employee
    ADD CONSTRAINT employee_department_live_fk FOREIGN KEY (tenant_id, department_id, referenced_master_recycled) REFERENCES hrms_core.department(tenant_id, id, is_recycled);


--
-- Name: employee employee_designation_id_tenant_fkey; Type: FK CONSTRAINT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.employee
    ADD CONSTRAINT employee_designation_id_tenant_fkey FOREIGN KEY (tenant_id, designation_id) REFERENCES hrms_core.designation(tenant_id, id);


--
-- Name: employee employee_designation_live_fk; Type: FK CONSTRAINT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.employee
    ADD CONSTRAINT employee_designation_live_fk FOREIGN KEY (tenant_id, designation_id, referenced_master_recycled) REFERENCES hrms_core.designation(tenant_id, id, is_recycled);


--
-- Name: employee employee_holiday_list_id_tenant_fkey; Type: FK CONSTRAINT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.employee
    ADD CONSTRAINT employee_holiday_list_id_tenant_fkey FOREIGN KEY (tenant_id, holiday_list_id) REFERENCES hrms_core.holiday_list(tenant_id, id);


--
-- Name: employee_lifecycle_task employee_lifecycle_task_tenant_id_fkey; Type: FK CONSTRAINT; Schema: hrms_core; Owner: postgres
--

ALTER TABLE ONLY hrms_core.employee_lifecycle_task
    ADD CONSTRAINT employee_lifecycle_task_tenant_id_fkey FOREIGN KEY (tenant_id) REFERENCES hrms_core.company(id);


--
-- Name: employee_lifecycle_task employee_lifecycle_task_tenant_id_lifecycle_id_fkey; Type: FK CONSTRAINT; Schema: hrms_core; Owner: postgres
--

ALTER TABLE ONLY hrms_core.employee_lifecycle_task
    ADD CONSTRAINT employee_lifecycle_task_tenant_id_lifecycle_id_fkey FOREIGN KEY (tenant_id, lifecycle_id) REFERENCES hrms_core.employee_lifecycle(tenant_id, id) ON DELETE CASCADE;


--
-- Name: employee_lifecycle employee_lifecycle_tenant_id_employee_id_fkey; Type: FK CONSTRAINT; Schema: hrms_core; Owner: postgres
--

ALTER TABLE ONLY hrms_core.employee_lifecycle
    ADD CONSTRAINT employee_lifecycle_tenant_id_employee_id_fkey FOREIGN KEY (tenant_id, employee_id) REFERENCES hrms_core.employee(tenant_id, id);


--
-- Name: employee_lifecycle employee_lifecycle_tenant_id_fkey; Type: FK CONSTRAINT; Schema: hrms_core; Owner: postgres
--

ALTER TABLE ONLY hrms_core.employee_lifecycle
    ADD CONSTRAINT employee_lifecycle_tenant_id_fkey FOREIGN KEY (tenant_id) REFERENCES hrms_core.company(id);


--
-- Name: employee employee_reports_to_id_tenant_fkey; Type: FK CONSTRAINT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.employee
    ADD CONSTRAINT employee_reports_to_id_tenant_fkey FOREIGN KEY (tenant_id, reports_to_id) REFERENCES hrms_core.employee(tenant_id, id);


--
-- Name: employee employee_tenant_id_fkey; Type: FK CONSTRAINT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.employee
    ADD CONSTRAINT employee_tenant_id_fkey FOREIGN KEY (tenant_id) REFERENCES hrms_core.company(id);


--
-- Name: expense_claim expense_claim_employee_id_tenant_fkey; Type: FK CONSTRAINT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.expense_claim
    ADD CONSTRAINT expense_claim_employee_id_tenant_fkey FOREIGN KEY (tenant_id, employee_id) REFERENCES hrms_core.employee(tenant_id, id);


--
-- Name: expense_claim_line expense_claim_line_claim_id_tenant_fkey; Type: FK CONSTRAINT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.expense_claim_line
    ADD CONSTRAINT expense_claim_line_claim_id_tenant_fkey FOREIGN KEY (tenant_id, claim_id) REFERENCES hrms_core.expense_claim(tenant_id, id) ON DELETE CASCADE;


--
-- Name: expense_claim_line expense_claim_line_expense_type_id_tenant_fkey; Type: FK CONSTRAINT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.expense_claim_line
    ADD CONSTRAINT expense_claim_line_expense_type_id_tenant_fkey FOREIGN KEY (tenant_id, expense_type_id) REFERENCES hrms_core.expense_type(tenant_id, id);


--
-- Name: expense_claim_line expense_claim_line_expense_type_live_fk; Type: FK CONSTRAINT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.expense_claim_line
    ADD CONSTRAINT expense_claim_line_expense_type_live_fk FOREIGN KEY (tenant_id, expense_type_id, referenced_master_recycled) REFERENCES hrms_core.expense_type(tenant_id, id, is_recycled);


--
-- Name: expense_claim_line expense_claim_line_tenant_id_fkey; Type: FK CONSTRAINT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.expense_claim_line
    ADD CONSTRAINT expense_claim_line_tenant_id_fkey FOREIGN KEY (tenant_id) REFERENCES hrms_core.company(id);


--
-- Name: expense_claim expense_claim_tenant_id_fkey; Type: FK CONSTRAINT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.expense_claim
    ADD CONSTRAINT expense_claim_tenant_id_fkey FOREIGN KEY (tenant_id) REFERENCES hrms_core.company(id);


--
-- Name: expense_type expense_type_tenant_id_fkey; Type: FK CONSTRAINT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.expense_type
    ADD CONSTRAINT expense_type_tenant_id_fkey FOREIGN KEY (tenant_id) REFERENCES hrms_core.company(id);


--
-- Name: goal goal_cycle_id_tenant_fkey; Type: FK CONSTRAINT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.goal
    ADD CONSTRAINT goal_cycle_id_tenant_fkey FOREIGN KEY (tenant_id, cycle_id) REFERENCES hrms_core.appraisal_cycle(tenant_id, id);


--
-- Name: goal goal_employee_id_tenant_fkey; Type: FK CONSTRAINT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.goal
    ADD CONSTRAINT goal_employee_id_tenant_fkey FOREIGN KEY (tenant_id, employee_id) REFERENCES hrms_core.employee(tenant_id, id);


--
-- Name: goal goal_tenant_id_fkey; Type: FK CONSTRAINT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.goal
    ADD CONSTRAINT goal_tenant_id_fkey FOREIGN KEY (tenant_id) REFERENCES hrms_core.company(id);


--
-- Name: holiday holiday_holiday_list_id_tenant_fkey; Type: FK CONSTRAINT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.holiday
    ADD CONSTRAINT holiday_holiday_list_id_tenant_fkey FOREIGN KEY (tenant_id, holiday_list_id) REFERENCES hrms_core.holiday_list(tenant_id, id) ON DELETE CASCADE;


--
-- Name: holiday_list holiday_list_tenant_id_fkey; Type: FK CONSTRAINT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.holiday_list
    ADD CONSTRAINT holiday_list_tenant_id_fkey FOREIGN KEY (tenant_id) REFERENCES hrms_core.company(id);


--
-- Name: holiday holiday_tenant_id_fkey; Type: FK CONSTRAINT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.holiday
    ADD CONSTRAINT holiday_tenant_id_fkey FOREIGN KEY (tenant_id) REFERENCES hrms_core.company(id);


--
-- Name: interview interview_applicant_id_tenant_fkey; Type: FK CONSTRAINT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.interview
    ADD CONSTRAINT interview_applicant_id_tenant_fkey FOREIGN KEY (tenant_id, applicant_id) REFERENCES hrms_core.job_applicant(tenant_id, id) ON DELETE CASCADE;


--
-- Name: interview interview_interviewer_id_tenant_fkey; Type: FK CONSTRAINT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.interview
    ADD CONSTRAINT interview_interviewer_id_tenant_fkey FOREIGN KEY (tenant_id, interviewer_id) REFERENCES hrms_core.employee(tenant_id, id);


--
-- Name: interview interview_tenant_id_fkey; Type: FK CONSTRAINT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.interview
    ADD CONSTRAINT interview_tenant_id_fkey FOREIGN KEY (tenant_id) REFERENCES hrms_core.company(id);


--
-- Name: job_applicant job_applicant_job_opening_id_tenant_fkey; Type: FK CONSTRAINT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.job_applicant
    ADD CONSTRAINT job_applicant_job_opening_id_tenant_fkey FOREIGN KEY (tenant_id, job_opening_id) REFERENCES hrms_core.job_opening(tenant_id, id);


--
-- Name: job_applicant job_applicant_tenant_id_fkey; Type: FK CONSTRAINT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.job_applicant
    ADD CONSTRAINT job_applicant_tenant_id_fkey FOREIGN KEY (tenant_id) REFERENCES hrms_core.company(id);


--
-- Name: job_opening job_opening_department_id_tenant_fkey; Type: FK CONSTRAINT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.job_opening
    ADD CONSTRAINT job_opening_department_id_tenant_fkey FOREIGN KEY (tenant_id, department_id) REFERENCES hrms_core.department(tenant_id, id);


--
-- Name: job_opening job_opening_department_live_fk; Type: FK CONSTRAINT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.job_opening
    ADD CONSTRAINT job_opening_department_live_fk FOREIGN KEY (tenant_id, department_id, referenced_master_recycled) REFERENCES hrms_core.department(tenant_id, id, is_recycled);


--
-- Name: job_opening job_opening_designation_id_tenant_fkey; Type: FK CONSTRAINT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.job_opening
    ADD CONSTRAINT job_opening_designation_id_tenant_fkey FOREIGN KEY (tenant_id, designation_id) REFERENCES hrms_core.designation(tenant_id, id);


--
-- Name: job_opening job_opening_designation_live_fk; Type: FK CONSTRAINT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.job_opening
    ADD CONSTRAINT job_opening_designation_live_fk FOREIGN KEY (tenant_id, designation_id, referenced_master_recycled) REFERENCES hrms_core.designation(tenant_id, id, is_recycled);


--
-- Name: job_opening job_opening_tenant_id_fkey; Type: FK CONSTRAINT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.job_opening
    ADD CONSTRAINT job_opening_tenant_id_fkey FOREIGN KEY (tenant_id) REFERENCES hrms_core.company(id);


--
-- Name: leave_allocation leave_allocation_employee_id_tenant_fkey; Type: FK CONSTRAINT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.leave_allocation
    ADD CONSTRAINT leave_allocation_employee_id_tenant_fkey FOREIGN KEY (tenant_id, employee_id) REFERENCES hrms_core.employee(tenant_id, id);


--
-- Name: leave_allocation leave_allocation_leave_type_id_tenant_fkey; Type: FK CONSTRAINT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.leave_allocation
    ADD CONSTRAINT leave_allocation_leave_type_id_tenant_fkey FOREIGN KEY (tenant_id, leave_type_id) REFERENCES hrms_core.leave_type(tenant_id, id);


--
-- Name: leave_allocation leave_allocation_leave_type_live_fk; Type: FK CONSTRAINT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.leave_allocation
    ADD CONSTRAINT leave_allocation_leave_type_live_fk FOREIGN KEY (tenant_id, leave_type_id, referenced_master_recycled) REFERENCES hrms_core.leave_type(tenant_id, id, is_recycled);


--
-- Name: leave_allocation leave_allocation_tenant_id_fkey; Type: FK CONSTRAINT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.leave_allocation
    ADD CONSTRAINT leave_allocation_tenant_id_fkey FOREIGN KEY (tenant_id) REFERENCES hrms_core.company(id);


--
-- Name: leave_application leave_application_employee_id_tenant_fkey; Type: FK CONSTRAINT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.leave_application
    ADD CONSTRAINT leave_application_employee_id_tenant_fkey FOREIGN KEY (tenant_id, employee_id) REFERENCES hrms_core.employee(tenant_id, id);


--
-- Name: leave_application leave_application_leave_type_id_tenant_fkey; Type: FK CONSTRAINT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.leave_application
    ADD CONSTRAINT leave_application_leave_type_id_tenant_fkey FOREIGN KEY (tenant_id, leave_type_id) REFERENCES hrms_core.leave_type(tenant_id, id);


--
-- Name: leave_application leave_application_leave_type_live_fk; Type: FK CONSTRAINT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.leave_application
    ADD CONSTRAINT leave_application_leave_type_live_fk FOREIGN KEY (tenant_id, leave_type_id, referenced_master_recycled) REFERENCES hrms_core.leave_type(tenant_id, id, is_recycled);


--
-- Name: leave_application leave_application_tenant_id_fkey; Type: FK CONSTRAINT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.leave_application
    ADD CONSTRAINT leave_application_tenant_id_fkey FOREIGN KEY (tenant_id) REFERENCES hrms_core.company(id);


--
-- Name: leave_type leave_type_tenant_id_fkey; Type: FK CONSTRAINT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.leave_type
    ADD CONSTRAINT leave_type_tenant_id_fkey FOREIGN KEY (tenant_id) REFERENCES hrms_core.company(id);


--
-- Name: notification notification_tenant_id_fkey; Type: FK CONSTRAINT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.notification
    ADD CONSTRAINT notification_tenant_id_fkey FOREIGN KEY (tenant_id) REFERENCES hrms_core.company(id);


--
-- Name: notification notification_user_id_tenant_fkey; Type: FK CONSTRAINT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.notification
    ADD CONSTRAINT notification_user_id_tenant_fkey FOREIGN KEY (tenant_id, user_id) REFERENCES hrms_core.company_user(tenant_id, id) ON DELETE CASCADE;


--
-- Name: payroll_run payroll_run_tenant_id_fkey; Type: FK CONSTRAINT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.payroll_run
    ADD CONSTRAINT payroll_run_tenant_id_fkey FOREIGN KEY (tenant_id) REFERENCES hrms_core.company(id);


--
-- Name: platform_audit_event platform_audit_event_previous_tenant_id_fkey; Type: FK CONSTRAINT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.platform_audit_event
    ADD CONSTRAINT platform_audit_event_previous_tenant_id_fkey FOREIGN KEY (previous_tenant_id) REFERENCES hrms_core.company(id);


--
-- Name: platform_audit_event platform_audit_event_tenant_id_fkey; Type: FK CONSTRAINT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.platform_audit_event
    ADD CONSTRAINT platform_audit_event_tenant_id_fkey FOREIGN KEY (tenant_id) REFERENCES hrms_core.company(id);


--
-- Name: platform_sessions platform_sessions_user_id_fkey; Type: FK CONSTRAINT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.platform_sessions
    ADD CONSTRAINT platform_sessions_user_id_fkey FOREIGN KEY (user_id) REFERENCES hrms_core.platform_users(id) ON DELETE CASCADE;


--
-- Name: platform_workspace platform_workspace_session_id_fkey; Type: FK CONSTRAINT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.platform_workspace
    ADD CONSTRAINT platform_workspace_session_id_fkey FOREIGN KEY (session_id) REFERENCES hrms_core.platform_sessions(id) ON DELETE CASCADE;


--
-- Name: platform_workspace platform_workspace_tenant_id_fkey; Type: FK CONSTRAINT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.platform_workspace
    ADD CONSTRAINT platform_workspace_tenant_id_fkey FOREIGN KEY (company_id) REFERENCES hrms_core.company(id);


--
-- Name: role_permission role_permission_role_id_tenant_fkey; Type: FK CONSTRAINT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.role_permission
    ADD CONSTRAINT role_permission_role_id_tenant_fkey FOREIGN KEY (tenant_id, role_id) REFERENCES hrms_core.role(tenant_id, id) ON DELETE CASCADE;


--
-- Name: role_permission role_permission_tenant_id_fkey; Type: FK CONSTRAINT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.role_permission
    ADD CONSTRAINT role_permission_tenant_id_fkey FOREIGN KEY (tenant_id) REFERENCES hrms_core.company(id);


--
-- Name: role role_tenant_id_fkey; Type: FK CONSTRAINT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.role
    ADD CONSTRAINT role_tenant_id_fkey FOREIGN KEY (tenant_id) REFERENCES hrms_core.company(id);


--
-- Name: salary_assignment salary_assignment_employee_id_tenant_fkey; Type: FK CONSTRAINT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.salary_assignment
    ADD CONSTRAINT salary_assignment_employee_id_tenant_fkey FOREIGN KEY (tenant_id, employee_id) REFERENCES hrms_core.employee(tenant_id, id);


--
-- Name: salary_assignment salary_assignment_structure_id_tenant_fkey; Type: FK CONSTRAINT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.salary_assignment
    ADD CONSTRAINT salary_assignment_structure_id_tenant_fkey FOREIGN KEY (tenant_id, structure_id) REFERENCES hrms_core.salary_structure(tenant_id, id);


--
-- Name: salary_assignment salary_assignment_tenant_id_fkey; Type: FK CONSTRAINT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.salary_assignment
    ADD CONSTRAINT salary_assignment_tenant_id_fkey FOREIGN KEY (tenant_id) REFERENCES hrms_core.company(id);


--
-- Name: salary_component salary_component_tenant_id_fkey; Type: FK CONSTRAINT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.salary_component
    ADD CONSTRAINT salary_component_tenant_id_fkey FOREIGN KEY (tenant_id) REFERENCES hrms_core.company(id);


--
-- Name: salary_slip salary_slip_employee_id_tenant_fkey; Type: FK CONSTRAINT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.salary_slip
    ADD CONSTRAINT salary_slip_employee_id_tenant_fkey FOREIGN KEY (tenant_id, employee_id) REFERENCES hrms_core.employee(tenant_id, id);


--
-- Name: salary_slip_line salary_slip_line_slip_id_tenant_fkey; Type: FK CONSTRAINT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.salary_slip_line
    ADD CONSTRAINT salary_slip_line_slip_id_tenant_fkey FOREIGN KEY (tenant_id, slip_id) REFERENCES hrms_core.salary_slip(tenant_id, id) ON DELETE CASCADE;


--
-- Name: salary_slip_line salary_slip_line_tenant_id_fkey; Type: FK CONSTRAINT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.salary_slip_line
    ADD CONSTRAINT salary_slip_line_tenant_id_fkey FOREIGN KEY (tenant_id) REFERENCES hrms_core.company(id);


--
-- Name: salary_slip salary_slip_run_id_tenant_fkey; Type: FK CONSTRAINT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.salary_slip
    ADD CONSTRAINT salary_slip_run_id_tenant_fkey FOREIGN KEY (tenant_id, run_id) REFERENCES hrms_core.payroll_run(tenant_id, id) ON DELETE CASCADE;


--
-- Name: salary_slip salary_slip_tenant_id_fkey; Type: FK CONSTRAINT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.salary_slip
    ADD CONSTRAINT salary_slip_tenant_id_fkey FOREIGN KEY (tenant_id) REFERENCES hrms_core.company(id);


--
-- Name: salary_structure_line salary_structure_line_component_id_tenant_fkey; Type: FK CONSTRAINT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.salary_structure_line
    ADD CONSTRAINT salary_structure_line_component_id_tenant_fkey FOREIGN KEY (tenant_id, component_id) REFERENCES hrms_core.salary_component(tenant_id, id);


--
-- Name: salary_structure_line salary_structure_line_structure_id_tenant_fkey; Type: FK CONSTRAINT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.salary_structure_line
    ADD CONSTRAINT salary_structure_line_structure_id_tenant_fkey FOREIGN KEY (tenant_id, structure_id) REFERENCES hrms_core.salary_structure(tenant_id, id) ON DELETE CASCADE;


--
-- Name: salary_structure_line salary_structure_line_tenant_id_fkey; Type: FK CONSTRAINT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.salary_structure_line
    ADD CONSTRAINT salary_structure_line_tenant_id_fkey FOREIGN KEY (tenant_id) REFERENCES hrms_core.company(id);


--
-- Name: salary_structure salary_structure_tenant_id_fkey; Type: FK CONSTRAINT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.salary_structure
    ADD CONSTRAINT salary_structure_tenant_id_fkey FOREIGN KEY (tenant_id) REFERENCES hrms_core.company(id);


--
-- Name: shift_type shift_type_tenant_id_fkey; Type: FK CONSTRAINT; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_core.shift_type
    ADD CONSTRAINT shift_type_tenant_id_fkey FOREIGN KEY (tenant_id) REFERENCES hrms_core.company(id);


--
-- Name: finance_approval finance_approval_tenant_id_fkey; Type: FK CONSTRAINT; Schema: hrms_security; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_security.finance_approval
    ADD CONSTRAINT finance_approval_tenant_id_fkey FOREIGN KEY (tenant_id) REFERENCES hrms_core.company(id);


--
-- Name: finance_event finance_event_tenant_id_fkey; Type: FK CONSTRAINT; Schema: hrms_security; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_security.finance_event
    ADD CONSTRAINT finance_event_tenant_id_fkey FOREIGN KEY (tenant_id) REFERENCES hrms_core.company(id);


--
-- Name: platform_roles platform_role_user_id_fkey; Type: FK CONSTRAINT; Schema: hrms_security; Owner: hrms_isolation_owner
--

ALTER TABLE ONLY hrms_security.platform_roles
    ADD CONSTRAINT platform_role_user_id_fkey FOREIGN KEY (user_id) REFERENCES hrms_core.platform_users(id) ON DELETE CASCADE;


--
-- Name: appraisal; Type: ROW SECURITY; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE hrms_core.appraisal ENABLE ROW LEVEL SECURITY;

--
-- Name: appraisal_cycle; Type: ROW SECURITY; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE hrms_core.appraisal_cycle ENABLE ROW LEVEL SECURITY;

--
-- Name: approval_delegation; Type: ROW SECURITY; Schema: hrms_core; Owner: postgres
--

ALTER TABLE hrms_core.approval_delegation ENABLE ROW LEVEL SECURITY;

--
-- Name: approval_reminder; Type: ROW SECURITY; Schema: hrms_core; Owner: postgres
--

ALTER TABLE hrms_core.approval_reminder ENABLE ROW LEVEL SECURITY;

--
-- Name: attendance; Type: ROW SECURITY; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE hrms_core.attendance ENABLE ROW LEVEL SECURITY;

--
-- Name: audit_log audit_center_read; Type: POLICY; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE POLICY audit_center_read ON hrms_core.audit_log FOR SELECT TO hrms_isolation_audit_reader USING (true);


--
-- Name: audit_log; Type: ROW SECURITY; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE hrms_core.audit_log ENABLE ROW LEVEL SECURITY;

--
-- Name: company_admin_invitation auth_lookup; Type: POLICY; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE POLICY auth_lookup ON hrms_core.company_admin_invitation FOR SELECT TO hrms_isolation_auth_lookup USING (true);


--
-- Name: company_session auth_lookup; Type: POLICY; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE POLICY auth_lookup ON hrms_core.company_session FOR SELECT TO hrms_isolation_auth_lookup USING (true);


--
-- Name: company_user auth_lookup; Type: POLICY; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE POLICY auth_lookup ON hrms_core.company_user FOR SELECT TO hrms_isolation_auth_lookup USING (true);


--
-- Name: branch; Type: ROW SECURITY; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE hrms_core.branch ENABLE ROW LEVEL SECURITY;

--
-- Name: branch branch_record_scope; Type: POLICY; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE POLICY branch_record_scope ON hrms_core.branch AS RESTRICTIVE TO hrms_isolation_app USING (((( SELECT record_access.mode
   FROM hrms_security.record_access() record_access(mode, actor_id, employee_id, department_id)) <> 'branch'::text) OR (id = ( SELECT hrms_security.actor_branch() AS actor_branch))));


--
-- Name: company_access_change; Type: ROW SECURITY; Schema: hrms_core; Owner: postgres
--

ALTER TABLE hrms_core.company_access_change ENABLE ROW LEVEL SECURITY;

--
-- Name: company_access_change company_access_tenant; Type: POLICY; Schema: hrms_core; Owner: postgres
--

CREATE POLICY company_access_tenant ON hrms_core.company_access_change TO hrms_isolation_app USING ((tenant_id = hrms_security.current_tenant())) WITH CHECK ((tenant_id = hrms_security.current_tenant()));


--
-- Name: company_role_access_request company_access_tenant; Type: POLICY; Schema: hrms_core; Owner: postgres
--

CREATE POLICY company_access_tenant ON hrms_core.company_role_access_request TO hrms_isolation_app USING ((tenant_id = hrms_security.current_tenant())) WITH CHECK ((tenant_id = hrms_security.current_tenant()));


--
-- Name: company_admin_invitation; Type: ROW SECURITY; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE hrms_core.company_admin_invitation ENABLE ROW LEVEL SECURITY;

--
-- Name: appraisal company_record_scope; Type: POLICY; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE POLICY company_record_scope ON hrms_core.appraisal AS RESTRICTIVE TO hrms_isolation_app USING (((( SELECT record_access.mode
   FROM hrms_security.record_access() record_access(mode, actor_id, employee_id, department_id)) = 'company'::text) OR ((( SELECT record_access.mode
   FROM hrms_security.record_access() record_access(mode, actor_id, employee_id, department_id)) = ANY (ARRAY['department'::text, 'direct-reports'::text, 'self'::text, 'branch'::text])) AND (employee_id IN ( SELECT hrms_security.visible_employees() AS visible_employees))))) WITH CHECK (((( SELECT record_access.mode
   FROM hrms_security.record_access() record_access(mode, actor_id, employee_id, department_id)) = 'company'::text) OR ((( SELECT record_access.mode
   FROM hrms_security.record_access() record_access(mode, actor_id, employee_id, department_id)) = ANY (ARRAY['department'::text, 'direct-reports'::text, 'self'::text, 'branch'::text])) AND (employee_id IN ( SELECT hrms_security.visible_employees() AS visible_employees)))));


--
-- Name: attendance company_record_scope; Type: POLICY; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE POLICY company_record_scope ON hrms_core.attendance AS RESTRICTIVE TO hrms_isolation_app USING (((( SELECT record_access.mode
   FROM hrms_security.record_access() record_access(mode, actor_id, employee_id, department_id)) = 'company'::text) OR ((( SELECT record_access.mode
   FROM hrms_security.record_access() record_access(mode, actor_id, employee_id, department_id)) = ANY (ARRAY['department'::text, 'direct-reports'::text, 'self'::text, 'branch'::text])) AND (employee_id IN ( SELECT hrms_security.visible_employees() AS visible_employees))))) WITH CHECK (((( SELECT record_access.mode
   FROM hrms_security.record_access() record_access(mode, actor_id, employee_id, department_id)) = 'company'::text) OR ((( SELECT record_access.mode
   FROM hrms_security.record_access() record_access(mode, actor_id, employee_id, department_id)) = ANY (ARRAY['department'::text, 'direct-reports'::text, 'self'::text, 'branch'::text])) AND (employee_id IN ( SELECT hrms_security.visible_employees() AS visible_employees)))));


--
-- Name: company_user company_record_scope; Type: POLICY; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE POLICY company_record_scope ON hrms_core.company_user AS RESTRICTIVE TO hrms_isolation_app USING (((( SELECT record_access.mode
   FROM hrms_security.record_access() record_access(mode, actor_id, employee_id, department_id)) = 'company'::text) OR ((( SELECT record_access.mode
   FROM hrms_security.record_access() record_access(mode, actor_id, employee_id, department_id)) = ANY (ARRAY['department'::text, 'direct-reports'::text, 'self'::text, 'branch'::text])) AND ((id = ( SELECT record_access.actor_id
   FROM hrms_security.record_access() record_access(mode, actor_id, employee_id, department_id))) OR (employee_id IN ( SELECT hrms_security.visible_employees() AS visible_employees)))))) WITH CHECK (((( SELECT record_access.mode
   FROM hrms_security.record_access() record_access(mode, actor_id, employee_id, department_id)) = 'company'::text) OR ((( SELECT record_access.mode
   FROM hrms_security.record_access() record_access(mode, actor_id, employee_id, department_id)) = ANY (ARRAY['department'::text, 'direct-reports'::text, 'self'::text, 'branch'::text])) AND ((id = ( SELECT record_access.actor_id
   FROM hrms_security.record_access() record_access(mode, actor_id, employee_id, department_id))) OR (employee_id IN ( SELECT hrms_security.visible_employees() AS visible_employees))))));


--
-- Name: department company_record_scope; Type: POLICY; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE POLICY company_record_scope ON hrms_core.department AS RESTRICTIVE TO hrms_isolation_app USING (((( SELECT record_access.mode
   FROM hrms_security.record_access() record_access(mode, actor_id, employee_id, department_id)) = 'company'::text) OR ((( SELECT record_access.mode
   FROM hrms_security.record_access() record_access(mode, actor_id, employee_id, department_id)) = ANY (ARRAY['department'::text, 'direct-reports'::text, 'self'::text, 'branch'::text])) AND (id IN ( SELECT employee.department_id
   FROM hrms_core.employee))))) WITH CHECK (((( SELECT record_access.mode
   FROM hrms_security.record_access() record_access(mode, actor_id, employee_id, department_id)) = 'company'::text) OR ((( SELECT record_access.mode
   FROM hrms_security.record_access() record_access(mode, actor_id, employee_id, department_id)) = ANY (ARRAY['department'::text, 'direct-reports'::text, 'self'::text, 'branch'::text])) AND (id IN ( SELECT employee.department_id
   FROM hrms_core.employee)))));


--
-- Name: employee company_record_scope; Type: POLICY; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE POLICY company_record_scope ON hrms_core.employee AS RESTRICTIVE TO hrms_isolation_app USING (((( SELECT record_access.mode
   FROM hrms_security.record_access() record_access(mode, actor_id, employee_id, department_id)) = 'company'::text) OR ((( SELECT record_access.mode
   FROM hrms_security.record_access() record_access(mode, actor_id, employee_id, department_id)) = ANY (ARRAY['department'::text, 'direct-reports'::text, 'self'::text, 'branch'::text])) AND ((id = ( SELECT record_access.employee_id
   FROM hrms_security.record_access() record_access(mode, actor_id, employee_id, department_id))) OR ((( SELECT record_access.mode
   FROM hrms_security.record_access() record_access(mode, actor_id, employee_id, department_id)) = 'department'::text) AND (department_id = ( SELECT record_access.department_id
   FROM hrms_security.record_access() record_access(mode, actor_id, employee_id, department_id)))) OR ((( SELECT record_access.mode
   FROM hrms_security.record_access() record_access(mode, actor_id, employee_id, department_id)) = 'direct-reports'::text) AND (reports_to_id = ( SELECT record_access.employee_id
   FROM hrms_security.record_access() record_access(mode, actor_id, employee_id, department_id)))))) OR ((( SELECT record_access.mode
   FROM hrms_security.record_access() record_access(mode, actor_id, employee_id, department_id)) = 'branch'::text) AND (branch_id = ( SELECT hrms_security.actor_branch() AS actor_branch))))) WITH CHECK (((( SELECT record_access.mode
   FROM hrms_security.record_access() record_access(mode, actor_id, employee_id, department_id)) = 'company'::text) OR ((( SELECT record_access.mode
   FROM hrms_security.record_access() record_access(mode, actor_id, employee_id, department_id)) = ANY (ARRAY['department'::text, 'direct-reports'::text, 'self'::text, 'branch'::text])) AND ((id = ( SELECT record_access.employee_id
   FROM hrms_security.record_access() record_access(mode, actor_id, employee_id, department_id))) OR ((( SELECT record_access.mode
   FROM hrms_security.record_access() record_access(mode, actor_id, employee_id, department_id)) = 'department'::text) AND (department_id = ( SELECT record_access.department_id
   FROM hrms_security.record_access() record_access(mode, actor_id, employee_id, department_id)))) OR ((( SELECT record_access.mode
   FROM hrms_security.record_access() record_access(mode, actor_id, employee_id, department_id)) = 'direct-reports'::text) AND (reports_to_id = ( SELECT record_access.employee_id
   FROM hrms_security.record_access() record_access(mode, actor_id, employee_id, department_id))))))));


--
-- Name: employee_advance company_record_scope; Type: POLICY; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE POLICY company_record_scope ON hrms_core.employee_advance AS RESTRICTIVE TO hrms_isolation_app USING (((( SELECT record_access.mode
   FROM hrms_security.record_access() record_access(mode, actor_id, employee_id, department_id)) = 'company'::text) OR ((( SELECT record_access.mode
   FROM hrms_security.record_access() record_access(mode, actor_id, employee_id, department_id)) = ANY (ARRAY['department'::text, 'direct-reports'::text, 'self'::text, 'branch'::text])) AND (employee_id IN ( SELECT hrms_security.visible_employees() AS visible_employees))))) WITH CHECK (((( SELECT record_access.mode
   FROM hrms_security.record_access() record_access(mode, actor_id, employee_id, department_id)) = 'company'::text) OR ((( SELECT record_access.mode
   FROM hrms_security.record_access() record_access(mode, actor_id, employee_id, department_id)) = ANY (ARRAY['department'::text, 'direct-reports'::text, 'self'::text, 'branch'::text])) AND (employee_id IN ( SELECT hrms_security.visible_employees() AS visible_employees)))));


--
-- Name: expense_claim company_record_scope; Type: POLICY; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE POLICY company_record_scope ON hrms_core.expense_claim AS RESTRICTIVE TO hrms_isolation_app USING (((( SELECT record_access.mode
   FROM hrms_security.record_access() record_access(mode, actor_id, employee_id, department_id)) = 'company'::text) OR ((( SELECT record_access.mode
   FROM hrms_security.record_access() record_access(mode, actor_id, employee_id, department_id)) = ANY (ARRAY['department'::text, 'direct-reports'::text, 'self'::text, 'branch'::text])) AND (employee_id IN ( SELECT hrms_security.visible_employees() AS visible_employees))))) WITH CHECK (((( SELECT record_access.mode
   FROM hrms_security.record_access() record_access(mode, actor_id, employee_id, department_id)) = 'company'::text) OR ((( SELECT record_access.mode
   FROM hrms_security.record_access() record_access(mode, actor_id, employee_id, department_id)) = ANY (ARRAY['department'::text, 'direct-reports'::text, 'self'::text, 'branch'::text])) AND (employee_id IN ( SELECT hrms_security.visible_employees() AS visible_employees)))));


--
-- Name: expense_claim_line company_record_scope; Type: POLICY; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE POLICY company_record_scope ON hrms_core.expense_claim_line AS RESTRICTIVE TO hrms_isolation_app USING (((( SELECT record_access.mode
   FROM hrms_security.record_access() record_access(mode, actor_id, employee_id, department_id)) = 'company'::text) OR ((( SELECT record_access.mode
   FROM hrms_security.record_access() record_access(mode, actor_id, employee_id, department_id)) = ANY (ARRAY['department'::text, 'direct-reports'::text, 'self'::text, 'branch'::text])) AND (claim_id IN ( SELECT expense_claim.id
   FROM hrms_core.expense_claim))))) WITH CHECK (((( SELECT record_access.mode
   FROM hrms_security.record_access() record_access(mode, actor_id, employee_id, department_id)) = 'company'::text) OR ((( SELECT record_access.mode
   FROM hrms_security.record_access() record_access(mode, actor_id, employee_id, department_id)) = ANY (ARRAY['department'::text, 'direct-reports'::text, 'self'::text, 'branch'::text])) AND (claim_id IN ( SELECT expense_claim.id
   FROM hrms_core.expense_claim)))));


--
-- Name: goal company_record_scope; Type: POLICY; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE POLICY company_record_scope ON hrms_core.goal AS RESTRICTIVE TO hrms_isolation_app USING (((( SELECT record_access.mode
   FROM hrms_security.record_access() record_access(mode, actor_id, employee_id, department_id)) = 'company'::text) OR ((( SELECT record_access.mode
   FROM hrms_security.record_access() record_access(mode, actor_id, employee_id, department_id)) = ANY (ARRAY['department'::text, 'direct-reports'::text, 'self'::text, 'branch'::text])) AND (employee_id IN ( SELECT hrms_security.visible_employees() AS visible_employees))))) WITH CHECK (((( SELECT record_access.mode
   FROM hrms_security.record_access() record_access(mode, actor_id, employee_id, department_id)) = 'company'::text) OR ((( SELECT record_access.mode
   FROM hrms_security.record_access() record_access(mode, actor_id, employee_id, department_id)) = ANY (ARRAY['department'::text, 'direct-reports'::text, 'self'::text, 'branch'::text])) AND (employee_id IN ( SELECT hrms_security.visible_employees() AS visible_employees)))));


--
-- Name: interview company_record_scope; Type: POLICY; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE POLICY company_record_scope ON hrms_core.interview AS RESTRICTIVE TO hrms_isolation_app USING (((( SELECT record_access.mode
   FROM hrms_security.record_access() record_access(mode, actor_id, employee_id, department_id)) = 'company'::text) OR ((( SELECT record_access.mode
   FROM hrms_security.record_access() record_access(mode, actor_id, employee_id, department_id)) = ANY (ARRAY['department'::text, 'direct-reports'::text, 'self'::text, 'branch'::text])) AND false))) WITH CHECK (((( SELECT record_access.mode
   FROM hrms_security.record_access() record_access(mode, actor_id, employee_id, department_id)) = 'company'::text) OR ((( SELECT record_access.mode
   FROM hrms_security.record_access() record_access(mode, actor_id, employee_id, department_id)) = ANY (ARRAY['department'::text, 'direct-reports'::text, 'self'::text, 'branch'::text])) AND false)));


--
-- Name: job_applicant company_record_scope; Type: POLICY; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE POLICY company_record_scope ON hrms_core.job_applicant AS RESTRICTIVE TO hrms_isolation_app USING (((( SELECT record_access.mode
   FROM hrms_security.record_access() record_access(mode, actor_id, employee_id, department_id)) = 'company'::text) OR ((( SELECT record_access.mode
   FROM hrms_security.record_access() record_access(mode, actor_id, employee_id, department_id)) = ANY (ARRAY['department'::text, 'direct-reports'::text, 'self'::text, 'branch'::text])) AND false))) WITH CHECK (((( SELECT record_access.mode
   FROM hrms_security.record_access() record_access(mode, actor_id, employee_id, department_id)) = 'company'::text) OR ((( SELECT record_access.mode
   FROM hrms_security.record_access() record_access(mode, actor_id, employee_id, department_id)) = ANY (ARRAY['department'::text, 'direct-reports'::text, 'self'::text, 'branch'::text])) AND false)));


--
-- Name: job_opening company_record_scope; Type: POLICY; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE POLICY company_record_scope ON hrms_core.job_opening AS RESTRICTIVE TO hrms_isolation_app USING (((( SELECT record_access.mode
   FROM hrms_security.record_access() record_access(mode, actor_id, employee_id, department_id)) = 'company'::text) OR ((( SELECT record_access.mode
   FROM hrms_security.record_access() record_access(mode, actor_id, employee_id, department_id)) = ANY (ARRAY['department'::text, 'direct-reports'::text, 'self'::text, 'branch'::text])) AND false))) WITH CHECK (((( SELECT record_access.mode
   FROM hrms_security.record_access() record_access(mode, actor_id, employee_id, department_id)) = 'company'::text) OR ((( SELECT record_access.mode
   FROM hrms_security.record_access() record_access(mode, actor_id, employee_id, department_id)) = ANY (ARRAY['department'::text, 'direct-reports'::text, 'self'::text, 'branch'::text])) AND false)));


--
-- Name: leave_allocation company_record_scope; Type: POLICY; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE POLICY company_record_scope ON hrms_core.leave_allocation AS RESTRICTIVE TO hrms_isolation_app USING (((( SELECT record_access.mode
   FROM hrms_security.record_access() record_access(mode, actor_id, employee_id, department_id)) = 'company'::text) OR ((( SELECT record_access.mode
   FROM hrms_security.record_access() record_access(mode, actor_id, employee_id, department_id)) = ANY (ARRAY['department'::text, 'direct-reports'::text, 'self'::text, 'branch'::text])) AND (employee_id IN ( SELECT hrms_security.visible_employees() AS visible_employees))))) WITH CHECK (((( SELECT record_access.mode
   FROM hrms_security.record_access() record_access(mode, actor_id, employee_id, department_id)) = 'company'::text) OR ((( SELECT record_access.mode
   FROM hrms_security.record_access() record_access(mode, actor_id, employee_id, department_id)) = ANY (ARRAY['department'::text, 'direct-reports'::text, 'self'::text, 'branch'::text])) AND (employee_id IN ( SELECT hrms_security.visible_employees() AS visible_employees)))));


--
-- Name: leave_application company_record_scope; Type: POLICY; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE POLICY company_record_scope ON hrms_core.leave_application AS RESTRICTIVE TO hrms_isolation_app USING (((( SELECT record_access.mode
   FROM hrms_security.record_access() record_access(mode, actor_id, employee_id, department_id)) = 'company'::text) OR ((( SELECT record_access.mode
   FROM hrms_security.record_access() record_access(mode, actor_id, employee_id, department_id)) = ANY (ARRAY['department'::text, 'direct-reports'::text, 'self'::text, 'branch'::text])) AND (employee_id IN ( SELECT hrms_security.visible_employees() AS visible_employees))))) WITH CHECK (((( SELECT record_access.mode
   FROM hrms_security.record_access() record_access(mode, actor_id, employee_id, department_id)) = 'company'::text) OR ((( SELECT record_access.mode
   FROM hrms_security.record_access() record_access(mode, actor_id, employee_id, department_id)) = ANY (ARRAY['department'::text, 'direct-reports'::text, 'self'::text, 'branch'::text])) AND (employee_id IN ( SELECT hrms_security.visible_employees() AS visible_employees)))));


--
-- Name: payroll_run company_record_scope; Type: POLICY; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE POLICY company_record_scope ON hrms_core.payroll_run AS RESTRICTIVE TO hrms_isolation_app USING (((( SELECT record_access.mode
   FROM hrms_security.record_access() record_access(mode, actor_id, employee_id, department_id)) = 'company'::text) OR ((( SELECT record_access.mode
   FROM hrms_security.record_access() record_access(mode, actor_id, employee_id, department_id)) = ANY (ARRAY['department'::text, 'direct-reports'::text, 'self'::text, 'branch'::text])) AND false))) WITH CHECK (((( SELECT record_access.mode
   FROM hrms_security.record_access() record_access(mode, actor_id, employee_id, department_id)) = 'company'::text) OR ((( SELECT record_access.mode
   FROM hrms_security.record_access() record_access(mode, actor_id, employee_id, department_id)) = ANY (ARRAY['department'::text, 'direct-reports'::text, 'self'::text, 'branch'::text])) AND false)));


--
-- Name: salary_assignment company_record_scope; Type: POLICY; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE POLICY company_record_scope ON hrms_core.salary_assignment AS RESTRICTIVE TO hrms_isolation_app USING (((( SELECT record_access.mode
   FROM hrms_security.record_access() record_access(mode, actor_id, employee_id, department_id)) = 'company'::text) OR ((( SELECT record_access.mode
   FROM hrms_security.record_access() record_access(mode, actor_id, employee_id, department_id)) = ANY (ARRAY['department'::text, 'direct-reports'::text, 'self'::text, 'branch'::text])) AND false))) WITH CHECK (((( SELECT record_access.mode
   FROM hrms_security.record_access() record_access(mode, actor_id, employee_id, department_id)) = 'company'::text) OR ((( SELECT record_access.mode
   FROM hrms_security.record_access() record_access(mode, actor_id, employee_id, department_id)) = ANY (ARRAY['department'::text, 'direct-reports'::text, 'self'::text, 'branch'::text])) AND false)));


--
-- Name: salary_component company_record_scope; Type: POLICY; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE POLICY company_record_scope ON hrms_core.salary_component AS RESTRICTIVE TO hrms_isolation_app USING (((( SELECT record_access.mode
   FROM hrms_security.record_access() record_access(mode, actor_id, employee_id, department_id)) = 'company'::text) OR ((( SELECT record_access.mode
   FROM hrms_security.record_access() record_access(mode, actor_id, employee_id, department_id)) = ANY (ARRAY['department'::text, 'direct-reports'::text, 'self'::text, 'branch'::text])) AND false))) WITH CHECK (((( SELECT record_access.mode
   FROM hrms_security.record_access() record_access(mode, actor_id, employee_id, department_id)) = 'company'::text) OR ((( SELECT record_access.mode
   FROM hrms_security.record_access() record_access(mode, actor_id, employee_id, department_id)) = ANY (ARRAY['department'::text, 'direct-reports'::text, 'self'::text, 'branch'::text])) AND false)));


--
-- Name: salary_slip company_record_scope; Type: POLICY; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE POLICY company_record_scope ON hrms_core.salary_slip AS RESTRICTIVE TO hrms_isolation_app USING (((( SELECT record_access.mode
   FROM hrms_security.record_access() record_access(mode, actor_id, employee_id, department_id)) = 'company'::text) OR ((( SELECT record_access.mode
   FROM hrms_security.record_access() record_access(mode, actor_id, employee_id, department_id)) = ANY (ARRAY['department'::text, 'direct-reports'::text, 'self'::text, 'branch'::text])) AND (employee_id = ( SELECT record_access.employee_id
   FROM hrms_security.record_access() record_access(mode, actor_id, employee_id, department_id)))))) WITH CHECK (((( SELECT record_access.mode
   FROM hrms_security.record_access() record_access(mode, actor_id, employee_id, department_id)) = 'company'::text) OR ((( SELECT record_access.mode
   FROM hrms_security.record_access() record_access(mode, actor_id, employee_id, department_id)) = ANY (ARRAY['department'::text, 'direct-reports'::text, 'self'::text, 'branch'::text])) AND (employee_id = ( SELECT record_access.employee_id
   FROM hrms_security.record_access() record_access(mode, actor_id, employee_id, department_id))))));


--
-- Name: salary_slip_line company_record_scope; Type: POLICY; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE POLICY company_record_scope ON hrms_core.salary_slip_line AS RESTRICTIVE TO hrms_isolation_app USING (((( SELECT record_access.mode
   FROM hrms_security.record_access() record_access(mode, actor_id, employee_id, department_id)) = 'company'::text) OR ((( SELECT record_access.mode
   FROM hrms_security.record_access() record_access(mode, actor_id, employee_id, department_id)) = ANY (ARRAY['department'::text, 'direct-reports'::text, 'self'::text, 'branch'::text])) AND (slip_id IN ( SELECT salary_slip.id
   FROM hrms_core.salary_slip))))) WITH CHECK (((( SELECT record_access.mode
   FROM hrms_security.record_access() record_access(mode, actor_id, employee_id, department_id)) = 'company'::text) OR ((( SELECT record_access.mode
   FROM hrms_security.record_access() record_access(mode, actor_id, employee_id, department_id)) = ANY (ARRAY['department'::text, 'direct-reports'::text, 'self'::text, 'branch'::text])) AND (slip_id IN ( SELECT salary_slip.id
   FROM hrms_core.salary_slip)))));


--
-- Name: salary_structure company_record_scope; Type: POLICY; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE POLICY company_record_scope ON hrms_core.salary_structure AS RESTRICTIVE TO hrms_isolation_app USING (((( SELECT record_access.mode
   FROM hrms_security.record_access() record_access(mode, actor_id, employee_id, department_id)) = 'company'::text) OR ((( SELECT record_access.mode
   FROM hrms_security.record_access() record_access(mode, actor_id, employee_id, department_id)) = ANY (ARRAY['department'::text, 'direct-reports'::text, 'self'::text, 'branch'::text])) AND false))) WITH CHECK (((( SELECT record_access.mode
   FROM hrms_security.record_access() record_access(mode, actor_id, employee_id, department_id)) = 'company'::text) OR ((( SELECT record_access.mode
   FROM hrms_security.record_access() record_access(mode, actor_id, employee_id, department_id)) = ANY (ARRAY['department'::text, 'direct-reports'::text, 'self'::text, 'branch'::text])) AND false)));


--
-- Name: salary_structure_line company_record_scope; Type: POLICY; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE POLICY company_record_scope ON hrms_core.salary_structure_line AS RESTRICTIVE TO hrms_isolation_app USING (((( SELECT record_access.mode
   FROM hrms_security.record_access() record_access(mode, actor_id, employee_id, department_id)) = 'company'::text) OR ((( SELECT record_access.mode
   FROM hrms_security.record_access() record_access(mode, actor_id, employee_id, department_id)) = ANY (ARRAY['department'::text, 'direct-reports'::text, 'self'::text, 'branch'::text])) AND false))) WITH CHECK (((( SELECT record_access.mode
   FROM hrms_security.record_access() record_access(mode, actor_id, employee_id, department_id)) = 'company'::text) OR ((( SELECT record_access.mode
   FROM hrms_security.record_access() record_access(mode, actor_id, employee_id, department_id)) = ANY (ARRAY['department'::text, 'direct-reports'::text, 'self'::text, 'branch'::text])) AND false)));


--
-- Name: company_role_access_request; Type: ROW SECURITY; Schema: hrms_core; Owner: postgres
--

ALTER TABLE hrms_core.company_role_access_request ENABLE ROW LEVEL SECURITY;

--
-- Name: company_session; Type: ROW SECURITY; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE hrms_core.company_session ENABLE ROW LEVEL SECURITY;

--
-- Name: company_user; Type: ROW SECURITY; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE hrms_core.company_user ENABLE ROW LEVEL SECURITY;

--
-- Name: department; Type: ROW SECURITY; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE hrms_core.department ENABLE ROW LEVEL SECURITY;

--
-- Name: designation; Type: ROW SECURITY; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE hrms_core.designation ENABLE ROW LEVEL SECURITY;

--
-- Name: employee; Type: ROW SECURITY; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE hrms_core.employee ENABLE ROW LEVEL SECURITY;

--
-- Name: employee_advance; Type: ROW SECURITY; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE hrms_core.employee_advance ENABLE ROW LEVEL SECURITY;

--
-- Name: employee_lifecycle; Type: ROW SECURITY; Schema: hrms_core; Owner: postgres
--

ALTER TABLE hrms_core.employee_lifecycle ENABLE ROW LEVEL SECURITY;

--
-- Name: employee_lifecycle_task; Type: ROW SECURITY; Schema: hrms_core; Owner: postgres
--

ALTER TABLE hrms_core.employee_lifecycle_task ENABLE ROW LEVEL SECURITY;

--
-- Name: expense_claim; Type: ROW SECURITY; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE hrms_core.expense_claim ENABLE ROW LEVEL SECURITY;

--
-- Name: expense_claim_line; Type: ROW SECURITY; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE hrms_core.expense_claim_line ENABLE ROW LEVEL SECURITY;

--
-- Name: expense_type; Type: ROW SECURITY; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE hrms_core.expense_type ENABLE ROW LEVEL SECURITY;

--
-- Name: goal; Type: ROW SECURITY; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE hrms_core.goal ENABLE ROW LEVEL SECURITY;

--
-- Name: holiday; Type: ROW SECURITY; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE hrms_core.holiday ENABLE ROW LEVEL SECURITY;

--
-- Name: holiday_list; Type: ROW SECURITY; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE hrms_core.holiday_list ENABLE ROW LEVEL SECURITY;

--
-- Name: interview; Type: ROW SECURITY; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE hrms_core.interview ENABLE ROW LEVEL SECURITY;

--
-- Name: job_applicant; Type: ROW SECURITY; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE hrms_core.job_applicant ENABLE ROW LEVEL SECURITY;

--
-- Name: job_opening; Type: ROW SECURITY; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE hrms_core.job_opening ENABLE ROW LEVEL SECURITY;

--
-- Name: leave_allocation; Type: ROW SECURITY; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE hrms_core.leave_allocation ENABLE ROW LEVEL SECURITY;

--
-- Name: leave_application; Type: ROW SECURITY; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE hrms_core.leave_application ENABLE ROW LEVEL SECURITY;

--
-- Name: leave_type; Type: ROW SECURITY; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE hrms_core.leave_type ENABLE ROW LEVEL SECURITY;

--
-- Name: notification; Type: ROW SECURITY; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE hrms_core.notification ENABLE ROW LEVEL SECURITY;

--
-- Name: payroll_run; Type: ROW SECURITY; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE hrms_core.payroll_run ENABLE ROW LEVEL SECURITY;

--
-- Name: attendance platform_metrics_read; Type: POLICY; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE POLICY platform_metrics_read ON hrms_core.attendance FOR SELECT TO hrms_isolation_metrics USING (true);


--
-- Name: company_admin_invitation platform_metrics_read; Type: POLICY; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE POLICY platform_metrics_read ON hrms_core.company_admin_invitation FOR SELECT TO hrms_isolation_metrics USING (true);


--
-- Name: department platform_metrics_read; Type: POLICY; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE POLICY platform_metrics_read ON hrms_core.department FOR SELECT TO hrms_isolation_metrics USING (true);


--
-- Name: employee platform_metrics_read; Type: POLICY; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE POLICY platform_metrics_read ON hrms_core.employee FOR SELECT TO hrms_isolation_metrics USING (true);


--
-- Name: job_applicant platform_metrics_read; Type: POLICY; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE POLICY platform_metrics_read ON hrms_core.job_applicant FOR SELECT TO hrms_isolation_metrics USING (true);


--
-- Name: job_opening platform_metrics_read; Type: POLICY; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE POLICY platform_metrics_read ON hrms_core.job_opening FOR SELECT TO hrms_isolation_metrics USING (true);


--
-- Name: leave_application platform_metrics_read; Type: POLICY; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE POLICY platform_metrics_read ON hrms_core.leave_application FOR SELECT TO hrms_isolation_metrics USING (true);


--
-- Name: notification platform_metrics_read; Type: POLICY; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE POLICY platform_metrics_read ON hrms_core.notification FOR SELECT TO hrms_isolation_metrics USING (true);


--
-- Name: payroll_run platform_metrics_read; Type: POLICY; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE POLICY platform_metrics_read ON hrms_core.payroll_run FOR SELECT TO hrms_isolation_metrics USING (true);


--
-- Name: employee record_scope_lookup; Type: POLICY; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE POLICY record_scope_lookup ON hrms_core.employee FOR SELECT TO hrms_isolation_auth_lookup USING (true);


--
-- Name: role_permission record_scope_lookup; Type: POLICY; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE POLICY record_scope_lookup ON hrms_core.role_permission FOR SELECT TO hrms_isolation_auth_lookup USING (true);


--
-- Name: role; Type: ROW SECURITY; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE hrms_core.role ENABLE ROW LEVEL SECURITY;

--
-- Name: role_permission; Type: ROW SECURITY; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE hrms_core.role_permission ENABLE ROW LEVEL SECURITY;

--
-- Name: salary_assignment; Type: ROW SECURITY; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE hrms_core.salary_assignment ENABLE ROW LEVEL SECURITY;

--
-- Name: salary_component; Type: ROW SECURITY; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE hrms_core.salary_component ENABLE ROW LEVEL SECURITY;

--
-- Name: salary_slip; Type: ROW SECURITY; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE hrms_core.salary_slip ENABLE ROW LEVEL SECURITY;

--
-- Name: salary_slip_line; Type: ROW SECURITY; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE hrms_core.salary_slip_line ENABLE ROW LEVEL SECURITY;

--
-- Name: salary_structure; Type: ROW SECURITY; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE hrms_core.salary_structure ENABLE ROW LEVEL SECURITY;

--
-- Name: salary_structure_line; Type: ROW SECURITY; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE hrms_core.salary_structure_line ENABLE ROW LEVEL SECURITY;

--
-- Name: shift_type; Type: ROW SECURITY; Schema: hrms_core; Owner: hrms_isolation_owner
--

ALTER TABLE hrms_core.shift_type ENABLE ROW LEVEL SECURITY;

--
-- Name: appraisal tenant_rows; Type: POLICY; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE POLICY tenant_rows ON hrms_core.appraisal TO hrms_isolation_app USING ((tenant_id = ( SELECT hrms_security.current_tenant() AS current_tenant))) WITH CHECK ((tenant_id = ( SELECT hrms_security.current_tenant() AS current_tenant)));


--
-- Name: appraisal_cycle tenant_rows; Type: POLICY; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE POLICY tenant_rows ON hrms_core.appraisal_cycle TO hrms_isolation_app USING ((tenant_id = ( SELECT hrms_security.current_tenant() AS current_tenant))) WITH CHECK ((tenant_id = ( SELECT hrms_security.current_tenant() AS current_tenant)));


--
-- Name: attendance tenant_rows; Type: POLICY; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE POLICY tenant_rows ON hrms_core.attendance TO hrms_isolation_app USING ((tenant_id = ( SELECT hrms_security.current_tenant() AS current_tenant))) WITH CHECK ((tenant_id = ( SELECT hrms_security.current_tenant() AS current_tenant)));


--
-- Name: audit_log tenant_rows; Type: POLICY; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE POLICY tenant_rows ON hrms_core.audit_log TO hrms_isolation_app USING ((tenant_id = ( SELECT hrms_security.current_tenant() AS current_tenant))) WITH CHECK ((tenant_id = ( SELECT hrms_security.current_tenant() AS current_tenant)));


--
-- Name: branch tenant_rows; Type: POLICY; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE POLICY tenant_rows ON hrms_core.branch TO hrms_isolation_app USING ((tenant_id = ( SELECT hrms_security.current_tenant() AS current_tenant))) WITH CHECK ((tenant_id = ( SELECT hrms_security.current_tenant() AS current_tenant)));


--
-- Name: company_admin_invitation tenant_rows; Type: POLICY; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE POLICY tenant_rows ON hrms_core.company_admin_invitation TO hrms_isolation_app USING ((tenant_id = ( SELECT hrms_security.current_tenant() AS current_tenant))) WITH CHECK ((tenant_id = ( SELECT hrms_security.current_tenant() AS current_tenant)));


--
-- Name: company_session tenant_rows; Type: POLICY; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE POLICY tenant_rows ON hrms_core.company_session TO hrms_isolation_app USING ((tenant_id = ( SELECT hrms_security.current_tenant() AS current_tenant))) WITH CHECK ((tenant_id = ( SELECT hrms_security.current_tenant() AS current_tenant)));


--
-- Name: company_user tenant_rows; Type: POLICY; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE POLICY tenant_rows ON hrms_core.company_user TO hrms_isolation_app USING ((tenant_id = ( SELECT hrms_security.current_tenant() AS current_tenant))) WITH CHECK ((tenant_id = ( SELECT hrms_security.current_tenant() AS current_tenant)));


--
-- Name: department tenant_rows; Type: POLICY; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE POLICY tenant_rows ON hrms_core.department TO hrms_isolation_app USING ((tenant_id = ( SELECT hrms_security.current_tenant() AS current_tenant))) WITH CHECK ((tenant_id = ( SELECT hrms_security.current_tenant() AS current_tenant)));


--
-- Name: designation tenant_rows; Type: POLICY; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE POLICY tenant_rows ON hrms_core.designation TO hrms_isolation_app USING ((tenant_id = ( SELECT hrms_security.current_tenant() AS current_tenant))) WITH CHECK ((tenant_id = ( SELECT hrms_security.current_tenant() AS current_tenant)));


--
-- Name: employee tenant_rows; Type: POLICY; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE POLICY tenant_rows ON hrms_core.employee TO hrms_isolation_app USING ((tenant_id = ( SELECT hrms_security.current_tenant() AS current_tenant))) WITH CHECK ((tenant_id = ( SELECT hrms_security.current_tenant() AS current_tenant)));


--
-- Name: employee_advance tenant_rows; Type: POLICY; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE POLICY tenant_rows ON hrms_core.employee_advance TO hrms_isolation_app USING ((tenant_id = ( SELECT hrms_security.current_tenant() AS current_tenant))) WITH CHECK ((tenant_id = ( SELECT hrms_security.current_tenant() AS current_tenant)));


--
-- Name: expense_claim tenant_rows; Type: POLICY; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE POLICY tenant_rows ON hrms_core.expense_claim TO hrms_isolation_app USING ((tenant_id = ( SELECT hrms_security.current_tenant() AS current_tenant))) WITH CHECK ((tenant_id = ( SELECT hrms_security.current_tenant() AS current_tenant)));


--
-- Name: expense_claim_line tenant_rows; Type: POLICY; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE POLICY tenant_rows ON hrms_core.expense_claim_line TO hrms_isolation_app USING ((tenant_id = ( SELECT hrms_security.current_tenant() AS current_tenant))) WITH CHECK ((tenant_id = ( SELECT hrms_security.current_tenant() AS current_tenant)));


--
-- Name: expense_type tenant_rows; Type: POLICY; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE POLICY tenant_rows ON hrms_core.expense_type TO hrms_isolation_app USING ((tenant_id = ( SELECT hrms_security.current_tenant() AS current_tenant))) WITH CHECK ((tenant_id = ( SELECT hrms_security.current_tenant() AS current_tenant)));


--
-- Name: goal tenant_rows; Type: POLICY; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE POLICY tenant_rows ON hrms_core.goal TO hrms_isolation_app USING ((tenant_id = ( SELECT hrms_security.current_tenant() AS current_tenant))) WITH CHECK ((tenant_id = ( SELECT hrms_security.current_tenant() AS current_tenant)));


--
-- Name: holiday tenant_rows; Type: POLICY; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE POLICY tenant_rows ON hrms_core.holiday TO hrms_isolation_app USING ((tenant_id = ( SELECT hrms_security.current_tenant() AS current_tenant))) WITH CHECK ((tenant_id = ( SELECT hrms_security.current_tenant() AS current_tenant)));


--
-- Name: holiday_list tenant_rows; Type: POLICY; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE POLICY tenant_rows ON hrms_core.holiday_list TO hrms_isolation_app USING ((tenant_id = ( SELECT hrms_security.current_tenant() AS current_tenant))) WITH CHECK ((tenant_id = ( SELECT hrms_security.current_tenant() AS current_tenant)));


--
-- Name: interview tenant_rows; Type: POLICY; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE POLICY tenant_rows ON hrms_core.interview TO hrms_isolation_app USING ((tenant_id = ( SELECT hrms_security.current_tenant() AS current_tenant))) WITH CHECK ((tenant_id = ( SELECT hrms_security.current_tenant() AS current_tenant)));


--
-- Name: job_applicant tenant_rows; Type: POLICY; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE POLICY tenant_rows ON hrms_core.job_applicant TO hrms_isolation_app USING ((tenant_id = ( SELECT hrms_security.current_tenant() AS current_tenant))) WITH CHECK ((tenant_id = ( SELECT hrms_security.current_tenant() AS current_tenant)));


--
-- Name: job_opening tenant_rows; Type: POLICY; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE POLICY tenant_rows ON hrms_core.job_opening TO hrms_isolation_app USING ((tenant_id = ( SELECT hrms_security.current_tenant() AS current_tenant))) WITH CHECK ((tenant_id = ( SELECT hrms_security.current_tenant() AS current_tenant)));


--
-- Name: leave_allocation tenant_rows; Type: POLICY; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE POLICY tenant_rows ON hrms_core.leave_allocation TO hrms_isolation_app USING ((tenant_id = ( SELECT hrms_security.current_tenant() AS current_tenant))) WITH CHECK ((tenant_id = ( SELECT hrms_security.current_tenant() AS current_tenant)));


--
-- Name: leave_application tenant_rows; Type: POLICY; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE POLICY tenant_rows ON hrms_core.leave_application TO hrms_isolation_app USING ((tenant_id = ( SELECT hrms_security.current_tenant() AS current_tenant))) WITH CHECK ((tenant_id = ( SELECT hrms_security.current_tenant() AS current_tenant)));


--
-- Name: leave_type tenant_rows; Type: POLICY; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE POLICY tenant_rows ON hrms_core.leave_type TO hrms_isolation_app USING ((tenant_id = ( SELECT hrms_security.current_tenant() AS current_tenant))) WITH CHECK ((tenant_id = ( SELECT hrms_security.current_tenant() AS current_tenant)));


--
-- Name: notification tenant_rows; Type: POLICY; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE POLICY tenant_rows ON hrms_core.notification TO hrms_isolation_app USING ((tenant_id = ( SELECT hrms_security.current_tenant() AS current_tenant))) WITH CHECK ((tenant_id = ( SELECT hrms_security.current_tenant() AS current_tenant)));


--
-- Name: payroll_run tenant_rows; Type: POLICY; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE POLICY tenant_rows ON hrms_core.payroll_run TO hrms_isolation_app USING ((tenant_id = ( SELECT hrms_security.current_tenant() AS current_tenant))) WITH CHECK ((tenant_id = ( SELECT hrms_security.current_tenant() AS current_tenant)));


--
-- Name: role tenant_rows; Type: POLICY; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE POLICY tenant_rows ON hrms_core.role TO hrms_isolation_app USING ((tenant_id = ( SELECT hrms_security.current_tenant() AS current_tenant))) WITH CHECK ((tenant_id = ( SELECT hrms_security.current_tenant() AS current_tenant)));


--
-- Name: role_permission tenant_rows; Type: POLICY; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE POLICY tenant_rows ON hrms_core.role_permission TO hrms_isolation_app USING ((tenant_id = ( SELECT hrms_security.current_tenant() AS current_tenant))) WITH CHECK ((tenant_id = ( SELECT hrms_security.current_tenant() AS current_tenant)));


--
-- Name: salary_assignment tenant_rows; Type: POLICY; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE POLICY tenant_rows ON hrms_core.salary_assignment TO hrms_isolation_app USING ((tenant_id = ( SELECT hrms_security.current_tenant() AS current_tenant))) WITH CHECK ((tenant_id = ( SELECT hrms_security.current_tenant() AS current_tenant)));


--
-- Name: salary_component tenant_rows; Type: POLICY; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE POLICY tenant_rows ON hrms_core.salary_component TO hrms_isolation_app USING ((tenant_id = ( SELECT hrms_security.current_tenant() AS current_tenant))) WITH CHECK ((tenant_id = ( SELECT hrms_security.current_tenant() AS current_tenant)));


--
-- Name: salary_slip tenant_rows; Type: POLICY; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE POLICY tenant_rows ON hrms_core.salary_slip TO hrms_isolation_app USING ((tenant_id = ( SELECT hrms_security.current_tenant() AS current_tenant))) WITH CHECK ((tenant_id = ( SELECT hrms_security.current_tenant() AS current_tenant)));


--
-- Name: salary_slip_line tenant_rows; Type: POLICY; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE POLICY tenant_rows ON hrms_core.salary_slip_line TO hrms_isolation_app USING ((tenant_id = ( SELECT hrms_security.current_tenant() AS current_tenant))) WITH CHECK ((tenant_id = ( SELECT hrms_security.current_tenant() AS current_tenant)));


--
-- Name: salary_structure tenant_rows; Type: POLICY; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE POLICY tenant_rows ON hrms_core.salary_structure TO hrms_isolation_app USING ((tenant_id = ( SELECT hrms_security.current_tenant() AS current_tenant))) WITH CHECK ((tenant_id = ( SELECT hrms_security.current_tenant() AS current_tenant)));


--
-- Name: salary_structure_line tenant_rows; Type: POLICY; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE POLICY tenant_rows ON hrms_core.salary_structure_line TO hrms_isolation_app USING ((tenant_id = ( SELECT hrms_security.current_tenant() AS current_tenant))) WITH CHECK ((tenant_id = ( SELECT hrms_security.current_tenant() AS current_tenant)));


--
-- Name: shift_type tenant_rows; Type: POLICY; Schema: hrms_core; Owner: hrms_isolation_owner
--

CREATE POLICY tenant_rows ON hrms_core.shift_type TO hrms_isolation_app USING ((tenant_id = ( SELECT hrms_security.current_tenant() AS current_tenant))) WITH CHECK ((tenant_id = ( SELECT hrms_security.current_tenant() AS current_tenant)));


--
-- Name: approval_delegation workflow_scope; Type: POLICY; Schema: hrms_core; Owner: postgres
--

CREATE POLICY workflow_scope ON hrms_core.approval_delegation TO hrms_isolation_app USING ((tenant_id = hrms_security.current_tenant())) WITH CHECK ((tenant_id = hrms_security.current_tenant()));


--
-- Name: approval_reminder workflow_scope; Type: POLICY; Schema: hrms_core; Owner: postgres
--

CREATE POLICY workflow_scope ON hrms_core.approval_reminder TO hrms_isolation_app USING ((tenant_id = hrms_security.current_tenant())) WITH CHECK ((tenant_id = hrms_security.current_tenant()));


--
-- Name: employee_lifecycle workflow_scope; Type: POLICY; Schema: hrms_core; Owner: postgres
--

CREATE POLICY workflow_scope ON hrms_core.employee_lifecycle TO hrms_isolation_app USING (((tenant_id = hrms_security.current_tenant()) AND (EXISTS ( SELECT
   FROM hrms_core.employee e
  WHERE ((e.id = employee_lifecycle.employee_id) AND (e.tenant_id = hrms_security.current_tenant())))))) WITH CHECK (((tenant_id = hrms_security.current_tenant()) AND (EXISTS ( SELECT
   FROM hrms_core.employee e
  WHERE ((e.id = employee_lifecycle.employee_id) AND (e.tenant_id = hrms_security.current_tenant()))))));


--
-- Name: employee_lifecycle_task workflow_scope; Type: POLICY; Schema: hrms_core; Owner: postgres
--

CREATE POLICY workflow_scope ON hrms_core.employee_lifecycle_task TO hrms_isolation_app USING (((tenant_id = hrms_security.current_tenant()) AND (EXISTS ( SELECT
   FROM hrms_core.employee_lifecycle l
  WHERE ((l.id = employee_lifecycle_task.lifecycle_id) AND (l.tenant_id = hrms_security.current_tenant())))))) WITH CHECK (((tenant_id = hrms_security.current_tenant()) AND (EXISTS ( SELECT
   FROM hrms_core.employee_lifecycle l
  WHERE ((l.id = employee_lifecycle_task.lifecycle_id) AND (l.tenant_id = hrms_security.current_tenant()))))));


--
-- Name: finance_approval audit_center_read; Type: POLICY; Schema: hrms_security; Owner: hrms_isolation_owner
--

CREATE POLICY audit_center_read ON hrms_security.finance_approval FOR SELECT TO hrms_isolation_audit_reader USING (true);


--
-- Name: finance_event audit_center_read; Type: POLICY; Schema: hrms_security; Owner: hrms_isolation_owner
--

CREATE POLICY audit_center_read ON hrms_security.finance_event FOR SELECT TO hrms_isolation_audit_reader USING (true);


--
-- Name: finance_approval; Type: ROW SECURITY; Schema: hrms_security; Owner: hrms_isolation_owner
--

ALTER TABLE hrms_security.finance_approval ENABLE ROW LEVEL SECURITY;

--
-- Name: finance_event; Type: ROW SECURITY; Schema: hrms_security; Owner: hrms_isolation_owner
--

ALTER TABLE hrms_security.finance_event ENABLE ROW LEVEL SECURITY;

--
-- Name: finance_approval finance_tenant; Type: POLICY; Schema: hrms_security; Owner: hrms_isolation_owner
--

CREATE POLICY finance_tenant ON hrms_security.finance_approval TO hrms_isolation_app USING ((tenant_id = ( SELECT hrms_security.current_tenant() AS current_tenant))) WITH CHECK ((tenant_id = ( SELECT hrms_security.current_tenant() AS current_tenant)));


--
-- Name: finance_event finance_tenant; Type: POLICY; Schema: hrms_security; Owner: hrms_isolation_owner
--

CREATE POLICY finance_tenant ON hrms_security.finance_event TO hrms_isolation_app USING ((tenant_id = ( SELECT hrms_security.current_tenant() AS current_tenant))) WITH CHECK ((tenant_id = ( SELECT hrms_security.current_tenant() AS current_tenant)));


--
-- Name: SCHEMA hrms_core; Type: ACL; Schema: -; Owner: pg_database_owner
--

REVOKE USAGE ON SCHEMA hrms_core FROM PUBLIC;
GRANT USAGE ON SCHEMA hrms_core TO hrms_isolation_owner;
GRANT USAGE ON SCHEMA hrms_core TO hrms_isolation_app;
GRANT USAGE ON SCHEMA hrms_core TO hrms_isolation_auth_lookup;
GRANT USAGE ON SCHEMA hrms_core TO hrms_isolation_metrics;
GRANT USAGE ON SCHEMA hrms_core TO hrms_isolation_audit_reader;


--
-- Name: SCHEMA hrms_security; Type: ACL; Schema: -; Owner: hrms_isolation_owner
--

GRANT USAGE ON SCHEMA hrms_security TO hrms_isolation_app;
GRANT USAGE ON SCHEMA hrms_security TO hrms_isolation_auth_lookup;
GRANT USAGE ON SCHEMA hrms_security TO hrms_isolation_metrics;
GRANT USAGE ON SCHEMA hrms_security TO hrms_isolation_audit_reader;


--
-- Name: FUNCTION actor_branch(); Type: ACL; Schema: hrms_security; Owner: hrms_isolation_auth_lookup
--

REVOKE ALL ON FUNCTION hrms_security.actor_branch() FROM PUBLIC;
GRANT ALL ON FUNCTION hrms_security.actor_branch() TO hrms_isolation_app;


--
-- Name: FUNCTION armor(bytea); Type: ACL; Schema: hrms_security; Owner: postgres
--

REVOKE ALL ON FUNCTION hrms_security.armor(bytea) FROM PUBLIC;


--
-- Name: FUNCTION armor(bytea, text[], text[]); Type: ACL; Schema: hrms_security; Owner: postgres
--

REVOKE ALL ON FUNCTION hrms_security.armor(bytea, text[], text[]) FROM PUBLIC;


--
-- Name: FUNCTION audit_center(session_key uuid, actor_key uuid, proof text, from_time timestamp with time zone, until_time timestamp with time zone, company_filter uuid, source_filter text, outcome_filter text, approval_filter uuid, search_filter text, page_start integer); Type: ACL; Schema: hrms_security; Owner: hrms_isolation_audit_reader
--

REVOKE ALL ON FUNCTION hrms_security.audit_center(session_key uuid, actor_key uuid, proof text, from_time timestamp with time zone, until_time timestamp with time zone, company_filter uuid, source_filter text, outcome_filter text, approval_filter uuid, search_filter text, page_start integer) FROM PUBLIC;
GRANT ALL ON FUNCTION hrms_security.audit_center(session_key uuid, actor_key uuid, proof text, from_time timestamp with time zone, until_time timestamp with time zone, company_filter uuid, source_filter text, outcome_filter text, approval_filter uuid, search_filter text, page_start integer) TO hrms_isolation_app;


--
-- Name: FUNCTION control_tower(start_month date, month_count integer, company_filter uuid); Type: ACL; Schema: hrms_security; Owner: hrms_isolation_metrics
--

REVOKE ALL ON FUNCTION hrms_security.control_tower(start_month date, month_count integer, company_filter uuid) FROM PUBLIC;
GRANT ALL ON FUNCTION hrms_security.control_tower(start_month date, month_count integer, company_filter uuid) TO hrms_isolation_app;


--
-- Name: FUNCTION crypt(text, text); Type: ACL; Schema: hrms_security; Owner: postgres
--

REVOKE ALL ON FUNCTION hrms_security.crypt(text, text) FROM PUBLIC;


--
-- Name: FUNCTION current_tenant(); Type: ACL; Schema: hrms_security; Owner: hrms_isolation_owner
--

REVOKE ALL ON FUNCTION hrms_security.current_tenant() FROM PUBLIC;
GRANT ALL ON FUNCTION hrms_security.current_tenant() TO hrms_isolation_app;
GRANT ALL ON FUNCTION hrms_security.current_tenant() TO hrms_isolation_auth_lookup;


--
-- Name: FUNCTION dearmor(text); Type: ACL; Schema: hrms_security; Owner: postgres
--

REVOKE ALL ON FUNCTION hrms_security.dearmor(text) FROM PUBLIC;


--
-- Name: FUNCTION decrypt(bytea, bytea, text); Type: ACL; Schema: hrms_security; Owner: postgres
--

REVOKE ALL ON FUNCTION hrms_security.decrypt(bytea, bytea, text) FROM PUBLIC;


--
-- Name: FUNCTION decrypt_iv(bytea, bytea, bytea, text); Type: ACL; Schema: hrms_security; Owner: postgres
--

REVOKE ALL ON FUNCTION hrms_security.decrypt_iv(bytea, bytea, bytea, text) FROM PUBLIC;


--
-- Name: FUNCTION digest(bytea, text); Type: ACL; Schema: hrms_security; Owner: postgres
--

REVOKE ALL ON FUNCTION hrms_security.digest(bytea, text) FROM PUBLIC;


--
-- Name: FUNCTION digest(text, text); Type: ACL; Schema: hrms_security; Owner: postgres
--

REVOKE ALL ON FUNCTION hrms_security.digest(text, text) FROM PUBLIC;


--
-- Name: FUNCTION encrypt(bytea, bytea, text); Type: ACL; Schema: hrms_security; Owner: postgres
--

REVOKE ALL ON FUNCTION hrms_security.encrypt(bytea, bytea, text) FROM PUBLIC;


--
-- Name: FUNCTION encrypt_iv(bytea, bytea, bytea, text); Type: ACL; Schema: hrms_security; Owner: postgres
--

REVOKE ALL ON FUNCTION hrms_security.encrypt_iv(bytea, bytea, bytea, text) FROM PUBLIC;


--
-- Name: FUNCTION fips_mode(); Type: ACL; Schema: hrms_security; Owner: postgres
--

REVOKE ALL ON FUNCTION hrms_security.fips_mode() FROM PUBLIC;


--
-- Name: FUNCTION gen_random_bytes(integer); Type: ACL; Schema: hrms_security; Owner: postgres
--

REVOKE ALL ON FUNCTION hrms_security.gen_random_bytes(integer) FROM PUBLIC;


--
-- Name: FUNCTION gen_random_uuid(); Type: ACL; Schema: hrms_security; Owner: postgres
--

REVOKE ALL ON FUNCTION hrms_security.gen_random_uuid() FROM PUBLIC;


--
-- Name: FUNCTION gen_salt(text); Type: ACL; Schema: hrms_security; Owner: postgres
--

REVOKE ALL ON FUNCTION hrms_security.gen_salt(text) FROM PUBLIC;


--
-- Name: FUNCTION gen_salt(text, integer); Type: ACL; Schema: hrms_security; Owner: postgres
--

REVOKE ALL ON FUNCTION hrms_security.gen_salt(text, integer) FROM PUBLIC;


--
-- Name: FUNCTION hmac(bytea, bytea, text); Type: ACL; Schema: hrms_security; Owner: postgres
--

REVOKE ALL ON FUNCTION hrms_security.hmac(bytea, bytea, text) FROM PUBLIC;
GRANT ALL ON FUNCTION hrms_security.hmac(bytea, bytea, text) TO hrms_isolation_owner;
GRANT ALL ON FUNCTION hrms_security.hmac(bytea, bytea, text) TO hrms_isolation_audit_reader;


--
-- Name: FUNCTION hmac(text, text, text); Type: ACL; Schema: hrms_security; Owner: postgres
--

REVOKE ALL ON FUNCTION hrms_security.hmac(text, text, text) FROM PUBLIC;


--
-- Name: FUNCTION invitation_company(digest text); Type: ACL; Schema: hrms_security; Owner: hrms_isolation_auth_lookup
--

REVOKE ALL ON FUNCTION hrms_security.invitation_company(digest text) FROM PUBLIC;
GRANT ALL ON FUNCTION hrms_security.invitation_company(digest text) TO hrms_isolation_app;


--
-- Name: FUNCTION lookup_account(allow_additional boolean, company_code text, identifier text); Type: ACL; Schema: hrms_security; Owner: hrms_isolation_auth_lookup
--

REVOKE ALL ON FUNCTION hrms_security.lookup_account(allow_additional boolean, company_code text, identifier text) FROM PUBLIC;
GRANT ALL ON FUNCTION hrms_security.lookup_account(allow_additional boolean, company_code text, identifier text) TO hrms_isolation_app;


--
-- Name: FUNCTION pgp_armor_headers(text, OUT key text, OUT value text); Type: ACL; Schema: hrms_security; Owner: postgres
--

REVOKE ALL ON FUNCTION hrms_security.pgp_armor_headers(text, OUT key text, OUT value text) FROM PUBLIC;


--
-- Name: FUNCTION pgp_key_id(bytea); Type: ACL; Schema: hrms_security; Owner: postgres
--

REVOKE ALL ON FUNCTION hrms_security.pgp_key_id(bytea) FROM PUBLIC;


--
-- Name: FUNCTION pgp_pub_decrypt(bytea, bytea); Type: ACL; Schema: hrms_security; Owner: postgres
--

REVOKE ALL ON FUNCTION hrms_security.pgp_pub_decrypt(bytea, bytea) FROM PUBLIC;


--
-- Name: FUNCTION pgp_pub_decrypt(bytea, bytea, text); Type: ACL; Schema: hrms_security; Owner: postgres
--

REVOKE ALL ON FUNCTION hrms_security.pgp_pub_decrypt(bytea, bytea, text) FROM PUBLIC;


--
-- Name: FUNCTION pgp_pub_decrypt(bytea, bytea, text, text); Type: ACL; Schema: hrms_security; Owner: postgres
--

REVOKE ALL ON FUNCTION hrms_security.pgp_pub_decrypt(bytea, bytea, text, text) FROM PUBLIC;


--
-- Name: FUNCTION pgp_pub_decrypt_bytea(bytea, bytea); Type: ACL; Schema: hrms_security; Owner: postgres
--

REVOKE ALL ON FUNCTION hrms_security.pgp_pub_decrypt_bytea(bytea, bytea) FROM PUBLIC;


--
-- Name: FUNCTION pgp_pub_decrypt_bytea(bytea, bytea, text); Type: ACL; Schema: hrms_security; Owner: postgres
--

REVOKE ALL ON FUNCTION hrms_security.pgp_pub_decrypt_bytea(bytea, bytea, text) FROM PUBLIC;


--
-- Name: FUNCTION pgp_pub_decrypt_bytea(bytea, bytea, text, text); Type: ACL; Schema: hrms_security; Owner: postgres
--

REVOKE ALL ON FUNCTION hrms_security.pgp_pub_decrypt_bytea(bytea, bytea, text, text) FROM PUBLIC;


--
-- Name: FUNCTION pgp_pub_encrypt(text, bytea); Type: ACL; Schema: hrms_security; Owner: postgres
--

REVOKE ALL ON FUNCTION hrms_security.pgp_pub_encrypt(text, bytea) FROM PUBLIC;


--
-- Name: FUNCTION pgp_pub_encrypt(text, bytea, text); Type: ACL; Schema: hrms_security; Owner: postgres
--

REVOKE ALL ON FUNCTION hrms_security.pgp_pub_encrypt(text, bytea, text) FROM PUBLIC;


--
-- Name: FUNCTION pgp_pub_encrypt_bytea(bytea, bytea); Type: ACL; Schema: hrms_security; Owner: postgres
--

REVOKE ALL ON FUNCTION hrms_security.pgp_pub_encrypt_bytea(bytea, bytea) FROM PUBLIC;


--
-- Name: FUNCTION pgp_pub_encrypt_bytea(bytea, bytea, text); Type: ACL; Schema: hrms_security; Owner: postgres
--

REVOKE ALL ON FUNCTION hrms_security.pgp_pub_encrypt_bytea(bytea, bytea, text) FROM PUBLIC;


--
-- Name: FUNCTION pgp_sym_decrypt(bytea, text); Type: ACL; Schema: hrms_security; Owner: postgres
--

REVOKE ALL ON FUNCTION hrms_security.pgp_sym_decrypt(bytea, text) FROM PUBLIC;


--
-- Name: FUNCTION pgp_sym_decrypt(bytea, text, text); Type: ACL; Schema: hrms_security; Owner: postgres
--

REVOKE ALL ON FUNCTION hrms_security.pgp_sym_decrypt(bytea, text, text) FROM PUBLIC;


--
-- Name: FUNCTION pgp_sym_decrypt_bytea(bytea, text); Type: ACL; Schema: hrms_security; Owner: postgres
--

REVOKE ALL ON FUNCTION hrms_security.pgp_sym_decrypt_bytea(bytea, text) FROM PUBLIC;


--
-- Name: FUNCTION pgp_sym_decrypt_bytea(bytea, text, text); Type: ACL; Schema: hrms_security; Owner: postgres
--

REVOKE ALL ON FUNCTION hrms_security.pgp_sym_decrypt_bytea(bytea, text, text) FROM PUBLIC;


--
-- Name: FUNCTION pgp_sym_encrypt(text, text); Type: ACL; Schema: hrms_security; Owner: postgres
--

REVOKE ALL ON FUNCTION hrms_security.pgp_sym_encrypt(text, text) FROM PUBLIC;


--
-- Name: FUNCTION pgp_sym_encrypt(text, text, text); Type: ACL; Schema: hrms_security; Owner: postgres
--

REVOKE ALL ON FUNCTION hrms_security.pgp_sym_encrypt(text, text, text) FROM PUBLIC;


--
-- Name: FUNCTION pgp_sym_encrypt_bytea(bytea, text); Type: ACL; Schema: hrms_security; Owner: postgres
--

REVOKE ALL ON FUNCTION hrms_security.pgp_sym_encrypt_bytea(bytea, text) FROM PUBLIC;


--
-- Name: FUNCTION pgp_sym_encrypt_bytea(bytea, text, text); Type: ACL; Schema: hrms_security; Owner: postgres
--

REVOKE ALL ON FUNCTION hrms_security.pgp_sym_encrypt_bytea(bytea, text, text) FROM PUBLIC;


--
-- Name: FUNCTION record_access(); Type: ACL; Schema: hrms_security; Owner: hrms_isolation_auth_lookup
--

REVOKE ALL ON FUNCTION hrms_security.record_access() FROM PUBLIC;
GRANT ALL ON FUNCTION hrms_security.record_access() TO hrms_isolation_app;


--
-- Name: FUNCTION session_active(session_id uuid, company_id uuid, actor_id bigint); Type: ACL; Schema: hrms_security; Owner: hrms_isolation_auth_lookup
--

REVOKE ALL ON FUNCTION hrms_security.session_active(session_id uuid, company_id uuid, actor_id bigint) FROM PUBLIC;
GRANT ALL ON FUNCTION hrms_security.session_active(session_id uuid, company_id uuid, actor_id bigint) TO hrms_isolation_app;


--
-- Name: FUNCTION verified_access_claim(); Type: ACL; Schema: hrms_security; Owner: hrms_isolation_owner
--

REVOKE ALL ON FUNCTION hrms_security.verified_access_claim() FROM PUBLIC;
GRANT ALL ON FUNCTION hrms_security.verified_access_claim() TO hrms_isolation_auth_lookup;


--
-- Name: FUNCTION visible_employees(); Type: ACL; Schema: hrms_security; Owner: hrms_isolation_auth_lookup
--

REVOKE ALL ON FUNCTION hrms_security.visible_employees() FROM PUBLIC;
GRANT ALL ON FUNCTION hrms_security.visible_employees() TO hrms_isolation_app;


--
-- Name: FUNCTION workspace_lock_session(owner_session uuid, owner_id uuid); Type: ACL; Schema: hrms_security; Owner: hrms_isolation_owner
--

REVOKE ALL ON FUNCTION hrms_security.workspace_lock_session(owner_session uuid, owner_id uuid) FROM PUBLIC;
GRANT ALL ON FUNCTION hrms_security.workspace_lock_session(owner_session uuid, owner_id uuid) TO hrms_isolation_app;


--
-- Name: TABLE company_user; Type: ACL; Schema: hrms_core; Owner: hrms_isolation_owner
--

GRANT SELECT,INSERT,DELETE,UPDATE ON TABLE hrms_core.company_user TO hrms_isolation_app;


--
-- Name: COLUMN company_user.id; Type: ACL; Schema: hrms_core; Owner: hrms_isolation_owner
--

GRANT SELECT(id) ON TABLE hrms_core.company_user TO hrms_isolation_auth_lookup;


--
-- Name: COLUMN company_user.username; Type: ACL; Schema: hrms_core; Owner: hrms_isolation_owner
--

GRANT SELECT(username) ON TABLE hrms_core.company_user TO hrms_isolation_auth_lookup;


--
-- Name: COLUMN company_user.email; Type: ACL; Schema: hrms_core; Owner: hrms_isolation_owner
--

GRANT SELECT(email) ON TABLE hrms_core.company_user TO hrms_isolation_auth_lookup;


--
-- Name: COLUMN company_user.role_id; Type: ACL; Schema: hrms_core; Owner: hrms_isolation_owner
--

GRANT SELECT(role_id) ON TABLE hrms_core.company_user TO hrms_isolation_auth_lookup;


--
-- Name: COLUMN company_user.employee_id; Type: ACL; Schema: hrms_core; Owner: hrms_isolation_owner
--

GRANT SELECT(employee_id) ON TABLE hrms_core.company_user TO hrms_isolation_auth_lookup;


--
-- Name: COLUMN company_user.active; Type: ACL; Schema: hrms_core; Owner: hrms_isolation_owner
--

GRANT SELECT(active) ON TABLE hrms_core.company_user TO hrms_isolation_auth_lookup;


--
-- Name: COLUMN company_user.tenant_id; Type: ACL; Schema: hrms_core; Owner: hrms_isolation_owner
--

GRANT SELECT(tenant_id) ON TABLE hrms_core.company_user TO hrms_isolation_auth_lookup;


--
-- Name: SEQUENCE app_user_id_seq; Type: ACL; Schema: hrms_core; Owner: hrms_isolation_owner
--

GRANT USAGE ON SEQUENCE hrms_core.app_user_id_seq TO hrms_isolation_app;


--
-- Name: TABLE appraisal; Type: ACL; Schema: hrms_core; Owner: hrms_isolation_owner
--

GRANT SELECT,INSERT,DELETE,UPDATE ON TABLE hrms_core.appraisal TO hrms_isolation_app;


--
-- Name: TABLE appraisal_cycle; Type: ACL; Schema: hrms_core; Owner: hrms_isolation_owner
--

GRANT SELECT,INSERT,DELETE,UPDATE ON TABLE hrms_core.appraisal_cycle TO hrms_isolation_app;


--
-- Name: SEQUENCE appraisal_cycle_id_seq; Type: ACL; Schema: hrms_core; Owner: hrms_isolation_owner
--

GRANT USAGE ON SEQUENCE hrms_core.appraisal_cycle_id_seq TO hrms_isolation_app;


--
-- Name: SEQUENCE appraisal_id_seq; Type: ACL; Schema: hrms_core; Owner: hrms_isolation_owner
--

GRANT USAGE ON SEQUENCE hrms_core.appraisal_id_seq TO hrms_isolation_app;


--
-- Name: TABLE approval_delegation; Type: ACL; Schema: hrms_core; Owner: postgres
--

GRANT SELECT ON TABLE hrms_core.approval_delegation TO hrms_isolation_app;


--
-- Name: COLUMN approval_delegation.tenant_id; Type: ACL; Schema: hrms_core; Owner: postgres
--

GRANT INSERT(tenant_id) ON TABLE hrms_core.approval_delegation TO hrms_isolation_app;


--
-- Name: COLUMN approval_delegation.delegator_id; Type: ACL; Schema: hrms_core; Owner: postgres
--

GRANT INSERT(delegator_id) ON TABLE hrms_core.approval_delegation TO hrms_isolation_app;


--
-- Name: COLUMN approval_delegation.delegate_id; Type: ACL; Schema: hrms_core; Owner: postgres
--

GRANT INSERT(delegate_id) ON TABLE hrms_core.approval_delegation TO hrms_isolation_app;


--
-- Name: COLUMN approval_delegation.module; Type: ACL; Schema: hrms_core; Owner: postgres
--

GRANT INSERT(module) ON TABLE hrms_core.approval_delegation TO hrms_isolation_app;


--
-- Name: COLUMN approval_delegation.starts_at; Type: ACL; Schema: hrms_core; Owner: postgres
--

GRANT INSERT(starts_at) ON TABLE hrms_core.approval_delegation TO hrms_isolation_app;


--
-- Name: COLUMN approval_delegation.expires_at; Type: ACL; Schema: hrms_core; Owner: postgres
--

GRANT INSERT(expires_at) ON TABLE hrms_core.approval_delegation TO hrms_isolation_app;


--
-- Name: COLUMN approval_delegation.reason; Type: ACL; Schema: hrms_core; Owner: postgres
--

GRANT INSERT(reason) ON TABLE hrms_core.approval_delegation TO hrms_isolation_app;


--
-- Name: COLUMN approval_delegation.revoked_at; Type: ACL; Schema: hrms_core; Owner: postgres
--

GRANT UPDATE(revoked_at) ON TABLE hrms_core.approval_delegation TO hrms_isolation_app;


--
-- Name: TABLE approval_reminder; Type: ACL; Schema: hrms_core; Owner: postgres
--

GRANT SELECT,INSERT,DELETE ON TABLE hrms_core.approval_reminder TO hrms_isolation_app;


--
-- Name: COLUMN approval_reminder.due_at; Type: ACL; Schema: hrms_core; Owner: postgres
--

GRANT UPDATE(due_at) ON TABLE hrms_core.approval_reminder TO hrms_isolation_app;


--
-- Name: TABLE attendance; Type: ACL; Schema: hrms_core; Owner: hrms_isolation_owner
--

GRANT SELECT,INSERT,DELETE,UPDATE ON TABLE hrms_core.attendance TO hrms_isolation_app;


--
-- Name: COLUMN attendance.attendance_date; Type: ACL; Schema: hrms_core; Owner: hrms_isolation_owner
--

GRANT SELECT(attendance_date) ON TABLE hrms_core.attendance TO hrms_isolation_metrics;


--
-- Name: COLUMN attendance.status; Type: ACL; Schema: hrms_core; Owner: hrms_isolation_owner
--

GRANT SELECT(status) ON TABLE hrms_core.attendance TO hrms_isolation_metrics;


--
-- Name: COLUMN attendance.tenant_id; Type: ACL; Schema: hrms_core; Owner: hrms_isolation_owner
--

GRANT SELECT(tenant_id) ON TABLE hrms_core.attendance TO hrms_isolation_metrics;


--
-- Name: SEQUENCE attendance_id_seq; Type: ACL; Schema: hrms_core; Owner: hrms_isolation_owner
--

GRANT USAGE ON SEQUENCE hrms_core.attendance_id_seq TO hrms_isolation_app;


--
-- Name: TABLE audit_log; Type: ACL; Schema: hrms_core; Owner: hrms_isolation_owner
--

GRANT SELECT,INSERT ON TABLE hrms_core.audit_log TO hrms_isolation_app;


--
-- Name: COLUMN audit_log.id; Type: ACL; Schema: hrms_core; Owner: hrms_isolation_owner
--

GRANT SELECT(id) ON TABLE hrms_core.audit_log TO hrms_isolation_audit_reader;


--
-- Name: COLUMN audit_log.username; Type: ACL; Schema: hrms_core; Owner: hrms_isolation_owner
--

GRANT SELECT(username) ON TABLE hrms_core.audit_log TO hrms_isolation_audit_reader;


--
-- Name: COLUMN audit_log.action; Type: ACL; Schema: hrms_core; Owner: hrms_isolation_owner
--

GRANT SELECT(action) ON TABLE hrms_core.audit_log TO hrms_isolation_audit_reader;


--
-- Name: COLUMN audit_log.method; Type: ACL; Schema: hrms_core; Owner: hrms_isolation_owner
--

GRANT SELECT(method) ON TABLE hrms_core.audit_log TO hrms_isolation_audit_reader;


--
-- Name: COLUMN audit_log.path; Type: ACL; Schema: hrms_core; Owner: hrms_isolation_owner
--

GRANT SELECT(path) ON TABLE hrms_core.audit_log TO hrms_isolation_audit_reader;


--
-- Name: COLUMN audit_log.status; Type: ACL; Schema: hrms_core; Owner: hrms_isolation_owner
--

GRANT SELECT(status) ON TABLE hrms_core.audit_log TO hrms_isolation_audit_reader;


--
-- Name: COLUMN audit_log.ip; Type: ACL; Schema: hrms_core; Owner: hrms_isolation_owner
--

GRANT SELECT(ip) ON TABLE hrms_core.audit_log TO hrms_isolation_audit_reader;


--
-- Name: COLUMN audit_log.at; Type: ACL; Schema: hrms_core; Owner: hrms_isolation_owner
--

GRANT SELECT(at) ON TABLE hrms_core.audit_log TO hrms_isolation_audit_reader;


--
-- Name: COLUMN audit_log.tenant_id; Type: ACL; Schema: hrms_core; Owner: hrms_isolation_owner
--

GRANT SELECT(tenant_id) ON TABLE hrms_core.audit_log TO hrms_isolation_audit_reader;


--
-- Name: COLUMN audit_log.actor_key; Type: ACL; Schema: hrms_core; Owner: hrms_isolation_owner
--

GRANT SELECT(actor_key) ON TABLE hrms_core.audit_log TO hrms_isolation_audit_reader;


--
-- Name: COLUMN audit_log.actor_role; Type: ACL; Schema: hrms_core; Owner: hrms_isolation_owner
--

GRANT SELECT(actor_role) ON TABLE hrms_core.audit_log TO hrms_isolation_audit_reader;


--
-- Name: COLUMN audit_log.request_id; Type: ACL; Schema: hrms_core; Owner: hrms_isolation_owner
--

GRANT SELECT(request_id) ON TABLE hrms_core.audit_log TO hrms_isolation_audit_reader;


--
-- Name: SEQUENCE audit_log_id_seq; Type: ACL; Schema: hrms_core; Owner: hrms_isolation_owner
--

GRANT USAGE ON SEQUENCE hrms_core.audit_log_id_seq TO hrms_isolation_app;


--
-- Name: TABLE branch; Type: ACL; Schema: hrms_core; Owner: hrms_isolation_owner
--

GRANT SELECT,INSERT,DELETE,UPDATE ON TABLE hrms_core.branch TO hrms_isolation_app;


--
-- Name: SEQUENCE branch_id_seq; Type: ACL; Schema: hrms_core; Owner: hrms_isolation_owner
--

GRANT USAGE ON SEQUENCE hrms_core.branch_id_seq TO hrms_isolation_app;


--
-- Name: TABLE company; Type: ACL; Schema: hrms_core; Owner: hrms_isolation_owner
--

GRANT SELECT,INSERT,UPDATE ON TABLE hrms_core.company TO hrms_isolation_app;


--
-- Name: COLUMN company.id; Type: ACL; Schema: hrms_core; Owner: hrms_isolation_owner
--

GRANT SELECT(id) ON TABLE hrms_core.company TO hrms_isolation_auth_lookup;
GRANT SELECT(id) ON TABLE hrms_core.company TO hrms_isolation_metrics;
GRANT SELECT(id) ON TABLE hrms_core.company TO hrms_isolation_audit_reader;


--
-- Name: COLUMN company.code; Type: ACL; Schema: hrms_core; Owner: hrms_isolation_owner
--

GRANT SELECT(code) ON TABLE hrms_core.company TO hrms_isolation_auth_lookup;
GRANT SELECT(code) ON TABLE hrms_core.company TO hrms_isolation_metrics;
GRANT SELECT(code) ON TABLE hrms_core.company TO hrms_isolation_audit_reader;


--
-- Name: COLUMN company.name; Type: ACL; Schema: hrms_core; Owner: hrms_isolation_owner
--

GRANT SELECT(name) ON TABLE hrms_core.company TO hrms_isolation_metrics;
GRANT SELECT(name) ON TABLE hrms_core.company TO hrms_isolation_audit_reader;


--
-- Name: COLUMN company.status; Type: ACL; Schema: hrms_core; Owner: hrms_isolation_owner
--

GRANT SELECT(status) ON TABLE hrms_core.company TO hrms_isolation_auth_lookup;
GRANT SELECT(status) ON TABLE hrms_core.company TO hrms_isolation_metrics;


--
-- Name: COLUMN company.timezone; Type: ACL; Schema: hrms_core; Owner: hrms_isolation_owner
--

GRANT SELECT(timezone) ON TABLE hrms_core.company TO hrms_isolation_metrics;


--
-- Name: COLUMN company.currency; Type: ACL; Schema: hrms_core; Owner: hrms_isolation_owner
--

GRANT SELECT(currency) ON TABLE hrms_core.company TO hrms_isolation_metrics;


--
-- Name: TABLE company_access_change; Type: ACL; Schema: hrms_core; Owner: postgres
--

GRANT SELECT,INSERT ON TABLE hrms_core.company_access_change TO hrms_isolation_app;


--
-- Name: COLUMN company_access_change.status; Type: ACL; Schema: hrms_core; Owner: postgres
--

GRANT UPDATE(status) ON TABLE hrms_core.company_access_change TO hrms_isolation_app;


--
-- Name: COLUMN company_access_change.reviewer_id; Type: ACL; Schema: hrms_core; Owner: postgres
--

GRANT UPDATE(reviewer_id) ON TABLE hrms_core.company_access_change TO hrms_isolation_app;


--
-- Name: COLUMN company_access_change.reviewed_at; Type: ACL; Schema: hrms_core; Owner: postgres
--

GRANT UPDATE(reviewed_at) ON TABLE hrms_core.company_access_change TO hrms_isolation_app;


--
-- Name: TABLE company_admin_invitation; Type: ACL; Schema: hrms_core; Owner: hrms_isolation_owner
--

GRANT SELECT,INSERT,UPDATE ON TABLE hrms_core.company_admin_invitation TO hrms_isolation_app;


--
-- Name: COLUMN company_admin_invitation.id; Type: ACL; Schema: hrms_core; Owner: hrms_isolation_owner
--

GRANT SELECT(id) ON TABLE hrms_core.company_admin_invitation TO hrms_isolation_metrics;


--
-- Name: COLUMN company_admin_invitation.tenant_id; Type: ACL; Schema: hrms_core; Owner: hrms_isolation_owner
--

GRANT SELECT(tenant_id) ON TABLE hrms_core.company_admin_invitation TO hrms_isolation_auth_lookup;
GRANT SELECT(tenant_id) ON TABLE hrms_core.company_admin_invitation TO hrms_isolation_metrics;


--
-- Name: COLUMN company_admin_invitation.secret_hash; Type: ACL; Schema: hrms_core; Owner: hrms_isolation_owner
--

GRANT SELECT(secret_hash) ON TABLE hrms_core.company_admin_invitation TO hrms_isolation_auth_lookup;


--
-- Name: COLUMN company_admin_invitation.created_at; Type: ACL; Schema: hrms_core; Owner: hrms_isolation_owner
--

GRANT SELECT(created_at) ON TABLE hrms_core.company_admin_invitation TO hrms_isolation_metrics;


--
-- Name: COLUMN company_admin_invitation.expires_at; Type: ACL; Schema: hrms_core; Owner: hrms_isolation_owner
--

GRANT SELECT(expires_at) ON TABLE hrms_core.company_admin_invitation TO hrms_isolation_auth_lookup;
GRANT SELECT(expires_at) ON TABLE hrms_core.company_admin_invitation TO hrms_isolation_metrics;


--
-- Name: COLUMN company_admin_invitation.accepted_at; Type: ACL; Schema: hrms_core; Owner: hrms_isolation_owner
--

GRANT SELECT(accepted_at) ON TABLE hrms_core.company_admin_invitation TO hrms_isolation_auth_lookup;
GRANT SELECT(accepted_at) ON TABLE hrms_core.company_admin_invitation TO hrms_isolation_metrics;


--
-- Name: COLUMN company_admin_invitation.revoked_at; Type: ACL; Schema: hrms_core; Owner: hrms_isolation_owner
--

GRANT SELECT(revoked_at) ON TABLE hrms_core.company_admin_invitation TO hrms_isolation_auth_lookup;
GRANT SELECT(revoked_at) ON TABLE hrms_core.company_admin_invitation TO hrms_isolation_metrics;


--
-- Name: COLUMN company_admin_invitation.delivery_status; Type: ACL; Schema: hrms_core; Owner: hrms_isolation_owner
--

GRANT SELECT(delivery_status) ON TABLE hrms_core.company_admin_invitation TO hrms_isolation_metrics;


--
-- Name: TABLE company_role_access_request; Type: ACL; Schema: hrms_core; Owner: postgres
--

GRANT SELECT,INSERT ON TABLE hrms_core.company_role_access_request TO hrms_isolation_app;


--
-- Name: COLUMN company_role_access_request.status; Type: ACL; Schema: hrms_core; Owner: postgres
--

GRANT UPDATE(status) ON TABLE hrms_core.company_role_access_request TO hrms_isolation_app;


--
-- Name: COLUMN company_role_access_request.reviewer_id; Type: ACL; Schema: hrms_core; Owner: postgres
--

GRANT UPDATE(reviewer_id) ON TABLE hrms_core.company_role_access_request TO hrms_isolation_app;


--
-- Name: COLUMN company_role_access_request.reviewed_at; Type: ACL; Schema: hrms_core; Owner: postgres
--

GRANT UPDATE(reviewed_at) ON TABLE hrms_core.company_role_access_request TO hrms_isolation_app;


--
-- Name: TABLE company_session; Type: ACL; Schema: hrms_core; Owner: hrms_isolation_owner
--

GRANT SELECT,INSERT,DELETE ON TABLE hrms_core.company_session TO hrms_isolation_app;


--
-- Name: COLUMN company_session.id; Type: ACL; Schema: hrms_core; Owner: hrms_isolation_owner
--

GRANT SELECT(id) ON TABLE hrms_core.company_session TO hrms_isolation_auth_lookup;


--
-- Name: COLUMN company_session.tenant_id; Type: ACL; Schema: hrms_core; Owner: hrms_isolation_owner
--

GRANT SELECT(tenant_id) ON TABLE hrms_core.company_session TO hrms_isolation_auth_lookup;


--
-- Name: COLUMN company_session.user_id; Type: ACL; Schema: hrms_core; Owner: hrms_isolation_owner
--

GRANT SELECT(user_id) ON TABLE hrms_core.company_session TO hrms_isolation_auth_lookup;


--
-- Name: COLUMN company_session.expires_at; Type: ACL; Schema: hrms_core; Owner: hrms_isolation_owner
--

GRANT SELECT(expires_at) ON TABLE hrms_core.company_session TO hrms_isolation_auth_lookup;


--
-- Name: TABLE department; Type: ACL; Schema: hrms_core; Owner: hrms_isolation_owner
--

GRANT SELECT,INSERT,DELETE,UPDATE ON TABLE hrms_core.department TO hrms_isolation_app;


--
-- Name: COLUMN department.id; Type: ACL; Schema: hrms_core; Owner: hrms_isolation_owner
--

GRANT SELECT(id) ON TABLE hrms_core.department TO hrms_isolation_metrics;


--
-- Name: COLUMN department.name; Type: ACL; Schema: hrms_core; Owner: hrms_isolation_owner
--

GRANT SELECT(name) ON TABLE hrms_core.department TO hrms_isolation_metrics;


--
-- Name: COLUMN department.tenant_id; Type: ACL; Schema: hrms_core; Owner: hrms_isolation_owner
--

GRANT SELECT(tenant_id) ON TABLE hrms_core.department TO hrms_isolation_metrics;


--
-- Name: SEQUENCE department_id_seq; Type: ACL; Schema: hrms_core; Owner: hrms_isolation_owner
--

GRANT USAGE ON SEQUENCE hrms_core.department_id_seq TO hrms_isolation_app;


--
-- Name: TABLE designation; Type: ACL; Schema: hrms_core; Owner: hrms_isolation_owner
--

GRANT SELECT,INSERT,DELETE,UPDATE ON TABLE hrms_core.designation TO hrms_isolation_app;


--
-- Name: SEQUENCE designation_id_seq; Type: ACL; Schema: hrms_core; Owner: hrms_isolation_owner
--

GRANT USAGE ON SEQUENCE hrms_core.designation_id_seq TO hrms_isolation_app;


--
-- Name: TABLE employee; Type: ACL; Schema: hrms_core; Owner: hrms_isolation_owner
--

GRANT SELECT,INSERT,DELETE,UPDATE ON TABLE hrms_core.employee TO hrms_isolation_app;


--
-- Name: COLUMN employee.id; Type: ACL; Schema: hrms_core; Owner: hrms_isolation_owner
--

GRANT SELECT(id) ON TABLE hrms_core.employee TO hrms_isolation_auth_lookup;


--
-- Name: COLUMN employee.date_of_joining; Type: ACL; Schema: hrms_core; Owner: hrms_isolation_owner
--

GRANT SELECT(date_of_joining) ON TABLE hrms_core.employee TO hrms_isolation_metrics;


--
-- Name: COLUMN employee.relieving_date; Type: ACL; Schema: hrms_core; Owner: hrms_isolation_owner
--

GRANT SELECT(relieving_date) ON TABLE hrms_core.employee TO hrms_isolation_metrics;


--
-- Name: COLUMN employee.status; Type: ACL; Schema: hrms_core; Owner: hrms_isolation_owner
--

GRANT SELECT(status) ON TABLE hrms_core.employee TO hrms_isolation_metrics;


--
-- Name: COLUMN employee.department_id; Type: ACL; Schema: hrms_core; Owner: hrms_isolation_owner
--

GRANT SELECT(department_id) ON TABLE hrms_core.employee TO hrms_isolation_metrics;
GRANT SELECT(department_id) ON TABLE hrms_core.employee TO hrms_isolation_auth_lookup;


--
-- Name: COLUMN employee.branch_id; Type: ACL; Schema: hrms_core; Owner: hrms_isolation_owner
--

GRANT SELECT(branch_id) ON TABLE hrms_core.employee TO hrms_isolation_auth_lookup;


--
-- Name: COLUMN employee.reports_to_id; Type: ACL; Schema: hrms_core; Owner: hrms_isolation_owner
--

GRANT SELECT(reports_to_id) ON TABLE hrms_core.employee TO hrms_isolation_auth_lookup;


--
-- Name: COLUMN employee.tenant_id; Type: ACL; Schema: hrms_core; Owner: hrms_isolation_owner
--

GRANT SELECT(tenant_id) ON TABLE hrms_core.employee TO hrms_isolation_metrics;
GRANT SELECT(tenant_id) ON TABLE hrms_core.employee TO hrms_isolation_auth_lookup;


--
-- Name: TABLE employee_advance; Type: ACL; Schema: hrms_core; Owner: hrms_isolation_owner
--

GRANT SELECT,INSERT,DELETE,UPDATE ON TABLE hrms_core.employee_advance TO hrms_isolation_app;


--
-- Name: SEQUENCE employee_advance_id_seq; Type: ACL; Schema: hrms_core; Owner: hrms_isolation_owner
--

GRANT USAGE ON SEQUENCE hrms_core.employee_advance_id_seq TO hrms_isolation_app;


--
-- Name: SEQUENCE employee_id_seq; Type: ACL; Schema: hrms_core; Owner: hrms_isolation_owner
--

GRANT USAGE ON SEQUENCE hrms_core.employee_id_seq TO hrms_isolation_app;


--
-- Name: TABLE employee_lifecycle; Type: ACL; Schema: hrms_core; Owner: postgres
--

GRANT SELECT ON TABLE hrms_core.employee_lifecycle TO hrms_isolation_app;


--
-- Name: COLUMN employee_lifecycle.tenant_id; Type: ACL; Schema: hrms_core; Owner: postgres
--

GRANT INSERT(tenant_id) ON TABLE hrms_core.employee_lifecycle TO hrms_isolation_app;


--
-- Name: COLUMN employee_lifecycle.employee_id; Type: ACL; Schema: hrms_core; Owner: postgres
--

GRANT INSERT(employee_id) ON TABLE hrms_core.employee_lifecycle TO hrms_isolation_app;


--
-- Name: COLUMN employee_lifecycle.kind; Type: ACL; Schema: hrms_core; Owner: postgres
--

GRANT INSERT(kind) ON TABLE hrms_core.employee_lifecycle TO hrms_isolation_app;


--
-- Name: COLUMN employee_lifecycle.effective_date; Type: ACL; Schema: hrms_core; Owner: postgres
--

GRANT INSERT(effective_date) ON TABLE hrms_core.employee_lifecycle TO hrms_isolation_app;


--
-- Name: COLUMN employee_lifecycle.created_by; Type: ACL; Schema: hrms_core; Owner: postgres
--

GRANT INSERT(created_by) ON TABLE hrms_core.employee_lifecycle TO hrms_isolation_app;


--
-- Name: COLUMN employee_lifecycle.completed_at; Type: ACL; Schema: hrms_core; Owner: postgres
--

GRANT UPDATE(completed_at) ON TABLE hrms_core.employee_lifecycle TO hrms_isolation_app;


--
-- Name: COLUMN employee_lifecycle.completed_by; Type: ACL; Schema: hrms_core; Owner: postgres
--

GRANT UPDATE(completed_by) ON TABLE hrms_core.employee_lifecycle TO hrms_isolation_app;


--
-- Name: TABLE employee_lifecycle_task; Type: ACL; Schema: hrms_core; Owner: postgres
--

GRANT SELECT ON TABLE hrms_core.employee_lifecycle_task TO hrms_isolation_app;


--
-- Name: COLUMN employee_lifecycle_task.tenant_id; Type: ACL; Schema: hrms_core; Owner: postgres
--

GRANT INSERT(tenant_id) ON TABLE hrms_core.employee_lifecycle_task TO hrms_isolation_app;


--
-- Name: COLUMN employee_lifecycle_task.lifecycle_id; Type: ACL; Schema: hrms_core; Owner: postgres
--

GRANT INSERT(lifecycle_id) ON TABLE hrms_core.employee_lifecycle_task TO hrms_isolation_app;


--
-- Name: COLUMN employee_lifecycle_task.category; Type: ACL; Schema: hrms_core; Owner: postgres
--

GRANT INSERT(category) ON TABLE hrms_core.employee_lifecycle_task TO hrms_isolation_app;


--
-- Name: COLUMN employee_lifecycle_task.title; Type: ACL; Schema: hrms_core; Owner: postgres
--

GRANT INSERT(title) ON TABLE hrms_core.employee_lifecycle_task TO hrms_isolation_app;


--
-- Name: COLUMN employee_lifecycle_task.note; Type: ACL; Schema: hrms_core; Owner: postgres
--

GRANT UPDATE(note) ON TABLE hrms_core.employee_lifecycle_task TO hrms_isolation_app;


--
-- Name: COLUMN employee_lifecycle_task.completed_at; Type: ACL; Schema: hrms_core; Owner: postgres
--

GRANT UPDATE(completed_at) ON TABLE hrms_core.employee_lifecycle_task TO hrms_isolation_app;


--
-- Name: COLUMN employee_lifecycle_task.completed_by; Type: ACL; Schema: hrms_core; Owner: postgres
--

GRANT UPDATE(completed_by) ON TABLE hrms_core.employee_lifecycle_task TO hrms_isolation_app;


--
-- Name: TABLE expense_claim; Type: ACL; Schema: hrms_core; Owner: hrms_isolation_owner
--

GRANT SELECT,INSERT,DELETE,UPDATE ON TABLE hrms_core.expense_claim TO hrms_isolation_app;


--
-- Name: SEQUENCE expense_claim_id_seq; Type: ACL; Schema: hrms_core; Owner: hrms_isolation_owner
--

GRANT USAGE ON SEQUENCE hrms_core.expense_claim_id_seq TO hrms_isolation_app;


--
-- Name: TABLE expense_claim_line; Type: ACL; Schema: hrms_core; Owner: hrms_isolation_owner
--

GRANT SELECT,INSERT,DELETE,UPDATE ON TABLE hrms_core.expense_claim_line TO hrms_isolation_app;


--
-- Name: SEQUENCE expense_claim_line_id_seq; Type: ACL; Schema: hrms_core; Owner: hrms_isolation_owner
--

GRANT USAGE ON SEQUENCE hrms_core.expense_claim_line_id_seq TO hrms_isolation_app;


--
-- Name: TABLE expense_type; Type: ACL; Schema: hrms_core; Owner: hrms_isolation_owner
--

GRANT SELECT,INSERT,DELETE,UPDATE ON TABLE hrms_core.expense_type TO hrms_isolation_app;


--
-- Name: SEQUENCE expense_type_id_seq; Type: ACL; Schema: hrms_core; Owner: hrms_isolation_owner
--

GRANT USAGE ON SEQUENCE hrms_core.expense_type_id_seq TO hrms_isolation_app;


--
-- Name: TABLE goal; Type: ACL; Schema: hrms_core; Owner: hrms_isolation_owner
--

GRANT SELECT,INSERT,DELETE,UPDATE ON TABLE hrms_core.goal TO hrms_isolation_app;


--
-- Name: SEQUENCE goal_id_seq; Type: ACL; Schema: hrms_core; Owner: hrms_isolation_owner
--

GRANT USAGE ON SEQUENCE hrms_core.goal_id_seq TO hrms_isolation_app;


--
-- Name: TABLE holiday; Type: ACL; Schema: hrms_core; Owner: hrms_isolation_owner
--

GRANT SELECT,INSERT,DELETE,UPDATE ON TABLE hrms_core.holiday TO hrms_isolation_app;


--
-- Name: SEQUENCE holiday_id_seq; Type: ACL; Schema: hrms_core; Owner: hrms_isolation_owner
--

GRANT USAGE ON SEQUENCE hrms_core.holiday_id_seq TO hrms_isolation_app;


--
-- Name: TABLE holiday_list; Type: ACL; Schema: hrms_core; Owner: hrms_isolation_owner
--

GRANT SELECT,INSERT,DELETE,UPDATE ON TABLE hrms_core.holiday_list TO hrms_isolation_app;


--
-- Name: SEQUENCE holiday_list_id_seq; Type: ACL; Schema: hrms_core; Owner: hrms_isolation_owner
--

GRANT USAGE ON SEQUENCE hrms_core.holiday_list_id_seq TO hrms_isolation_app;


--
-- Name: TABLE interview; Type: ACL; Schema: hrms_core; Owner: hrms_isolation_owner
--

GRANT SELECT,INSERT,DELETE,UPDATE ON TABLE hrms_core.interview TO hrms_isolation_app;


--
-- Name: SEQUENCE interview_id_seq; Type: ACL; Schema: hrms_core; Owner: hrms_isolation_owner
--

GRANT USAGE ON SEQUENCE hrms_core.interview_id_seq TO hrms_isolation_app;


--
-- Name: TABLE job_applicant; Type: ACL; Schema: hrms_core; Owner: hrms_isolation_owner
--

GRANT SELECT,INSERT,DELETE,UPDATE ON TABLE hrms_core.job_applicant TO hrms_isolation_app;


--
-- Name: COLUMN job_applicant.applied_on; Type: ACL; Schema: hrms_core; Owner: hrms_isolation_owner
--

GRANT SELECT(applied_on) ON TABLE hrms_core.job_applicant TO hrms_isolation_metrics;


--
-- Name: COLUMN job_applicant.tenant_id; Type: ACL; Schema: hrms_core; Owner: hrms_isolation_owner
--

GRANT SELECT(tenant_id) ON TABLE hrms_core.job_applicant TO hrms_isolation_metrics;


--
-- Name: SEQUENCE job_applicant_id_seq; Type: ACL; Schema: hrms_core; Owner: hrms_isolation_owner
--

GRANT USAGE ON SEQUENCE hrms_core.job_applicant_id_seq TO hrms_isolation_app;


--
-- Name: TABLE job_opening; Type: ACL; Schema: hrms_core; Owner: hrms_isolation_owner
--

GRANT SELECT,INSERT,DELETE,UPDATE ON TABLE hrms_core.job_opening TO hrms_isolation_app;


--
-- Name: COLUMN job_opening.vacancies; Type: ACL; Schema: hrms_core; Owner: hrms_isolation_owner
--

GRANT SELECT(vacancies) ON TABLE hrms_core.job_opening TO hrms_isolation_metrics;


--
-- Name: COLUMN job_opening.status; Type: ACL; Schema: hrms_core; Owner: hrms_isolation_owner
--

GRANT SELECT(status) ON TABLE hrms_core.job_opening TO hrms_isolation_metrics;


--
-- Name: COLUMN job_opening.posted_on; Type: ACL; Schema: hrms_core; Owner: hrms_isolation_owner
--

GRANT SELECT(posted_on) ON TABLE hrms_core.job_opening TO hrms_isolation_metrics;


--
-- Name: COLUMN job_opening.tenant_id; Type: ACL; Schema: hrms_core; Owner: hrms_isolation_owner
--

GRANT SELECT(tenant_id) ON TABLE hrms_core.job_opening TO hrms_isolation_metrics;


--
-- Name: SEQUENCE job_opening_id_seq; Type: ACL; Schema: hrms_core; Owner: hrms_isolation_owner
--

GRANT USAGE ON SEQUENCE hrms_core.job_opening_id_seq TO hrms_isolation_app;


--
-- Name: TABLE leave_allocation; Type: ACL; Schema: hrms_core; Owner: hrms_isolation_owner
--

GRANT SELECT,INSERT,DELETE,UPDATE ON TABLE hrms_core.leave_allocation TO hrms_isolation_app;


--
-- Name: SEQUENCE leave_allocation_id_seq; Type: ACL; Schema: hrms_core; Owner: hrms_isolation_owner
--

GRANT USAGE ON SEQUENCE hrms_core.leave_allocation_id_seq TO hrms_isolation_app;


--
-- Name: TABLE leave_application; Type: ACL; Schema: hrms_core; Owner: hrms_isolation_owner
--

GRANT SELECT,INSERT,DELETE,UPDATE ON TABLE hrms_core.leave_application TO hrms_isolation_app;


--
-- Name: COLUMN leave_application.from_date; Type: ACL; Schema: hrms_core; Owner: hrms_isolation_owner
--

GRANT SELECT(from_date) ON TABLE hrms_core.leave_application TO hrms_isolation_metrics;


--
-- Name: COLUMN leave_application.total_days; Type: ACL; Schema: hrms_core; Owner: hrms_isolation_owner
--

GRANT SELECT(total_days) ON TABLE hrms_core.leave_application TO hrms_isolation_metrics;


--
-- Name: COLUMN leave_application.status; Type: ACL; Schema: hrms_core; Owner: hrms_isolation_owner
--

GRANT SELECT(status) ON TABLE hrms_core.leave_application TO hrms_isolation_metrics;


--
-- Name: COLUMN leave_application.tenant_id; Type: ACL; Schema: hrms_core; Owner: hrms_isolation_owner
--

GRANT SELECT(tenant_id) ON TABLE hrms_core.leave_application TO hrms_isolation_metrics;


--
-- Name: SEQUENCE leave_application_id_seq; Type: ACL; Schema: hrms_core; Owner: hrms_isolation_owner
--

GRANT USAGE ON SEQUENCE hrms_core.leave_application_id_seq TO hrms_isolation_app;


--
-- Name: TABLE leave_type; Type: ACL; Schema: hrms_core; Owner: hrms_isolation_owner
--

GRANT SELECT,INSERT,DELETE,UPDATE ON TABLE hrms_core.leave_type TO hrms_isolation_app;


--
-- Name: SEQUENCE leave_type_id_seq; Type: ACL; Schema: hrms_core; Owner: hrms_isolation_owner
--

GRANT USAGE ON SEQUENCE hrms_core.leave_type_id_seq TO hrms_isolation_app;


--
-- Name: TABLE notification; Type: ACL; Schema: hrms_core; Owner: hrms_isolation_owner
--

GRANT SELECT,INSERT,DELETE,UPDATE ON TABLE hrms_core.notification TO hrms_isolation_app;


--
-- Name: COLUMN notification.is_read; Type: ACL; Schema: hrms_core; Owner: hrms_isolation_owner
--

GRANT SELECT(is_read) ON TABLE hrms_core.notification TO hrms_isolation_metrics;


--
-- Name: COLUMN notification.tenant_id; Type: ACL; Schema: hrms_core; Owner: hrms_isolation_owner
--

GRANT SELECT(tenant_id) ON TABLE hrms_core.notification TO hrms_isolation_metrics;


--
-- Name: SEQUENCE notification_id_seq; Type: ACL; Schema: hrms_core; Owner: hrms_isolation_owner
--

GRANT USAGE ON SEQUENCE hrms_core.notification_id_seq TO hrms_isolation_app;


--
-- Name: TABLE payroll_run; Type: ACL; Schema: hrms_core; Owner: hrms_isolation_owner
--

GRANT SELECT,INSERT,DELETE,UPDATE ON TABLE hrms_core.payroll_run TO hrms_isolation_app;


--
-- Name: COLUMN payroll_run.period_year; Type: ACL; Schema: hrms_core; Owner: hrms_isolation_owner
--

GRANT SELECT(period_year) ON TABLE hrms_core.payroll_run TO hrms_isolation_metrics;


--
-- Name: COLUMN payroll_run.period_month; Type: ACL; Schema: hrms_core; Owner: hrms_isolation_owner
--

GRANT SELECT(period_month) ON TABLE hrms_core.payroll_run TO hrms_isolation_metrics;


--
-- Name: COLUMN payroll_run.status; Type: ACL; Schema: hrms_core; Owner: hrms_isolation_owner
--

GRANT SELECT(status) ON TABLE hrms_core.payroll_run TO hrms_isolation_metrics;


--
-- Name: COLUMN payroll_run.total_net; Type: ACL; Schema: hrms_core; Owner: hrms_isolation_owner
--

GRANT SELECT(total_net) ON TABLE hrms_core.payroll_run TO hrms_isolation_metrics;


--
-- Name: COLUMN payroll_run.tenant_id; Type: ACL; Schema: hrms_core; Owner: hrms_isolation_owner
--

GRANT SELECT(tenant_id) ON TABLE hrms_core.payroll_run TO hrms_isolation_metrics;


--
-- Name: SEQUENCE payroll_run_id_seq; Type: ACL; Schema: hrms_core; Owner: hrms_isolation_owner
--

GRANT USAGE ON SEQUENCE hrms_core.payroll_run_id_seq TO hrms_isolation_app;


--
-- Name: TABLE platform_audit_event; Type: ACL; Schema: hrms_core; Owner: hrms_isolation_owner
--

GRANT SELECT,INSERT ON TABLE hrms_core.platform_audit_event TO hrms_isolation_app;


--
-- Name: COLUMN platform_audit_event.id; Type: ACL; Schema: hrms_core; Owner: hrms_isolation_owner
--

GRANT SELECT(id) ON TABLE hrms_core.platform_audit_event TO hrms_isolation_audit_reader;


--
-- Name: COLUMN platform_audit_event.actor; Type: ACL; Schema: hrms_core; Owner: hrms_isolation_owner
--

GRANT SELECT(actor) ON TABLE hrms_core.platform_audit_event TO hrms_isolation_audit_reader;


--
-- Name: COLUMN platform_audit_event.tenant_id; Type: ACL; Schema: hrms_core; Owner: hrms_isolation_owner
--

GRANT SELECT(tenant_id) ON TABLE hrms_core.platform_audit_event TO hrms_isolation_audit_reader;


--
-- Name: COLUMN platform_audit_event.action; Type: ACL; Schema: hrms_core; Owner: hrms_isolation_owner
--

GRANT SELECT(action) ON TABLE hrms_core.platform_audit_event TO hrms_isolation_audit_reader;


--
-- Name: COLUMN platform_audit_event.occurred_at; Type: ACL; Schema: hrms_core; Owner: hrms_isolation_owner
--

GRANT SELECT(occurred_at) ON TABLE hrms_core.platform_audit_event TO hrms_isolation_audit_reader;


--
-- Name: COLUMN platform_audit_event.actor_id; Type: ACL; Schema: hrms_core; Owner: hrms_isolation_owner
--

GRANT SELECT(actor_id) ON TABLE hrms_core.platform_audit_event TO hrms_isolation_audit_reader;


--
-- Name: COLUMN platform_audit_event.workspace_id; Type: ACL; Schema: hrms_core; Owner: hrms_isolation_owner
--

GRANT SELECT(workspace_id) ON TABLE hrms_core.platform_audit_event TO hrms_isolation_audit_reader;


--
-- Name: COLUMN platform_audit_event.request_method; Type: ACL; Schema: hrms_core; Owner: hrms_isolation_owner
--

GRANT SELECT(request_method) ON TABLE hrms_core.platform_audit_event TO hrms_isolation_audit_reader;


--
-- Name: COLUMN platform_audit_event.request_path; Type: ACL; Schema: hrms_core; Owner: hrms_isolation_owner
--

GRANT SELECT(request_path) ON TABLE hrms_core.platform_audit_event TO hrms_isolation_audit_reader;


--
-- Name: COLUMN platform_audit_event.http_status; Type: ACL; Schema: hrms_core; Owner: hrms_isolation_owner
--

GRANT SELECT(http_status) ON TABLE hrms_core.platform_audit_event TO hrms_isolation_audit_reader;


--
-- Name: COLUMN platform_audit_event.request_id; Type: ACL; Schema: hrms_core; Owner: hrms_isolation_owner
--

GRANT SELECT(request_id) ON TABLE hrms_core.platform_audit_event TO hrms_isolation_audit_reader;


--
-- Name: COLUMN platform_audit_event.remote_address; Type: ACL; Schema: hrms_core; Owner: hrms_isolation_owner
--

GRANT SELECT(remote_address) ON TABLE hrms_core.platform_audit_event TO hrms_isolation_audit_reader;


--
-- Name: COLUMN platform_audit_event.actor_role; Type: ACL; Schema: hrms_core; Owner: hrms_isolation_owner
--

GRANT SELECT(actor_role) ON TABLE hrms_core.platform_audit_event TO hrms_isolation_audit_reader;


--
-- Name: SEQUENCE platform_audit_event_id_seq; Type: ACL; Schema: hrms_core; Owner: hrms_isolation_owner
--

GRANT USAGE ON SEQUENCE hrms_core.platform_audit_event_id_seq TO hrms_isolation_app;


--
-- Name: TABLE platform_sessions; Type: ACL; Schema: hrms_core; Owner: hrms_isolation_owner
--

GRANT SELECT,INSERT,DELETE ON TABLE hrms_core.platform_sessions TO hrms_isolation_app;


--
-- Name: COLUMN platform_sessions.id; Type: ACL; Schema: hrms_core; Owner: hrms_isolation_owner
--

GRANT SELECT(id) ON TABLE hrms_core.platform_sessions TO hrms_isolation_audit_reader;


--
-- Name: COLUMN platform_sessions.user_id; Type: ACL; Schema: hrms_core; Owner: hrms_isolation_owner
--

GRANT SELECT(user_id) ON TABLE hrms_core.platform_sessions TO hrms_isolation_audit_reader;


--
-- Name: COLUMN platform_sessions.expires_at; Type: ACL; Schema: hrms_core; Owner: hrms_isolation_owner
--

GRANT SELECT(expires_at) ON TABLE hrms_core.platform_sessions TO hrms_isolation_audit_reader;


--
-- Name: COLUMN platform_sessions.finance_verified_at; Type: ACL; Schema: hrms_core; Owner: hrms_isolation_owner
--

GRANT UPDATE(finance_verified_at) ON TABLE hrms_core.platform_sessions TO hrms_isolation_app;


--
-- Name: TABLE platform_users; Type: ACL; Schema: hrms_core; Owner: hrms_isolation_owner
--

GRANT SELECT,INSERT,UPDATE ON TABLE hrms_core.platform_users TO hrms_isolation_app;


--
-- Name: COLUMN platform_users.id; Type: ACL; Schema: hrms_core; Owner: hrms_isolation_owner
--

GRANT SELECT(id) ON TABLE hrms_core.platform_users TO hrms_isolation_audit_reader;


--
-- Name: COLUMN platform_users.active; Type: ACL; Schema: hrms_core; Owner: hrms_isolation_owner
--

GRANT SELECT(active) ON TABLE hrms_core.platform_users TO hrms_isolation_audit_reader;


--
-- Name: TABLE platform_workspace; Type: ACL; Schema: hrms_core; Owner: hrms_isolation_owner
--

GRANT SELECT,INSERT,DELETE,UPDATE ON TABLE hrms_core.platform_workspace TO hrms_isolation_app;


--
-- Name: TABLE role; Type: ACL; Schema: hrms_core; Owner: hrms_isolation_owner
--

GRANT SELECT,INSERT,DELETE,UPDATE ON TABLE hrms_core.role TO hrms_isolation_app;


--
-- Name: SEQUENCE role_id_seq; Type: ACL; Schema: hrms_core; Owner: hrms_isolation_owner
--

GRANT USAGE ON SEQUENCE hrms_core.role_id_seq TO hrms_isolation_app;


--
-- Name: TABLE role_permission; Type: ACL; Schema: hrms_core; Owner: hrms_isolation_owner
--

GRANT SELECT,INSERT,DELETE,UPDATE ON TABLE hrms_core.role_permission TO hrms_isolation_app;


--
-- Name: COLUMN role_permission.role_id; Type: ACL; Schema: hrms_core; Owner: hrms_isolation_owner
--

GRANT SELECT(role_id) ON TABLE hrms_core.role_permission TO hrms_isolation_auth_lookup;


--
-- Name: COLUMN role_permission.permission; Type: ACL; Schema: hrms_core; Owner: hrms_isolation_owner
--

GRANT SELECT(permission) ON TABLE hrms_core.role_permission TO hrms_isolation_auth_lookup;


--
-- Name: COLUMN role_permission.tenant_id; Type: ACL; Schema: hrms_core; Owner: hrms_isolation_owner
--

GRANT SELECT(tenant_id) ON TABLE hrms_core.role_permission TO hrms_isolation_auth_lookup;


--
-- Name: TABLE salary_assignment; Type: ACL; Schema: hrms_core; Owner: hrms_isolation_owner
--

GRANT SELECT,INSERT,DELETE,UPDATE ON TABLE hrms_core.salary_assignment TO hrms_isolation_app;


--
-- Name: SEQUENCE salary_assignment_id_seq; Type: ACL; Schema: hrms_core; Owner: hrms_isolation_owner
--

GRANT USAGE ON SEQUENCE hrms_core.salary_assignment_id_seq TO hrms_isolation_app;


--
-- Name: TABLE salary_component; Type: ACL; Schema: hrms_core; Owner: hrms_isolation_owner
--

GRANT SELECT,INSERT,DELETE,UPDATE ON TABLE hrms_core.salary_component TO hrms_isolation_app;


--
-- Name: SEQUENCE salary_component_id_seq; Type: ACL; Schema: hrms_core; Owner: hrms_isolation_owner
--

GRANT USAGE ON SEQUENCE hrms_core.salary_component_id_seq TO hrms_isolation_app;


--
-- Name: TABLE salary_slip; Type: ACL; Schema: hrms_core; Owner: hrms_isolation_owner
--

GRANT SELECT,INSERT,DELETE,UPDATE ON TABLE hrms_core.salary_slip TO hrms_isolation_app;


--
-- Name: SEQUENCE salary_slip_id_seq; Type: ACL; Schema: hrms_core; Owner: hrms_isolation_owner
--

GRANT USAGE ON SEQUENCE hrms_core.salary_slip_id_seq TO hrms_isolation_app;


--
-- Name: TABLE salary_slip_line; Type: ACL; Schema: hrms_core; Owner: hrms_isolation_owner
--

GRANT SELECT,INSERT,DELETE,UPDATE ON TABLE hrms_core.salary_slip_line TO hrms_isolation_app;


--
-- Name: SEQUENCE salary_slip_line_id_seq; Type: ACL; Schema: hrms_core; Owner: hrms_isolation_owner
--

GRANT USAGE ON SEQUENCE hrms_core.salary_slip_line_id_seq TO hrms_isolation_app;


--
-- Name: TABLE salary_structure; Type: ACL; Schema: hrms_core; Owner: hrms_isolation_owner
--

GRANT SELECT,INSERT,DELETE,UPDATE ON TABLE hrms_core.salary_structure TO hrms_isolation_app;


--
-- Name: SEQUENCE salary_structure_id_seq; Type: ACL; Schema: hrms_core; Owner: hrms_isolation_owner
--

GRANT USAGE ON SEQUENCE hrms_core.salary_structure_id_seq TO hrms_isolation_app;


--
-- Name: TABLE salary_structure_line; Type: ACL; Schema: hrms_core; Owner: hrms_isolation_owner
--

GRANT SELECT,INSERT,DELETE,UPDATE ON TABLE hrms_core.salary_structure_line TO hrms_isolation_app;


--
-- Name: SEQUENCE salary_structure_line_id_seq; Type: ACL; Schema: hrms_core; Owner: hrms_isolation_owner
--

GRANT USAGE ON SEQUENCE hrms_core.salary_structure_line_id_seq TO hrms_isolation_app;


--
-- Name: TABLE shift_type; Type: ACL; Schema: hrms_core; Owner: hrms_isolation_owner
--

GRANT SELECT,INSERT,DELETE,UPDATE ON TABLE hrms_core.shift_type TO hrms_isolation_app;


--
-- Name: SEQUENCE shift_type_id_seq; Type: ACL; Schema: hrms_core; Owner: hrms_isolation_owner
--

GRANT USAGE ON SEQUENCE hrms_core.shift_type_id_seq TO hrms_isolation_app;


--
-- Name: TABLE finance_approval; Type: ACL; Schema: hrms_security; Owner: hrms_isolation_owner
--

GRANT SELECT,INSERT ON TABLE hrms_security.finance_approval TO hrms_isolation_app;


--
-- Name: COLUMN finance_approval.id; Type: ACL; Schema: hrms_security; Owner: hrms_isolation_owner
--

GRANT SELECT(id) ON TABLE hrms_security.finance_approval TO hrms_isolation_audit_reader;


--
-- Name: COLUMN finance_approval.tenant_id; Type: ACL; Schema: hrms_security; Owner: hrms_isolation_owner
--

GRANT SELECT(tenant_id) ON TABLE hrms_security.finance_approval TO hrms_isolation_audit_reader;


--
-- Name: COLUMN finance_approval.maker; Type: ACL; Schema: hrms_security; Owner: hrms_isolation_owner
--

GRANT SELECT(maker) ON TABLE hrms_security.finance_approval TO hrms_isolation_audit_reader;


--
-- Name: COLUMN finance_approval.method; Type: ACL; Schema: hrms_security; Owner: hrms_isolation_owner
--

GRANT SELECT(method) ON TABLE hrms_security.finance_approval TO hrms_isolation_audit_reader;


--
-- Name: COLUMN finance_approval.path; Type: ACL; Schema: hrms_security; Owner: hrms_isolation_owner
--

GRANT SELECT(path) ON TABLE hrms_security.finance_approval TO hrms_isolation_audit_reader;


--
-- Name: COLUMN finance_approval.reason; Type: ACL; Schema: hrms_security; Owner: hrms_isolation_owner
--

GRANT SELECT(reason) ON TABLE hrms_security.finance_approval TO hrms_isolation_audit_reader;


--
-- Name: COLUMN finance_approval.status; Type: ACL; Schema: hrms_security; Owner: hrms_isolation_owner
--

GRANT UPDATE(status) ON TABLE hrms_security.finance_approval TO hrms_isolation_app;
GRANT SELECT(status) ON TABLE hrms_security.finance_approval TO hrms_isolation_audit_reader;


--
-- Name: COLUMN finance_approval.checker; Type: ACL; Schema: hrms_security; Owner: hrms_isolation_owner
--

GRANT UPDATE(checker) ON TABLE hrms_security.finance_approval TO hrms_isolation_app;
GRANT SELECT(checker) ON TABLE hrms_security.finance_approval TO hrms_isolation_audit_reader;


--
-- Name: COLUMN finance_approval.created_at; Type: ACL; Schema: hrms_security; Owner: hrms_isolation_owner
--

GRANT SELECT(created_at) ON TABLE hrms_security.finance_approval TO hrms_isolation_audit_reader;


--
-- Name: COLUMN finance_approval.expires_at; Type: ACL; Schema: hrms_security; Owner: hrms_isolation_owner
--

GRANT SELECT(expires_at) ON TABLE hrms_security.finance_approval TO hrms_isolation_audit_reader;


--
-- Name: TABLE finance_event; Type: ACL; Schema: hrms_security; Owner: hrms_isolation_owner
--

GRANT SELECT,INSERT ON TABLE hrms_security.finance_event TO hrms_isolation_app;


--
-- Name: COLUMN finance_event.id; Type: ACL; Schema: hrms_security; Owner: hrms_isolation_owner
--

GRANT SELECT(id) ON TABLE hrms_security.finance_event TO hrms_isolation_audit_reader;


--
-- Name: COLUMN finance_event.tenant_id; Type: ACL; Schema: hrms_security; Owner: hrms_isolation_owner
--

GRANT SELECT(tenant_id) ON TABLE hrms_security.finance_event TO hrms_isolation_audit_reader;


--
-- Name: COLUMN finance_event.actor; Type: ACL; Schema: hrms_security; Owner: hrms_isolation_owner
--

GRANT SELECT(actor) ON TABLE hrms_security.finance_event TO hrms_isolation_audit_reader;


--
-- Name: COLUMN finance_event.actor_role; Type: ACL; Schema: hrms_security; Owner: hrms_isolation_owner
--

GRANT SELECT(actor_role) ON TABLE hrms_security.finance_event TO hrms_isolation_audit_reader;


--
-- Name: COLUMN finance_event.workspace; Type: ACL; Schema: hrms_security; Owner: hrms_isolation_owner
--

GRANT SELECT(workspace) ON TABLE hrms_security.finance_event TO hrms_isolation_audit_reader;


--
-- Name: COLUMN finance_event.action; Type: ACL; Schema: hrms_security; Owner: hrms_isolation_owner
--

GRANT SELECT(action) ON TABLE hrms_security.finance_event TO hrms_isolation_audit_reader;


--
-- Name: COLUMN finance_event.related_id; Type: ACL; Schema: hrms_security; Owner: hrms_isolation_owner
--

GRANT SELECT(related_id) ON TABLE hrms_security.finance_event TO hrms_isolation_audit_reader;


--
-- Name: COLUMN finance_event.path; Type: ACL; Schema: hrms_security; Owner: hrms_isolation_owner
--

GRANT SELECT(path) ON TABLE hrms_security.finance_event TO hrms_isolation_audit_reader;


--
-- Name: COLUMN finance_event.method; Type: ACL; Schema: hrms_security; Owner: hrms_isolation_owner
--

GRANT SELECT(method) ON TABLE hrms_security.finance_event TO hrms_isolation_audit_reader;


--
-- Name: COLUMN finance_event.status; Type: ACL; Schema: hrms_security; Owner: hrms_isolation_owner
--

GRANT SELECT(status) ON TABLE hrms_security.finance_event TO hrms_isolation_audit_reader;


--
-- Name: COLUMN finance_event.ip; Type: ACL; Schema: hrms_security; Owner: hrms_isolation_owner
--

GRANT SELECT(ip) ON TABLE hrms_security.finance_event TO hrms_isolation_audit_reader;


--
-- Name: COLUMN finance_event.request_id; Type: ACL; Schema: hrms_security; Owner: hrms_isolation_owner
--

GRANT SELECT(request_id) ON TABLE hrms_security.finance_event TO hrms_isolation_audit_reader;


--
-- Name: COLUMN finance_event.occurred_at; Type: ACL; Schema: hrms_security; Owner: hrms_isolation_owner
--

GRANT SELECT(occurred_at) ON TABLE hrms_security.finance_event TO hrms_isolation_audit_reader;


--
-- Name: TABLE platform_roles; Type: ACL; Schema: hrms_security; Owner: hrms_isolation_owner
--

GRANT SELECT,INSERT,DELETE,UPDATE ON TABLE hrms_security.platform_roles TO hrms_isolation_app;


--
-- Name: COLUMN platform_roles.user_id; Type: ACL; Schema: hrms_security; Owner: hrms_isolation_owner
--

GRANT SELECT(user_id) ON TABLE hrms_security.platform_roles TO hrms_isolation_audit_reader;


--
-- Name: COLUMN platform_roles.role; Type: ACL; Schema: hrms_security; Owner: hrms_isolation_owner
--

GRANT SELECT(role) ON TABLE hrms_security.platform_roles TO hrms_isolation_audit_reader;


--
-- Name: TABLE signing_key; Type: ACL; Schema: hrms_security; Owner: hrms_isolation_owner
--

GRANT SELECT ON TABLE hrms_security.signing_key TO hrms_isolation_audit_reader;


--
-- PostgreSQL database dump complete
--
