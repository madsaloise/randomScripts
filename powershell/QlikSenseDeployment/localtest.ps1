<#
    Local test of the Qlik release scripts: runs the stages in order from this machine,
    using the scripts and scripts\config.psd1 exactly as they are.

    For a test that doesn't touch production, set config.psd1 up for testing first, e.g.:
      - ProdHost = the Test server, PreprodStream / ProdStream = two test streams on Test
      - RPSharePath / BackupPath = local folders (BackupPath only for test backups: step 5 deletes old folders in it)
    Remember to put the real values back before committing.

    Run it in Windows PowerShell 5.1, from the folder this file is in:
        powershell.exe -ExecutionPolicy Bypass -File .\Test-Local.ps1

    It runs as YOU, so your account needs admin rights in the QMC.

    Examples:
        .\Test-Local.ps1                                                  # all steps, new release ID
        .\Test-Local.ps1 -Steps 1,2                                       # only export + Preprod
        .\Test-Local.ps1 -ReleaseId local-20261117-1800 -Steps 3,4,5,6    # continue an earlier test release
#>
param(
    [string]$ReleaseId = "local-$(Get-Date -Format 'yyyyMMdd-HHmmss')",
    [int[]]$Steps = @(1, 2, 3, 4, 5, 6),
    [string]$PackageRoot = 'C:\Temp\QlikDeployTest\Package',
    [switch]$Force     # skip the "Continue?" question
)

$ErrorActionPreference = 'Stop'
if ($PSVersionTable.PSEdition -eq 'Core') { throw 'Run this in Windows PowerShell 5.1 (powershell.exe), not PowerShell 7 - the QRS client needs it.' }

$scripts = Join-Path $PSScriptRoot 'scripts'
$package = Join-Path $PackageRoot $ReleaseId
$cfg     = Import-PowerShellDataFile -Path (Join-Path $scripts 'config.psd1')   # only to show what will be used

Write-Host "Local test, release $ReleaseId, steps $($Steps -join ', ')"
Write-Host "  Test server : $($cfg.TestHost)"
Write-Host "  'Preprod'   : stream '$($cfg.PreprodStream)' on $($cfg.ProdHost)"
Write-Host "  'Prod'      : stream '$($cfg.ProdStream)' on $($cfg.ProdHost)"
Write-Host "  Package     : $package"
Write-Host "  Backups     : $($cfg.BackupPath)"
Write-Host "  RP          : $($cfg.RPSharePath)"
if ($cfg.ProdHost -ne $cfg.TestHost) { Write-Warning "ProdHost is not the Test server - this test will change apps on $($cfg.ProdHost)." }

if (-not $Force) {
    $answer = Read-Host 'Continue? (y/n)'
    if ($answer -ne 'y') { Write-Host 'Stopped.'; return }
}

$stages = @{
    1 = @{ Name = 'Export from Test';    Script = '1-Export-FromTest.ps1';  Params = @{ OutputPath = $package; ReleaseId = $ReleaseId } }
    2 = @{ Name = 'Deploy to Preprod';   Script = '2-Deploy-ToPreprod.ps1'; Params = @{ PackagePath = $package } }
    3 = @{ Name = 'Promote to Prod';     Script = '3-Promote-ToProd.ps1';   Params = @{ PackagePath = $package } }
    4 = @{ Name = 'Export for RP';       Script = '4-Export-ForRP.ps1';     Params = @{ PackagePath = $package } }
    5 = @{ Name = 'Delete old backups';  Script = '5-Remove-Backups.ps1';   Params = @{} }
    6 = @{ Name = 'Unmark apps on Test'; Script = '6-Unmark-OnTest.ps1';    Params = @{ PackagePath = $package } }
}

foreach ($n in $Steps) {
    $stage = $stages[$n]
    if (-not $stage) { throw "Unknown step $n. Valid steps are 1-6." }

    Write-Host ''
    Write-Host "=== Step $n : $($stage.Name) ===" -ForegroundColor Cyan
    $params = $stage.Params
    $timer  = [Diagnostics.Stopwatch]::StartNew()

    try {
        & (Join-Path $scripts $stage.Script) @params
    }
    catch {
        Write-Host "Step $n ($($stage.Name)) failed: $($_.Exception.Message)" -ForegroundColor Red
        Write-Host "Fix the cause and continue with: .\Test-Local.ps1 -ReleaseId $ReleaseId -Steps $(($Steps | Where-Object { $_ -ge $n }) -join ',')"
        exit 1
    }

    Write-Host ("--- Step {0} done in {1:mm\:ss}" -f $n, $timer.Elapsed) -ForegroundColor Green
}

Write-Host ''
Write-Host "Done. Package: $package" -ForegroundColor Green