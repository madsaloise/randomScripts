Import-Module (Join-Path $PSScriptRoot '..\Api\QSEngineFunctions.psm1')
Import-Module (Join-Path $PSScriptRoot 'QSCommonFunctions.psm1')

# DROP FIELDS func
function New-QSDropFieldScript($result) {
    $lines = @(
        "// Unused fields in '$($result.App)' ($($result.AppId)) - generated $(Get-Date -Format 'yyyy-MM-dd HH:mm') by Get-QSUnusedItem"
        '// Place at the end of the script. Not detected: use in the load script itself, other apps, mashups, reports.'
    )
    $fields = @($result.Fields)
    if (-not $fields.Count) { return ($lines + '// No unused fields') -join "`r`n" }

    $lines += 'DROP FIELDS'
    for ($i = 0; $i -lt $fields.Count; $i++) {
        $name = '[' + $fields[$i].Field.Replace(']', ']]') + ']'
        $sep  = if ($i -lt $fields.Count - 1) { ',' } else { ';' }
        $lines += "    $name$sep".PadRight(50) + "// $($fields[$i].Tables)"
    }
    return $lines -join "`r`n"
}

function Get-QSUnusedItem {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$SenseServer,
        [Parameter(Mandatory)][string]$AppId,
        [switch]$IncludeDropFieldScript
    )
    $ErrorActionPreference = 'Stop'

    $client = Connect-SenseEngine -SenseServer $SenseServer
    try {
        $app     = $client.OpenApp($AppId)        # with data - needed for fields and expression parsing
        $appName = Get-QSAppTitle -App $app
        $usage   = Find-QSItemUsage -App $app -NoSheetNames
    }
    finally {
        $client.Disconnect()
    }

    $usedFields = [System.Collections.Generic.HashSet[string]]::new()
    $usedItems  = [System.Collections.Generic.HashSet[string]]::new()
    foreach ($u in $usage.Usage) {
        if ($u.ItemType -eq 'Field') { [void]$usedFields.Add($u.Item) } else { [void]$usedItems.Add($u.ItemId) }
    }
    $unusedItems = @($usage.MasterItems | Where-Object { -not $usedItems.Contains($_.Id) })

    $result = [pscustomobject]@{
        App              = $appName
        AppId            = $AppId
        Fields           = @($usage.Fields | Where-Object { -not $_.IsKey -and -not $usedFields.Contains($_.Field) } |
                             Sort-Object Tables, Field | Select-Object Field, Tables)
        MasterDimensions = @($unusedItems | Where-Object Kind -eq 'dimension' | ForEach-Object {
                               [pscustomobject]@{ Id = $_.Id; Navn = Get-QSText $_.Props.qMetaDef.title
                                                  Fields = @($_.Props.qDim.qFieldDefs) -join "`n" } } | Sort-Object Navn)
        MasterMeasures   = @($unusedItems | Where-Object Kind -eq 'measure' | ForEach-Object {
                               [pscustomobject]@{ Id = $_.Id; Navn = Get-QSText $_.Props.qMetaDef.title
                                                  Expression = Get-QSText $_.Props.qMeasure.qDef } } | Sort-Object Navn)
    }

    if ($IncludeDropFieldScript) {
        $result | Add-Member -NotePropertyName DropFieldScript -NotePropertyValue (New-QSDropFieldScript $result)
    }
    return $result
}

Export-ModuleMember -Function Get-QSUnusedItem