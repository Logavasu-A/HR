param(
    [string]$PostgresBin = 'C:\Program Files\PostgreSQL\18\bin',
    [string]$DatabaseUser = 'postgres'
)

# Read the live database, then run all writes in a temporary PostgreSQL cluster.
$ErrorActionPreference = 'Stop'
$sourcePassword = $env:PGPASSWORD
if ([string]::IsNullOrEmpty($sourcePassword)) { throw 'Set PGPASSWORD for the source database.' }

function Invoke-Pg([string]$program, [string[]]$arguments) {
    & (Join-Path $PostgresBin "$program.exe") @arguments
    if ($LASTEXITCODE -ne 0) { throw "$program failed with exit code $LASTEXITCODE." }
}

$scratch = Join-Path $PSScriptRoot '.local'
New-Item -ItemType Directory -Path $scratch -Force | Out-Null
$scratch = (Resolve-Path -LiteralPath $scratch).Path
$work = Join-Path $scratch ('recovery-check-' + [Guid]::NewGuid())
New-Item -ItemType Directory -Path $work | Out-Null
$cluster = Join-Path $work 'cluster'
$passwordFile = Join-Path $work 'password'
$dump = Join-Path $work 'hrms.dump'
$roles = Join-Path $work 'roles.sql'
$serverLog = Join-Path $work 'postgres.log'
$serverError = Join-Path $work 'postgres-error.log'
$started = $false
$probe = [Net.Sockets.TcpListener]::new([Net.IPAddress]::Loopback, 0)

$inventory = @'
select concat_ws('|',n.nspname,c.relname,c.relkind,c.relrowsecurity,c.relforcerowsecurity,
    owner.rolname,array(select x::text from unnest(c.relacl) x order by x::text)::text)
from pg_class c join pg_namespace n on n.oid=c.relnamespace join pg_roles owner on owner.oid=c.relowner
where n.nspname in ('hrms_core','hrms_security','hrms_archive') and c.relkind in ('r','p','v','m','S')
union all
select concat_ws('|',n.nspname,c.relname,k.conname,
    regexp_replace(regexp_replace(regexp_replace(pg_get_constraintdef(k.oid),
        $rx$\(('(?:[^']|'')*')::character varying\)::text$rx$, '\1', 'g'),
        $rx$('(?:[^']|'')*')::character varying$rx$, '\1', 'g'),
        $rx$\((ARRAY\[[^]]*\])\)::text\[\]$rx$, '\1', 'g'),k.convalidated)
from pg_constraint k join pg_class c on c.oid=k.conrelid join pg_namespace n on n.oid=c.relnamespace
where n.nspname in ('hrms_core','hrms_security','hrms_archive')
union all
select concat_ws('|',schemaname,tablename,indexname,indexdef)
from pg_indexes where schemaname in ('hrms_core','hrms_security','hrms_archive')
union all
select concat_ws('|',schemaname,tablename,policyname,permissive,roles,cmd,qual,with_check)
from pg_policies where schemaname in ('hrms_core','hrms_security','hrms_archive')
union all
select concat_ws('|',n.nspname,p.proname,pg_get_function_identity_arguments(p.oid),
    md5(pg_get_functiondef(p.oid)),p.prosecdef,owner.rolname,
    array(select x::text from unnest(p.proacl) x order by x::text)::text)
from pg_proc p join pg_namespace n on n.oid=p.pronamespace join pg_roles owner on owner.oid=p.proowner
where n.nspname in ('hrms_core','hrms_security','hrms_archive') and p.prokind in ('f','p')
order by 1;
'@
$dataCheck = @'
select 'company|' || count(*) || '|' || md5(coalesce(string_agg(id::text, ',' order by id), '')) from hrms_core.company
union all
select 'employee|' || count(*) || '|' || md5(coalesce(string_agg(id::text, ',' order by id), '')) from hrms_core.employee
union all
select 'company_user|' || count(*) || '|' || md5(coalesce(string_agg(id::text, ',' order by id), '')) from hrms_core.company_user
order by 1;
'@
$columnQuery = @'
select concat_ws('|',table_name,column_name,data_type,is_nullable)
from information_schema.columns where table_schema =
'@

