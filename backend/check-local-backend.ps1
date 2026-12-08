param([int]$Port = 8081)

# 0 means HRMS is already running, 1 means occupied, and 2 means free.
$listeners = [System.Net.NetworkInformation.IPGlobalProperties]::GetIPGlobalProperties().GetActiveTcpListeners()
if (-not ($listeners | Where-Object Port -eq $Port)) { exit 2 }

$owners = Get-NetTCPConnection -LocalPort $Port -State Listen -ErrorAction SilentlyContinue |
    Select-Object -ExpandProperty OwningProcess -Unique
foreach ($ownerId in $owners) {
    $process = Get-CimInstance Win32_Process -Filter "ProcessId=$ownerId" -ErrorAction SilentlyContinue
    if ($process.Name -ne 'java.exe' -or $process.CommandLine -notmatch '(?:\bapp\.HrmsApplication\b|\bhrms-[\w.-]+\.jar\b)') {
        continue
    }
    $status = curl.exe --noproxy '*' --max-time 3 --silent --output NUL --write-out '%{http_code}' "http://127.0.0.1:$Port/api/auth/me"
    if ($status -eq '401') {
        Write-Host "HRMS is already running on port $Port. Open http://localhost:5173."
        exit 0
    }
}

Write-Host "Port $Port is already in use. Close the existing listener before starting HRMS on this port."
exit 1
