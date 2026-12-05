param(
    [string]$BaseUrl = 'http://127.0.0.1:5173',
    [string]$Psql = 'C:\Program Files\PostgreSQL\18\bin\psql.exe',
    [string]$DatabaseUser = 'postgres',
    [string]$PlatformUser = 'logavasu'
)

# Run only against a local HRMS instance. Credentials come from the process environment.
$ErrorActionPreference = 'Stop'
if (-not ([Uri]$BaseUrl).IsLoopback) { throw 'Use a loopback HRMS URL.' }
if (-not $env:PGPASSWORD -or -not $env:HRMS_TEST_PLATFORM_PASSWORD) {
  throw 'Set PGPASSWORD and HRMS_TEST_PLATFORM_PASSWORD in this terminal.'
}
$p=$Psql
$tenant=[Guid]::NewGuid().ToString()
$code=('workflow-smoke-'+$tenant.Substring(0,8)).ToUpperInvariant()
$pendingTenant=[Guid]::NewGuid().ToString()
$pendingCode=('workflow-invite-'+$pendingTenant.Substring(0,8)).ToUpperInvariant()
$platformHeaders=$null
$pass=[Convert]::ToHexString([System.Security.Cryptography.RandomNumberGenerator]::GetBytes(20))
function Sql($sql) {
  $sql | & $p -X -w -h 127.0.0.1 -U $DatabaseUser -d hrms -v ON_ERROR_STOP=1 -qAt
  if($LASTEXITCODE){throw 'Smoke-test database operation failed.'}
}
function Req($method,$route,[int]$expected,$headers=$null,$body=$null) {
  $request=@{Uri="$($BaseUrl.TrimEnd('/'))/api$route"; Method=$method; SkipHttpErrorCheck=$true; TimeoutSec=8}
  if($headers){$request.Headers=$headers}
  if($null -ne $body){$request.ContentType='application/json';$request.Body=($body|ConvertTo-Json -Depth 10 -Compress)}
  $res=Invoke-WebRequest @request
  if($res.StatusCode -ne $expected){
    $msg=try{($res.Content|ConvertFrom-Json).message}catch{''}
    throw "$method $route returned $($res.StatusCode), expected $expected. $msg"
  }
  "$method $route → $expected" | Write-Host
  if($res.Content){ return $res.Content|ConvertFrom-Json }
}
function Login($username){
  $data=Req POST '/auth/login' 200 $null @{companyCode=$code;username=$username;password=$pass}
  @{Authorization="Bearer $($data.token)"}
}
try{
 Sql @"
begin;
insert into hrms_core.company (id,code,name,status) values ('$tenant','$code','Disposable workflow smoke test','ACTIVE'),
       ('$pendingTenant','$pendingCode','Disposable invitation smoke test','PENDING');
insert into hrms_core.role (tenant_id,name) values ('$pendingTenant','Company Admin');
insert into hrms_core.role_permission (tenant_id,role_id,permission)
select '$pendingTenant',id,'*' from hrms_core.role where tenant_id='$pendingTenant' and name='Company Admin';
insert into hrms_core.role (tenant_id,name) values
 ('$tenant','Fixture administrator'),('$tenant','Fixture reviewer'),('$tenant','Fixture operator'),('$tenant','Fixture branch operator');
insert into hrms_core.role_permission (tenant_id,role_id,permission)
select '$tenant',r.id,g.permission from hrms_core.role r cross join lateral unnest(
  case r.name
    when 'Fixture administrator' then array['*','sensitive:approve']
    when 'Fixture reviewer' then array['*','sensitive:approve']
    when 'Fixture operator' then array['core:read','core:write']
    else array['core:read','scope:branch'] end
) as g(permission) where r.tenant_id='$tenant';
insert into hrms_core.branch (tenant_id,name) values ('$tenant','Branch A'),('$tenant','Branch B');
insert into hrms_core.employee (tenant_id,employee_code,first_name,date_of_joining,status,branch_id)
select '$tenant',case name when 'Branch A' then 'E-A' else 'E-B' end,name,current_date,'ACTIVE',id
from hrms_core.branch where tenant_id='$tenant';
insert into hrms_core.company_user (tenant_id,username,password_hash,role_id,employee_id,active)
select '$tenant',
  case r.name when 'Fixture administrator' then 'fixture-admin' when 'Fixture reviewer' then 'fixture-reviewer'
    when 'Fixture operator' then 'fixture-user' else 'fixture-branch' end,
  hrms_security.crypt('$pass',hrms_security.gen_salt('bf',10)),r.id,
  case r.name
    when 'Fixture branch operator' then (select id from hrms_core.employee where tenant_id='$tenant' and employee_code='E-A')
    when 'Fixture operator' then (select id from hrms_core.employee where tenant_id='$tenant' and employee_code='E-B')
  end,true
from hrms_core.role r where r.tenant_id='$tenant';
commit;
"@ | Out-Null
 $admin=Login 'fixture-admin'; $reviewer=Login 'fixture-reviewer'; $operator=Login 'fixture-user'; $branch=Login 'fixture-branch'
 $userId=[long](Sql "select id from hrms_core.company_user where tenant_id='$tenant' and username='fixture-user';")
 $branchId=[long](Sql "select id from hrms_core.branch where tenant_id='$tenant' and name='Branch B';")
 $branchEmployee=[long](Sql "select id from hrms_core.employee where tenant_id='$tenant' and employee_code='E-A';")
 $employees=@(Req GET '/core/employees' 200 $branch)
 $branches=@(Req GET '/core/branches' 200 $branch)
 if($employees.Count -ne 1 -or $employees[0].employeeCode -ne 'E-A' -or $branches.Count -ne 1 -or $branches[0].name -ne 'Branch A'){throw 'Branch RLS visibility incorrect.'}
 Req POST "/admin/users/$userId/access" 200 $admin @{reason='Disposable override verification'; changes=@(@{permission='core:delete';effect='DENY'},@{permission='leave:read';effect='ALLOW'},@{permission='payroll:read';effect='ALLOW'})} | Out-Null
 Req GET '/leave/types' 200 $operator | Out-Null
 Req DELETE "/core/branches/$branchId" 403 $operator | Out-Null
 Req GET '/payroll/components' 403 $operator | Out-Null
 $state=Req GET "/admin/users/$userId/access" 200 $admin
 if('!core:delete' -notin $state.effective -or 'leave:read' -notin $state.effective){throw 'Effective access mismatch.'}
 $history=Req GET '/admin/access' 200 $admin
 $pending=($history.changes|Where-Object permission -eq 'payroll:read').id
 Req POST "/admin/access/$pending/decision" 403 $admin @{approved=$true} | Out-Null
 Req POST "/admin/access/$pending/decision" 200 $reviewer @{approved=$true} | Out-Null
 Req GET '/payroll/components' 428 $operator | Out-Null
 $created=Req POST '/admin/access/roles' 200 $admin @{values=@{name='Fixture basic role';description='';permissions=@('core:read')}}
 if($created.pending -or -not $created.roleId){throw 'Ordinary role was not created.'}
 $roleGrant=Req POST '/admin/access/roles' 200 $admin @{roleId=$created.roleId;reason='Disposable role grant';values=@{name='Fixture basic role';description='';permissions=@('core:read','payroll:read')}}
 if(-not $roleGrant.pending){throw 'Sensitive role grant was not queued.'}
 $history=Req GET '/admin/access' 200 $reviewer
 $roleRequest=($history.roleChanges|Where-Object { $_.role_id -eq $created.roleId -and $_.status -eq 'PENDING' }).id
 Req POST "/admin/access/roles/$roleRequest/decision" 403 $admin @{approved=$true} | Out-Null
 Req POST "/admin/access/roles/$roleRequest/decision" 200 $reviewer @{approved=$true} | Out-Null
 $assignment=Req POST "/admin/users/$userId/access/role" 200 $admin @{roleId=$created.roleId;reason='Disposable role assignment'}
 if(-not $assignment.pending){throw 'Sensitive role assignment was not queued.'}
 $history=Req GET '/admin/access' 200 $reviewer
 $assignmentRequest=($history.roleChanges|Where-Object { $_.target_user_id -eq $userId -and $_.status -eq 'PENDING' }).id
 Req POST "/admin/access/roles/$assignmentRequest/decision" 200 $reviewer @{approved=$true} | Out-Null
 $state=Req GET '/auth/me' 200 $operator
 if($state.role -ne 'Fixture basic role'){throw 'Approved role assignment did not take effect.'}
 $returns=Req POST "/admin/users/$userId/access" 200 $admin @{reason='Disposable expiry verification';changes=@(@{permission='attendance:read';effect='ALLOW';expiresAt=[DateTimeOffset]::UtcNow.AddSeconds(4).ToString('o')})}
 Req GET '/attendance/records' 200 $operator | Out-Null
 Start-Sleep -Seconds 5
 Req GET '/attendance/records' 403 $operator | Out-Null

 Req GET '/core/headcount-report' 200 $branch | ForEach-Object {
   if ($_.branch -ne 'Branch A') { throw 'Headcount reported an employee outside the authorized branch.' }
 }
 $today=[DateTime]::UtcNow.ToString('yyyy-MM-dd')
 Req GET "/attendance/report?from=$today&to=$today" 200 $admin | Out-Null
 Req GET "/leave/report?employeeId=$branchEmployee&date=$today" 200 $admin | Out-Null
 Req GET '/leave/report/employees' 200 $admin | Out-Null
 Req POST '/sensitive/step-up' 200 $admin @{password=$pass} | Out-Null
 Req GET "/payroll/report?year=$([DateTime]::UtcNow.Year)" 200 $admin | Out-Null

 Req POST '/me/workflow/delegations' 200 $admin @{module='expense';delegateId=$userId;
    expiresAt=[DateTimeOffset]::UtcNow.AddMinutes(10).ToString('o');reason='Disposable leave coverage'} | Out-Null
 $state=Req GET '/auth/me' 200 $operator
 if('@expense:approve' -notin $state.permissions -or '@expense:pay' -in $state.permissions){throw 'Delegated rights are incorrect.'}
 Sql @"
insert into hrms_core.expense_claim(tenant_id,employee_id,claim_date,status,total_amount,created_at)
select '$tenant',id,current_date,'PENDING',10,current_timestamp from hrms_core.employee where tenant_id='$tenant';
insert into hrms_core.employee_advance(tenant_id,employee_id,advance_date,status,amount,created_at)
select '$tenant',id,current_date,'PENDING',20,current_timestamp from hrms_core.employee where tenant_id='$tenant';
"@ | Out-Null
 $ownClaim=Sql "select c.id from hrms_core.expense_claim c join hrms_core.employee e on e.id=c.employee_id and e.tenant_id=c.tenant_id where c.tenant_id='$tenant' and e.employee_code='E-B';"
 $otherClaim=Sql "select c.id from hrms_core.expense_claim c where c.tenant_id='$tenant' and c.employee_id=$branchEmployee;"
 $otherAdvance=Sql "select a.id from hrms_core.employee_advance a where a.tenant_id='$tenant' and a.employee_id=$branchEmployee;"
 $allRequests=Req GET '/me/workflow/inbox' 200 $operator
 if($allRequests.items.Count -ne 2 -or -not ($allRequests.items | Where-Object kind -eq 'advance')){
   throw 'Delegated inbox should show the other company employee expense claim and advance only.'
 }
 Req POST "/expense/claims/$ownClaim/approve" 403 $operator @{remarks=''} | Out-Null
 Req POST "/expense/claims/$otherClaim/approve" 200 $operator @{remarks='Fixture decision'} | Out-Null
 Req POST "/expense/claims/$otherClaim/pay" 403 $operator | Out-Null
 Req POST "/expense/advances/$otherAdvance/reject" 200 $operator | Out-Null
 $delegations=Req GET '/me/workflow/delegations' 200 $admin
 $delegation=($delegations.entries|Where-Object outgoing).id
 Req DELETE "/me/workflow/delegations/$delegation" 200 $admin | Out-Null
 $state=Req GET '/auth/me' 200 $operator
 if('@expense:approve' -in $state.permissions){throw 'Revoked delegation is still effective.'}
 Req POST '/me/workflow/reminder' 200 $admin @{dueAt=[DateTimeOffset]::UtcNow.AddSeconds(5).ToString('o')} | Out-Null

 $onboard=Req POST '/core/lifecycle' 200 $admin @{employeeId=$branchEmployee;kind='ONBOARDING';effectiveDate=$today}
 Req PUT "/core/lifecycle/$($onboard.id)/complete" 400 $admin | Out-Null
 Req POST "/core/lifecycle/$($onboard.id)/tasks" 200 $admin @{category='DOCUMENT';title='Verify a training record'} | Out-Null
 foreach($item in @(Req GET "/core/lifecycle/$($onboard.id)/tasks" 200 $admin)){
   Req PUT "/core/lifecycle/$($onboard.id)/tasks/$($item.id)" 200 $admin @{completed=$true;note='Disposable fixture check'} | Out-Null
 }
 Req PUT "/core/lifecycle/$($onboard.id)/complete" 200 $admin | Out-Null
 $offboard=Req POST '/core/lifecycle' 200 $admin @{employeeId=$branchEmployee;kind='OFFBOARDING';effectiveDate=$today}
 foreach($item in @(Req GET "/core/lifecycle/$($offboard.id)/tasks" 200 $admin)){
   Req PUT "/core/lifecycle/$($offboard.id)/tasks/$($item.id)" 200 $admin @{completed=$true} | Out-Null
 }
 Req PUT "/core/lifecycle/$($offboard.id)/complete" 200 $admin | Out-Null
 Req GET '/auth/me' 401 $branch | Out-Null
 Req POST '/auth/login' 401 $null @{companyCode=$code;username='fixture-branch';password=$pass} | Out-Null

 $platform=Req POST '/platform/auth/login' 200 $null @{username=$PlatformUser;password=$env:HRMS_TEST_PLATFORM_PASSWORD}
 $platformHeaders=@{Authorization="Bearer $($platform.token)"}
 $first=Req POST "/platform/companies/$pendingTenant/invitation/local" 200 $platformHeaders @{adminEmail='original@example.test'}
 $second=Req POST "/platform/companies/$pendingTenant/invitation/local" 200 $platformHeaders @{adminEmail='replacement@example.test'}
 $oldToken=([Uri]$first.link).Fragment.TrimStart('#')
 $newToken=([Uri]$second.link).Fragment.TrimStart('#')
 Req POST '/auth/accept-admin-invite' 400 $null @{token=$oldToken;password=$pass} | Out-Null
 Req POST '/auth/accept-admin-invite' 200 $null @{token=$newToken;password=$pass} | Out-Null
 Req POST '/auth/accept-admin-invite' 400 $null @{token=$newToken;password=$pass} | Out-Null
 Req POST '/auth/login' 200 $null @{companyCode=$pendingCode;username='replacement@example.test';password=$pass} | Out-Null
 Req POST '/auth/login' 401 $null @{companyCode=$pendingCode;username='fixture-admin';password=$pass} | Out-Null

 $reminderDelivered=$false
 for($attempt=0;$attempt -lt 40;$attempt++){
   if((Sql "select count(*) from hrms_core.notification where tenant_id='$tenant' and title='Review pending approvals';") -eq '1'){
     $reminderDelivered=$true
     break
   }
   Start-Sleep -Seconds 2
 }
 if(-not $reminderDelivered){throw 'Scheduled approval reminder did not become an in-app notification.'}
 'PASS: isolation, CRUD, access expiry and reviews, reports, delegation, reminder, lifecycle and invitation recovery.'
} finally {
 if($platformHeaders) {
   try { Req POST '/platform/logout' 200 $platformHeaders | Out-Null }
   catch { Write-Warning 'Could not sign out the temporary platform session.' }
 }
 Sql @"
begin;
delete from hrms_core.approval_reminder where tenant_id='$tenant';
delete from hrms_core.approval_delegation where tenant_id='$tenant';
delete from hrms_core.employee_lifecycle_task where tenant_id='$tenant';
delete from hrms_core.employee_lifecycle where tenant_id='$tenant';
delete from hrms_core.expense_claim where tenant_id='$tenant';
delete from hrms_core.employee_advance where tenant_id='$tenant';
delete from hrms_core.notification where tenant_id='$tenant';
delete from hrms_core.company_admin_invitation where tenant_id='$pendingTenant';
delete from hrms_core.platform_audit_event where tenant_id in ('$tenant','$pendingTenant');
delete from hrms_core.company_access_change where tenant_id='$tenant';
delete from hrms_core.company_role_access_request where tenant_id='$tenant';
delete from hrms_security.finance_event where tenant_id='$tenant';
delete from hrms_core.company_session where tenant_id in ('$tenant','$pendingTenant');
delete from hrms_core.audit_log where tenant_id in ('$tenant','$pendingTenant');
delete from hrms_core.company_user where tenant_id in ('$tenant','$pendingTenant');
delete from hrms_core.role_permission where tenant_id in ('$tenant','$pendingTenant');
delete from hrms_core.role where tenant_id in ('$tenant','$pendingTenant');
delete from hrms_core.employee where tenant_id='$tenant';
delete from hrms_core.branch where tenant_id='$tenant';
delete from hrms_core.company where id='$tenant' and code='$code';
commit;
delete from hrms_core.company where id='$pendingTenant' and code='$pendingCode';
select count(*) from hrms_core.company where id in ('$tenant','$pendingTenant');
"@ | ForEach-Object { "Temporary company remaining: $_" }
}
