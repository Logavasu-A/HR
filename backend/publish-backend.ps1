# Publishes the backend so Windows starts it by itself. Run in PowerShell as Administrator.
# Build first:  .\mvn.cmd package -DskipTests
# Run this again after every new build. Uses the built-in Task Scheduler; nothing to download.
param([string]$Folder = 'C:\hrms', [string]$TaskName = 'HRMS Backend', [int]$Port = 8081)
$ErrorActionPreference = 'Stop'

$admin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $admin) { throw 'Open PowerShell with "Run as administrator", then run this script again.' }

$jar = Join-Path $PSScriptRoot 'target\hrms-0.1.0.jar'
if (-not (Test-Path $jar)) { throw 'Build the backend first: .\mvn.cmd package -DskipTests' }
# Settings and passwords stay in this folder; the backend reads them from here.
if (-not (Test-Path (Join-Path $PSScriptRoot 'application-local.properties'))) { throw 'application-local.properties is missing.' }
$java = (Get-Command java.exe).Source

# Stop the previous published copy, then make sure nothing else holds the port.
if (Get-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue) {
    Stop-ScheduledTask -TaskName $TaskName
    Start-Sleep -Seconds 5
}
if (Get-NetTCPConnection -State Listen -LocalPort $Port -ErrorAction SilentlyContinue) {
    throw "Port $Port is in use. Press Ctrl-C in the terminal that runs the backend, then run this script again."
}

New-Item -ItemType Directory -Force (Join-Path $Folder 'logs') | Out-Null
Copy-Item $jar (Join-Path $Folder 'hrms.jar') -Force
# The task runs as the low-privilege "Local Service" account, which needs to write logs.
icacls (Join-Path $Folder 'logs') /grant '*S-1-5-19:(OI)(CI)M' | Out-Null

$log = Join-Path $Folder 'logs\hrms.log'
$action = New-ScheduledTaskAction -Execute $java -WorkingDirectory $PSScriptRoot `
    -Argument "-jar `"$(Join-Path $Folder 'hrms.jar')`" --logging.file.name=`"$log`""
$trigger = New-ScheduledTaskTrigger -AtStartup
$principal = New-ScheduledTaskPrincipal -UserId 'NT AUTHORITY\LOCALSERVICE' -LogonType ServiceAccount
# No time limit; retry if the database is not ready yet or the backend stops with an error.
$settings = New-ScheduledTaskSettingsSet -ExecutionTimeLimit ([TimeSpan]::Zero) -RestartCount 10 `
    -RestartInterval (New-TimeSpan -Minutes 1) -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries
Register-ScheduledTask -TaskName $TaskName -Action $action -Trigger $trigger -Principal $principal -Settings $settings -Force | Out-Null
Start-ScheduledTask -TaskName $TaskName

$code = 0
foreach ($i in 1..45) {
    Start-Sleep -Seconds 2
    try { Invoke-WebRequest "http://127.0.0.1:$Port/api/auth/me" -UseBasicParsing -TimeoutSec 3 | Out-Null; $code = 200 }
    catch { if ($_.Exception.Response) { $code = [int]$_.Exception.Response.StatusCode } }
    if ($code) { break }
}
if ($code -eq 401) { Write-Host "Backend is running (401 as expected). Log: $log" }
else {
    Write-Host "Backend did not answer. Last log lines:"
    if (Test-Path $log) { Get-Content $log -Tail 30 }
    exit 1
}
