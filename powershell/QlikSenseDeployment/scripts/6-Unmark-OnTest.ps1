# Cleanup: Fjerner release-egenskaben fra apps på Test. Kører kun, når alle tidligere stadier er gennemført.
param([Parameter(Mandatory)][string]$PackagePath)
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'QlikDeploy.psm1') -Force
$cfg      = Get-QlikDeployConfig
$manifest = Get-Content (Join-Path $PackagePath 'manifest.json') -Raw | ConvertFrom-Json

Connect-QlikQRS -HostName $cfg.TestHost
foreach ($a in @($manifest.Apps)) {
    try   { Clear-QrsMarkedApp -AppId $a.TestAppId -PropertyName $cfg.ReleasePropertyName; Write-Log "Unmarked '$($a.Name)' on Test" }
    catch { Write-Log "Could not unmark '$($a.Name)' on Test - remove $($cfg.ReleasePropertyName) manually: $($_.Exception.Message)" -Warning }
}
