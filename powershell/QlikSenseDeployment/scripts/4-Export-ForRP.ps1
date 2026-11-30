# Stage 4: Eksporterer de apps, der er markeret med RP, fra Prod til RP-share med data.
param([Parameter(Mandatory)][string]$PackagePath)
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'QlikDeploy.psm1') -Force
$cfg = Get-QlikDeployConfig
$manifest = Get-Content (Join-Path $PackagePath 'manifest.json') -Raw | ConvertFrom-Json

$rpApps = @($manifest.Apps | Where-Object { $_.RP })
if ($rpApps.Count -eq 0) { Write-Log "No apps in this release are marked $($cfg.RPPropertyName) = $($cfg.RPPropertyValue) - nothing to export for RP"; return }

$target = Join-Path $cfg.RPSharePath "RP_$($manifest.ReleaseId)"
New-Item -ItemType Directory -Path $target -Force | Out-Null

Connect-QlikQRS -HostName $cfg.ProdHost
foreach ($a in $rpApps) {
    $app = Find-QrsApp -Name $a.Name -StreamName $cfg.ProdStream
    if (-not $app) { throw "'$($a.Name)' not found in stream '$($cfg.ProdStream)'." }
    Export-QrsApp -AppId $app.id -FilePath (Join-Path $target $a.File) -IncludeData
    Write-Log "Exported '$($a.Name)' to $target"
}
