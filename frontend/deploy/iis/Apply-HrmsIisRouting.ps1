#Requires -RunAsAdministrator
param([int]$Port = 8001)

$ErrorActionPreference = 'Stop'
$iis = Join-Path $env:windir 'System32\inetsrv'
Add-Type -Path (Join-Path $iis 'Microsoft.Web.Administration.dll')
$manager = [Microsoft.Web.Administration.ServerManager]::new()
try {
    $sites = @($manager.Sites | Where-Object {
        $_.Bindings | Where-Object { $_.Protocol -in 'http', 'https' -and $_.EndPoint.Port -eq $Port }
    })
    if ($sites.Count -ne 1) { throw "Expected exactly one IIS site bound to port $Port." }
    $site = $sites[0]
    $root = [Environment]::ExpandEnvironmentVariables($site.Applications['/'].VirtualDirectories['/'].PhysicalPath)
    if (!(Test-Path -LiteralPath (Join-Path $root 'index.html') -PathType Leaf)) {
        throw "The IIS site '$($site.Name)' does not have an index.html in its root."
    }
    if ((Get-Content -LiteralPath (Join-Path $root 'index.html') -Raw) -notmatch '<title>\s*HRMS\s*</title>') {
        throw "The IIS site '$($site.Name)' does not appear to serve HRMS."
    }
    $proxy = $manager.GetApplicationHostConfiguration().GetSection('system.webServer/proxy')
    if (!$proxy.ElementTagName) { throw 'Install IIS Application Request Routing first.' }
    $path = Join-Path $root 'web.config'
    [xml]$template = Get-Content -LiteralPath (Join-Path $PSScriptRoot 'web.config') -Raw
    if (Test-Path -LiteralPath $path) {
        $backup = Join-Path (Join-Path $PSScriptRoot '../../../backend/.local') "iis-web-config-$(Get-Date -Format 'yyyyMMdd-HHmmss-fff').bak"
        Copy-Item -LiteralPath $path -Destination $backup
        [xml]$config = Get-Content -LiteralPath $path -Raw
    } else {
        [xml]$config = '<configuration />'
    }
    function Ensure-Element([System.Xml.XmlElement]$parent, [string]$name) {
        $element = $parent.SelectSingleNode($name)
        if (!$element) { $element = $parent.AppendChild($config.CreateElement($name)) }
        return $element
    }
    $server = Ensure-Element $config.DocumentElement 'system.webServer'
    $errors = Ensure-Element $server 'httpErrors'
    $errors.SetAttribute('existingResponse', 'PassThrough')
    $rewrite = Ensure-Element $server 'rewrite'
    $rules = Ensure-Element $rewrite 'rules'
    $prepared = @($template.SelectNodes('/configuration/system.webServer/rewrite/rules/rule'))
    for ($index = $prepared.Count - 1; $index -ge 0; $index--) {
        $rule = $prepared[$index]
        foreach ($existing in @($rules.SelectNodes("rule[@name='$($rule.name)']"))) {
            [void]$rules.RemoveChild($existing)
        }
        $firstRule = $rules.SelectSingleNode('rule')
        [void]$rules.InsertBefore($config.ImportNode($rule, $true), $firstRule)
    }
    if (!$proxy['enabled']) {
        $proxy['enabled'] = $true
        $manager.CommitChanges()
    }
    $config.Save($path)
    Write-Host "HRMS routing applied to IIS site '$($site.Name)' on port $Port."
} finally {
    $manager.Dispose()
}
