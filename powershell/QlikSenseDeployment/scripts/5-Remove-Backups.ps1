# Stage 5: Sletter gamle backups. Beholder de nyeste <KeepBackupReleases> release-mapper i <BackupPath> og sletter resten.

$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'QlikDeploy.psm1') -Force
$cfg = Get-QlikDeployConfig
$keep = [int]$cfg.KeepBackupReleases
if ($keep -lt 1) { throw 'KeepBackupReleases must be at least 1.' }

# Safety check: never list or delete anything unless BackupPath is set and exists
if (-not $cfg.BackupPath) { throw 'BackupPath is not set in config.psd1.' }
if (-not (Test-Path -Path $cfg.BackupPath -PathType Container)) { throw "BackupPath does not exist: $($cfg.BackupPath)" }

$folders = @(Get-ChildItem -Path $cfg.BackupPath -Directory | Sort-Object CreationTime -Descending)
$old = @($folders | Select-Object -Skip $keep)

foreach ($f in $old) {
    Remove-Item -Path $f.FullName -Recurse -Force
    Write-Log "Deleted backups of release $($f.Name)"
}
Write-Log "Kept backups of: $(($folders | Select-Object -First $keep | ForEach-Object { $_.Name }) -join ', ')"