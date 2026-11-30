# Stage 3: Promoverer apps fra Preprod til Prod ved brug af qrs\app\copy og qrs\app\import\replace
param([Parameter(Mandatory)][string]$PackagePath)
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'QlikDeploy.psm1') -Force
$cfg = Get-QlikDeployConfig
$manifest = Get-Content (Join-Path $PackagePath 'manifest.json') -Raw | ConvertFrom-Json

Connect-QlikQRS -HostName $cfg.ProdHost
Backup-QlikApp -Apps @($manifest.Apps) -StreamName $cfg.ProdStream -IncludeData:$cfg.BackupWithData `
               -Path (Join-Path $cfg.BackupPath "$($manifest.ReleaseId)\Prod")

foreach ($a in @($manifest.Apps)) {
    Write-Log "--- $($a.Name)"
    $source = Find-QrsApp -Name $a.Name -StreamName $cfg.PreprodStream
    if (-not $source) { throw "'$($a.Name)' not found in stream '$($cfg.PreprodStream)'." }
    $staging = Copy-QrsApp -AppId $source.id -Name "$($a.Name) [staging $($manifest.ReleaseId)]"   # server-side copy inkl. data
    Install-QlikApp -StagingAppId $staging.id -Name $a.Name -StreamName $cfg.ProdStream | Out-Null
}
Write-Log "Release $($manifest.ReleaseId) is in Prod"
