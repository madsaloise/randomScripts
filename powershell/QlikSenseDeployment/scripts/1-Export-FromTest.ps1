# Stage 1: exporterer alle apps på Test, der er markeret med release custom property OG publiceret i release stream (TestStream i config.psd1), med data. 
# Markerede apps andre steder springes over med advarsel.
# Filer indeholder data hvis 
# Skriver og publicerer de eksporterede apps til -OutputPath (artifact).
param(
    [Parameter(Mandatory)][string]$OutputPath,
    [string]$ReleaseId = $(if ($env:BUILD_BUILDNUMBER) { $env:BUILD_BUILDNUMBER } else { Get-Date -Format 'yyyyMMdd-HHmmss' })
)
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'QlikDeploy.psm1') -Force
$cfg = Get-QlikDeployConfig

Connect-QlikQRS -HostName $cfg.TestHost
$marked = @(Find-QrsMarkedApp -PropertyName $cfg.ReleasePropertyName -PropertyValue $cfg.ReleasePropertyValue)
$apps = @($marked | Where-Object { $_.stream -and $_.stream.name -eq $cfg.TestStream })

# Tjekker om de er i korrekt stream. Angiver hvilke, der er i forkerte streams
foreach ($skipped in @($marked | Where-Object { $apps -notcontains $_ })) {
    $where = if ($skipped.stream) { "stream '$($skipped.stream.name)'" } else { 'not published' }
    Write-Log "Skipped '$($skipped.name)' ($where): marked, but not in stream '$($cfg.TestStream)'" -Warning
}

if ($apps.Count -eq 0) { throw "No apps in stream '$($cfg.TestStream)' on Test are marked $($cfg.ReleasePropertyName) = $($cfg.ReleasePropertyValue)." }
$dupes = @($apps | Group-Object name | Where-Object { $_.Count -gt 1 } | ForEach-Object { $_.Name })
if ($dupes) { throw "Several marked apps share a name: $($dupes -join ', '). Names must be unique." }

New-Item -ItemType Directory -Path $OutputPath -Force | Out-Null
$entries = foreach ($app in $apps) {
    $file = ($app.name -replace '[\\/:*?"<>|]', '_') + '.qvf' #Omdøber ulovlige tegn i filnavnet
    $rp = @($app.customProperties | Where-Object { $_.definition.name -eq $cfg.RPPropertyName -and $_.value -eq $cfg.RPPropertyValue }).Count -gt 0
    Write-Log "Exporting '$($app.name)' (RP: $rp)"
    Export-QrsApp -AppId $app.id -FilePath (Join-Path $OutputPath $file) -IncludeData
    [ordered]@{ Name = $app.name; File = $file; TestAppId = $app.id; RP = $rp }
}

[ordered]@{ ReleaseId = $ReleaseId; Apps = @($entries) } |
    ConvertTo-Json -Depth 5 | Set-Content -Path (Join-Path $OutputPath 'manifest.json') -Encoding UTF8

Write-Log "Release $ReleaseId : exported $($apps.Count) app(s)"