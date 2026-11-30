Import-Module (Join-Path $PSScriptRoot '..\Api\QSEngineFunctions.psm1')
Import-Module (Join-Path $PSScriptRoot 'QSCommonFunctions.psm1')

function Get-QSItemUsage {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$SenseServer,
        [Parameter(Mandatory)][string]$AppId,
        [string[]]$Item,
        [ValidateSet('Field', 'MasterDimension', 'MasterMeasure')][string[]]$ItemType
    )
    $ErrorActionPreference = 'Stop'

    $client = Connect-SenseEngine -SenseServer $SenseServer
    try {
        $app   = $client.OpenApp($AppId)          # inkl data.
        $usage = Find-QSItemUsage -App $app
    }
    finally {
        $client.Disconnect()
    }

    $toString = { "$($this.Type) '$($this.Name)'" + $(if ($this.Sheet -and $this.Type -ne 'sheet') { " ($($this.Sheet))" }) + $(if ($this.Via) { " [$($this.Via)]" }) }

    $usage.Usage |
        Where-Object { -not $ItemType -or $_.ItemType -in $ItemType } |
        Where-Object { $row = $_; -not $Item -or ($Item | Where-Object { $row.Item -like $_ }) } |
        Group-Object ItemType, Item, ItemId -CaseSensitive |   # Qlik fields er CS
        ForEach-Object {
            $first  = $_.Group[0]
            $usedIn = @($_.Group | Sort-Object Sheet, UsedInType, UsedIn | ForEach-Object {
                $u = [pscustomobject]@{ Type = $_.UsedInType; Name = $_.UsedIn; Id = $_.UsedInId; Sheet = $_.Sheet; Via = $_.Via }
                $u | Add-Member -MemberType ScriptMethod -Name ToString -Value $toString -Force -PassThru
            })
            [pscustomobject]@{
                ItemType = $first.ItemType
                Item     = $first.Item
                ItemId   = $first.ItemId
                UsedIn   = $usedIn
            }
        } |
        Sort-Object ItemType, Item
}

Export-ModuleMember -Function Get-QSItemUsage