# Stage 2: Importerer i preprod ved brug af qrs\app\import\replace
param([Parameter(Mandatory)][string]$PackagePath)
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'QlikDeploy.psm1') -Force
$cfg = Get-QlikDeployConfig
$manifest = Get-Content (Join-Path $PackagePath 'manifest.json') -Raw | ConvertFrom-Json

Connect-QlikQRS -HostName $cfg.ProdHost
Backup-QlikApp -Apps @($manifest.Apps) -StreamName $cfg.PreprodStream -IncludeData:$cfg.BackupWithData `
               -Path (Join-Path $cfg.BackupPath "$($manifest.ReleaseId)\Preprod")

foreach ($a in @($manifest.Apps)) {
    Write-Log "--- $($a.Name)"
    $staging = Import-QrsApp -FilePath (Join-Path $PackagePath $a.File) -Name "$($a.Name) [staging $($manifest.ReleaseId)]"
    $appId = Install-QlikApp -StagingAppId $staging.id -Name $a.Name -StreamName $cfg.PreprodStream
    Invoke-QlikReload -AppId $appId -AppName $a.Name -TimeoutMinutes $cfg.ReloadTimeoutMinutes
}
Write-Log "Release $($manifest.ReleaseId) is in Preprod"
