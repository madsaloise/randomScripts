$commonParams = @(
    [System.Management.Automation.Cmdlet]::CommonParameters +
    [System.Management.Automation.Cmdlet]::OptionalCommonParameters
)

$__varsBefore = Get-Variable | Select-Object -ExpandProperty Name
$__envBefore     = Get-ChildItem Env: | Select-Object -ExpandProperty Name

<# INSERT VARIABLES HERE #>

# Names listed here will have their values hidden in the "Variables Loaded" output
$__hiddenVars = @('pat')
$__hiddenEnv  = @('System_AccessToken')

$ThisIsAVariable = "This variable is made in the profile!"
$Env:ThisIsAnEnvVariable = "This env variable is made in the profile!"

<# VARIABLES END#>

$__varsAfter = Get-Variable
$__envAfter  = Get-ChildItem Env:

$__newVars = $__varsAfter | Where-Object {
    $_.Name -notin $__varsBefore
}

$__newEnv = $__envAfter | Where-Object {
    $_.Name -notin $__envBefore
}

#henter moduler
$modulePath = "E:\MchWork-1\pwshProfile"

if (Test-Path $modulePath) {
    $moduleFiles = @(
        Get-ChildItem -Path (Join-Path $modulePath "Andet") -Filter "*.psm1"
        Get-ChildItem -Path (Join-Path $modulePath "Qlik") -Filter "LoadQlikClients.psm1"
        Get-ChildItem -Path (Join-Path $modulePath "Qlik\Api") -Filter "QS*.psm1"
        Get-ChildItem -Path (Join-Path $modulePath "Qlik\Tools") -Filter "*.psm1"
    )

    $moduleFiles | ForEach-Object {
        Write-Host "Importing module: $($_.Name)" -ForegroundColor Cyan
        
        $module = Import-Module $_.FullName -Force -PassThru

        $functions = $module.ExportedFunctions.Keys

        if ($functions.Count -gt 0) {
            Write-Host "  Exported functions:" -ForegroundColor Yellow
            foreach ($func in $functions) {
                Write-Host "    - $func" -ForegroundColor Green
                $command = Get-Command $func -Module $module.Name
                if ($command.Parameters.Count -gt 0) {
                    foreach ($param in $command.Parameters.Values) {
                        if ($param.Name -in $commonParams) {
                            continue
                        }
                        $mandatory = if ($param.Attributes.Mandatory) { "[Required]" } else { "" }
                        $type = $param.ParameterType.Name
                        Write-Host ("        * {0} ({1}) {2}" -f $param.Name, $type, $mandatory) -ForegroundColor DarkCyan
                    }
                }
            }
        } else {
            Write-Host "  (No exported functions)" -ForegroundColor DarkGray
        }
    }
}

# Lists functions from modules loaded from $modulePath, e.g. Get-MchFunctions -Name *QRS* or Get-MchFunctions -Module QSEngineFunctions
function Get-MchFunctions {
    [CmdletBinding()]
    param(
        [string]$Name = '*',
        [string]$Module = '*',
        [string]$Path = $modulePath
    )
    $skip = [System.Management.Automation.Cmdlet]::CommonParameters + [System.Management.Automation.Cmdlet]::OptionalCommonParameters
    $root = [IO.Path]::GetFullPath($Path).TrimEnd('\') + '\'

    Get-Module |
        Where-Object { $_.Path -and $_.Path.StartsWith($root, [StringComparison]::OrdinalIgnoreCase) -and $_.Name -like $Module } |
        ForEach-Object {
            $mod = $_
            $mod.ExportedFunctions.Values | Where-Object Name -like $Name | ForEach-Object {
                $params = $_.Parameters.Values | Where-Object Name -notin $skip | ForEach-Object {
                    $required = if ($_.Attributes | Where-Object { $_ -is [System.Management.Automation.ParameterAttribute] -and $_.Mandatory }) { '*' } else { '' }
                    "$($_.Name)$required"
                }
                [pscustomobject]@{
                    Module     = $mod.Name
                    Function   = $_.Name
                    Parameters = $params -join ', '
                    Folder     = (Split-Path $mod.Path -Parent).Substring($root.Length - 1).TrimStart('\')
                }
            }
        } |
        Sort-Object Folder, Module, Function
}

Write-Host "`n=== Variables Loaded ===" -ForegroundColor Cyan

$__newVars |
Where-Object { $_.Name -notmatch "^(__|PS|PWD|HOME)" } |
Sort-Object Name |
ForEach-Object {
    $value = if ($_.Name -in $__hiddenVars) { "hidden" } else { $_.Value }
    Write-Host ("{0,-20}: {1}" -f $_.Name, $value)
}
Write-Host "Variables in env:" -ForegroundColor Cyan
$__newEnv |
Sort-Object Name |
ForEach-Object {
    $value = if ($_.Name -in $__hiddenEnv) { "hidden" } else { $_.Value }
    Write-Host ("{0,-20}: {1}" -f $_.Name, $value)
}