try {
    $probe.Start()
    $port = $probe.LocalEndpoint.Port
    $probe.Stop()
    $source = @('-h','127.0.0.1','-p','5432','-U',$DatabaseUser,'-w')
    $sourcePsql = @('-X','-qAt','-v','ON_ERROR_STOP=1') + $source + @('-d','hrms')
    $target = @('-h','127.0.0.1','-p',"$port",'-U','recovery_admin','-w')
    $targetPsql = @('-X','-qAt','-v','ON_ERROR_STOP=1') + $target
    if ($port -eq 5432) { throw 'The recovery server must use its own port.' }

    $expected = @(Invoke-Pg psql ($sourcePsql + @('-c',$inventory)))
    $expectedColumns = @(Invoke-Pg psql ($sourcePsql + @('-c',"$columnQuery 'hrms_core' order by 1")))
    $expectedData = @(Invoke-Pg psql ($sourcePsql + @('-c',$dataCheck)))
    Invoke-Pg pg_dump ($source + @('-d','hrms','-Fc','-f',$dump))
    if (Compare-Object $expectedData @(Invoke-Pg psql ($sourcePsql + @('-c',$dataCheck))) -CaseSensitive) {
        throw 'Company, user, or employee records changed during backup. Run the rehearsal again.'
    }
    Invoke-Pg pg_dumpall ($source + @('--roles-only','--no-role-passwords','-f',$roles))

    $env:PGPASSWORD = [Convert]::ToHexString([Security.Cryptography.RandomNumberGenerator]::GetBytes(32))
    Set-Content -LiteralPath $passwordFile -Value $env:PGPASSWORD -Encoding ascii
    Invoke-Pg initdb @('-D',$cluster,'-U','recovery_admin','--auth=scram-sha-256',"--pwfile=$passwordFile",'--encoding=UTF8','--locale=C') | Out-Null
    Remove-Item -LiteralPath $passwordFile
    $server = Start-Process -FilePath (Join-Path $PostgresBin 'postgres.exe') -WindowStyle Hidden -PassThru `
        -ArgumentList @('-D',"`"$cluster`"",'-p',"$port",'-h','127.0.0.1') `
        -RedirectStandardOutput $serverLog -RedirectStandardError $serverError
    $started = $true
    $ready = $false
    for ($attempt = 0; $attempt -lt 40 -and -not $server.HasExited; $attempt++) {
        & (Join-Path $PostgresBin 'pg_isready.exe') -q -h 127.0.0.1 -p $port -U recovery_admin -d postgres -t 1
        if ($LASTEXITCODE -eq 0) { $ready = $true; break }
        Start-Sleep -Milliseconds 250
    }
    if (-not $ready) { throw "The temporary PostgreSQL cluster did not start. See $serverError." }
    Invoke-Pg psql ($targetPsql + @('-d','postgres','-f',$roles)) | Out-Null
    Invoke-Pg createdb ($target + @('restored_hrms'))
    Invoke-Pg pg_restore ($target + @('-d','restored_hrms','--role=postgres','--exit-on-error',$dump)) | Out-Null

    $restored = @(Invoke-Pg psql ($targetPsql + @('-d','restored_hrms','-c',$inventory)))
    $restoreDelta = @(Compare-Object $expected $restored -CaseSensitive)
    if ($restoreDelta.Count) {
        $restoreDelta | Select-Object -First 12 | ForEach-Object { "$($_.SideIndicator) $($_.InputObject)" }
        throw "Restored catalog differs from the source catalog in $($restoreDelta.Count) entries."
    }
    $restoredColumns = @(Invoke-Pg psql ($targetPsql + @('-d','restored_hrms','-c',"$columnQuery 'hrms_core' order by 1")))
    if (Compare-Object $expectedColumns $restoredColumns -CaseSensitive) {
        throw 'Restored core columns differ from the source.'
    }
    if (Compare-Object $expectedData @(Invoke-Pg psql ($targetPsql + @('-d','restored_hrms','-c',$dataCheck))) -CaseSensitive) {
        throw 'Restored company, user, or employee identifiers differ from the source.'
    }
    Invoke-Pg psql ($targetPsql + @('-d','restored_hrms','-f',(Join-Path $PSScriptRoot 'sql/check-local-upgrades.sql')))
    "Restored database matches $($restored.Count) catalog entries."
    'Company, company-user, and employee record counts and IDs also match.'

    Invoke-Pg createdb ($target + @('schema_only_hrms'))
    Invoke-Pg pg_restore ($target + @('-d','schema_only_hrms','--role=postgres','--schema-only','--exit-on-error',$dump)) | Out-Null
    $schemaOnly = @(Invoke-Pg psql ($targetPsql + @('-d','schema_only_hrms','-c',$inventory)))
    if (Compare-Object $restored $schemaOnly -CaseSensitive) {
        throw 'Schema-only restore differs from the restored HRMS catalog.'
    }
    $schemaOnlyColumns = @(Invoke-Pg psql ($targetPsql + @('-d','schema_only_hrms','-c',"$columnQuery 'hrms_core' order by 1")))
    if (Compare-Object $restoredColumns $schemaOnlyColumns -CaseSensitive) {
        throw 'Schema-only core columns differ from the source.'
    }
    if (@(Invoke-Pg psql ($targetPsql + @('-d','schema_only_hrms','-c',$dataCheck))) -match '\|[1-9][0-9]*\|') {
        throw 'Schema-only restore unexpectedly contains company, user, or employee records.'
    }
    "Schema-only restore matches all $($schemaOnly.Count) catalog entries."

    Invoke-Pg createdb ($target + @('fresh_hrms'))
    $migrations = Get-ChildItem (Join-Path $PSScriptRoot 'src/resources/db/migration') -Filter 'V*__*.sql' |
        Sort-Object { [int]($_.BaseName -replace '^V(\d+)__.*$', '$1') }
    foreach ($migration in $migrations) {
        Invoke-Pg psql ($targetPsql + @('-d','fresh_hrms','--single-transaction','-f',$migration.FullName)) | Out-Null
    }
    "Fresh database replayed $($migrations.Count) versioned SQL migrations."
    $fresh = @(Invoke-Pg psql ($targetPsql + @('-d','fresh_hrms','-c',"$columnQuery 'public' and table_name <> 'flyway_schema_history' order by 1")))
    $local = @($restoredColumns | Where-Object { $_ -notlike 'flyway_schema_history|*' })
    $delta = @(Compare-Object $fresh $local -CaseSensitive)
    "Column comparison found $($delta.Count) differences between the migration baseline and the consolidated schema."
    $delta | Select-Object -First 30
    $localRls = @(Invoke-Pg psql ($targetPsql + @('-d','restored_hrms','-c',"select count(*) from pg_class where relnamespace='hrms_core'::regnamespace and relforcerowsecurity")))[0]
    $freshRls = @(Invoke-Pg psql ($targetPsql + @('-d','fresh_hrms','-c',"select count(*) from pg_class where relnamespace='public'::regnamespace and relforcerowsecurity")))[0]
    "Forced row-level security tables: restored=$localRls, fresh migration baseline=$freshRls."
} finally {
    $probe.Stop()
    $env:PGPASSWORD = $sourcePassword
    if ($started -and -not $server.HasExited) {
        Invoke-Pg pg_ctl @('-D',$cluster,'-m','fast','-w','stop') | Out-Null
    }
    if (Test-Path -LiteralPath $work -PathType Container) {
        $resolved = (Resolve-Path -LiteralPath $work).Path
        if ([IO.Path]::GetDirectoryName($resolved) -ne $scratch) { throw 'Unexpected recovery directory.' }
        Remove-Item -LiteralPath $resolved -Recurse -Force
    }
}
