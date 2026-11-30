Import-Module (Join-Path $PSScriptRoot '..\Api\QSEngineFunctions.psm1')
Import-Module (Join-Path $PSScriptRoot 'QSCommonFunctions.psm1')

$script:Columns = @{
    Measures   = @('Id', 'Navn', 'Label', 'Description', 'Expression')
    Dimensions = @('Id', 'Navn', 'Label', 'Description', 'Grouping', 'Fields')
}
$script:Widths = @{ Id = 12; Navn = 35; Label = 30; Description = 60; Expression = 90; Fields = 60; Grouping = 14; Key = 15; Value = 60 }

$script:Kinds = @{
    measure   = @{ Sheet = 'Measures';   Def = 'qMeasure'; Create = 'CreateMeasure';   Destroy = 'DestroyMeasure' }
    dimension = @{ Sheet = 'Dimensions'; Def = 'qDim';     Create = 'CreateDimension'; Destroy = 'DestroyDimension' }
}

$script:GroupingNames = @{ N = 'Single'; H = 'Drill-down'; C = 'Cyclic' }

#region Helpers

function Set-QSProp($obj, [string]$name, $value) {
    $obj | Add-Member -NotePropertyName $name -NotePropertyValue $value -Force
}

function Get-QSFieldList([string]$text) {
    @($text -split "`n" | ForEach-Object { $_.Trim() } | Where-Object { $_ })
}

# om feltet er groupet (Drilldown, Cyclic eller Single)
function Get-QSGrouping([string]$text, [int]$fieldCount, [string]$current) {
    if ($fieldCount -le 1) { return 'N' }
    switch ($text) {
        'Drill-down' { return 'H' }
        'Cyclic'     { return 'C' }
    }
    if ($current -in 'H', 'C') { return $current }
    return 'H'
}

function Resolve-QSPath([string]$Path) {
    $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Path)
}

function New-QSMasterItemProps([string]$kind, $row) {
    $meta = @{ title = $row.Navn; description = $row.Description; tags = @() }

    if ($kind -eq 'measure') {
        return @{
            qInfo    = @{ qId = [guid]::NewGuid().ToString(); qType = 'measure' }
            qMeasure = @{ qLabel = $row.Navn; qDef = $row.Expression; qLabelExpression = $row.Label; qGrouping = 'N'; qExpressions = @() }
            qMetaDef = $meta
        }
    }

    $fields = @(Get-QSFieldList $row.Fields)
    return @{
        qInfo    = @{ qId = [guid]::NewGuid().ToString(); qType = 'dimension' }
        qDim     = @{
            qGrouping        = Get-QSGrouping $row.Grouping $fields.Count ''
            qFieldDefs       = $fields
            qFieldLabels     = @($fields | ForEach-Object { '' })
            qLabelExpression = $row.Label
        }
        qMetaDef = $meta
    }
}

function Update-QSMasterItemProps($props, [string]$kind, $row) {
    $def     = $props.($script:Kinds[$kind].Def)
    $changed = $false

    if ((Get-QSText $props.qMetaDef.title) -cne $row.Navn) {
        Set-QSProp $props.qMetaDef 'title' $row.Navn
        if ($kind -eq 'measure') { Set-QSProp $def 'qLabel' $row.Navn }
        $changed = $true
    }
    if ((Get-QSText $def.qLabelExpression) -cne $row.Label) {
        Set-QSProp $def 'qLabelExpression' $row.Label; $changed = $true
    }
    if ((Get-QSText $props.qMetaDef.description) -cne $row.Description) {
        Set-QSProp $props.qMetaDef 'description' $row.Description; $changed = $true
    }

    if ($kind -eq 'measure') {
        if ((Get-QSText $def.qDef) -cne $row.Expression) { Set-QSProp $def 'qDef' $row.Expression; $changed = $true }
    } else {
        $fields = @(Get-QSFieldList $row.Fields)
        if ((@($def.qFieldDefs) -join "`n") -cne ($fields -join "`n")) {
            Set-QSProp $def 'qFieldDefs' @($fields)
            if (@($def.qFieldLabels).Count -ne $fields.Count) { Set-QSProp $def 'qFieldLabels' @($fields | ForEach-Object { '' }) }
            $changed = $true
        }
        $grouping = Get-QSGrouping $row.Grouping $fields.Count $def.qGrouping
        if ($def.qGrouping -cne $grouping) { Set-QSProp $def 'qGrouping' $grouping; $changed = $true }
    }

    return $changed
}

# Celler skrives som tekst udelukkende. Mange labels med = tegn og lignende...
function Add-QSSheet($pkg, [string]$name, [string[]]$columns, $rows, [bool]$hideFirstColumn) {
    $ws = Add-Worksheet -ExcelPackage $pkg -WorksheetName $name

    for ($c = 0; $c -lt $columns.Count; $c++) { $ws.Cells[1, ($c + 1)].Value = $columns[$c] }

    $r = 2
    foreach ($row in $rows) {
        for ($c = 0; $c -lt $columns.Count; $c++) { $ws.Cells[$r, ($c + 1)].Value = [string]$row.($columns[$c]) }
        $r++
    }

    $lastRow = [Math]::Max($r - 1, 2)
    $null = Add-ExcelTable -Range $ws.Cells[1, 1, $lastRow, $columns.Count] -TableName $name -TableStyle Medium2
    $ws.View.FreezePanes(2, 1)

    $ws.Cells[1, 1, $lastRow, $columns.Count].Style.Numberformat.Format = '@'
    for ($c = 0; $c -lt $columns.Count; $c++) {
        $col = $ws.Column($c + 1)
        $col.Width = $script:Widths[$columns[$c]]
        $col.Style.WrapText = $true
        $col.Style.VerticalAlignment = 'Top'
    }
    if ($hideFirstColumn) { $ws.Column(1).Hidden = $true }
}

function ConvertTo-QSRow($r, [string]$sheet) {
    $o = [ordered]@{}
    foreach ($c in $script:Columns[$sheet]) { $o[$c] = Get-QSText $r.$c }
    [pscustomobject]$o
}

function Read-QSWorkbook([string]$Path) {
    $full = Resolve-QSPath $Path
    if (-not (Test-Path $full)) { throw "File not found: $full" }

    $info = @{}
    try {
        foreach ($r in @(Import-Excel -Path $full -WorksheetName 'Info')) { if ($r.Key) { $info[[string]$r.Key] = [string]$r.Value } }
    } catch { }

    $wb = @{ Info = $info }
    foreach ($sheet in 'Measures', 'Dimensions') {
        $wb[$sheet] = @(Import-Excel -Path $full -WorksheetName $sheet |
                        Where-Object { Get-QSText $_.Navn } |
                        ForEach-Object { ConvertTo-QSRow $_ $sheet })
    }
    return $wb
}

function Write-QSWorkbook([string]$Path, $wb) {
    $full = Resolve-QSPath $Path
    $tmp  = "$full.tmp.xlsx"
    if (Test-Path $tmp) { Remove-Item $tmp }

    $pkg = Open-ExcelPackage -Path $tmp -Create
    foreach ($sheet in 'Measures', 'Dimensions') {
        Add-QSSheet $pkg $sheet $script:Columns[$sheet] @($wb[$sheet] | Sort-Object Navn) $true
    }
    $infoRows = @($wb.Info.GetEnumerator() | Sort-Object Key | ForEach-Object { [pscustomobject]@{ Key = $_.Key; Value = $_.Value } })
    Add-QSSheet $pkg 'Info' @('Key', 'Value') $infoRows $false
    Close-ExcelPackage $pkg

    try {
        Move-Item -Path $tmp -Destination $full -Force
    } catch {
        Remove-Item $tmp -ErrorAction SilentlyContinue
        throw "Could not write $full - is it open in Excel? $_"
    }
}

function Get-QSWorkbookPath([string]$Folder, [string]$AppName) {
    $invalid = [regex]::Escape(-join [IO.Path]::GetInvalidFileNameChars())
    $safe    = ($AppName -replace "[$invalid]", '_').Trim()
    Join-Path $Folder "$($safe)_MasterItems.xlsx"
}

function Find-QSWorkbook([string]$Folder, [string]$AppName, [string]$AppId) {
    $path = Get-QSWorkbookPath $Folder $AppName
    if (Test-Path $path) { return $path }

    foreach ($f in Get-ChildItem -Path (Resolve-QSPath $Folder) -Filter '*.xlsx' -File -ErrorAction SilentlyContinue) {
        try {
            $info = @(Import-Excel -Path $f.FullName -WorksheetName 'Info' -ErrorAction Stop)
            if (@($info | Where-Object { $_.Key -eq 'AppId' -and $_.Value -eq $AppId }).Count -gt 0) { return $f.FullName }
        } catch { }
    }
    throw "No workbook for app '$AppName' ($AppId) in $(Resolve-QSPath $Folder)"
}

#endregion

function Export-QSMasterItem {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$SenseServer,
        [Parameter(Mandatory)][string]$AppId,
        [string]$Folder = '.'
    )
    $ErrorActionPreference = 'Stop'

    $client = Connect-SenseEngine -SenseServer $SenseServer
    try {
        $app      = $client.OpenApp($AppId, $true)     # uden data
        $appName  = Get-QSAppTitle -App $app
        $measures = @(Get-QSMasterItems -App $app -Kind measure   | ForEach-Object { $_.Props })
        $dims     = @(Get-QSMasterItems -App $app -Kind dimension | ForEach-Object { $_.Props })
    }
    finally {
        $client.Disconnect()
    }

    $wb = @{
        Info       = @{ AppId = $AppId; AppName = $appName; ExportedAt = (Get-Date -Format 'yyyy-MM-dd HH:mm') }
        Measures   = @($measures | ForEach-Object {
            [pscustomobject]@{
                Id          = $_.qInfo.qId
                Navn        = Get-QSText $_.qMetaDef.title
                Label       = Get-QSText $_.qMeasure.qLabelExpression
                Description = Get-QSText $_.qMetaDef.description
                Expression  = Get-QSText $_.qMeasure.qDef
            }
        })
        Dimensions = @($dims | ForEach-Object {
            [pscustomobject]@{
                Id          = $_.qInfo.qId
                Navn        = Get-QSText $_.qMetaDef.title
                Label       = Get-QSText $_.qDim.qLabelExpression
                Description = Get-QSText $_.qMetaDef.description
                Grouping    = $script:GroupingNames[[string]$_.qDim.qGrouping]
                Fields      = @($_.qDim.qFieldDefs) -join "`n"
            }
        })
    }

    $null = New-Item -ItemType Directory -Path $Folder -Force
    $path = Get-QSWorkbookPath $Folder $appName
    Write-QSWorkbook $path $wb
    Write-Host "Exported $($measures.Count) measures and $($dims.Count) dimensions to $(Resolve-QSPath $path)" -ForegroundColor Green
}

function Import-QSMasterItem {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$SenseServer,
        [Parameter(Mandatory)][string]$AppId,
        [string]$Folder = '.',
        [switch]$RemoveMissing
    )
    $ErrorActionPreference = 'Stop'

    $client = Connect-SenseEngine -SenseServer $SenseServer
    $counts = @{ created = 0; updated = 0; unchanged = 0; deleted = 0; skipped = 0 }

    try {
        $app  = $client.OpenApp($AppId)                # med data da vi kalder dosave()
        $path = Find-QSWorkbook $Folder (Get-QSAppTitle -App $app) $AppId
        Write-Host "Reading $(Resolve-QSPath $path)"

        $wb = Read-QSWorkbook $path
        if ($RemoveMissing -and $wb.Info.AppId -ne $AppId) {
            throw "-RemoveMissing is only allowed on the app the workbook was exported from ($($wb.Info.AppId))"
        }

        foreach ($kind in 'measure', 'dimension') {
            $k        = $script:Kinds[$kind]
            $existing = @(Get-QSMasterItems -App $app -Kind $kind)

            $byId    = @{}
            $byName  = @{}
            $matched = @{}
            foreach ($e in $existing) {
                $byId[$e.Props.qInfo.qId] = $e
                $key = $e.Props.qMetaDef.title
                if ($byName.ContainsKey($key)) { $byName[$key] += $e } else { $byName[$key] = @($e) }
            }

            foreach ($row in $wb[$k.Sheet]) {
                $target = if ($row.Id -and $byId.ContainsKey($row.Id)) { $byId[$row.Id] } else { $null }

                if (-not $target -and $byName.ContainsKey($row.Navn)) {
                    if ($byName[$row.Navn].Count -gt 1) {
                        Write-Warning "$kind '$($row.Navn)' exists more than once in the app - skipped"
                        foreach ($t in $byName[$row.Navn]) { $matched[$t.Props.qInfo.qId] = $true }
                        $counts.skipped++; continue
                    }
                    $target = $byName[$row.Navn][0]
                }

                if ($target) {
                    $matched[$target.Props.qInfo.qId] = $true
                    if (-not (Update-QSMasterItemProps $target.Props $kind $row)) { $counts.unchanged++; continue }

                    $null = $app.InvokeMethod('SetProperties', @($target.Props), $target.Handle)
                    Write-Host "Updated: $kind '$($row.Navn)'" -ForegroundColor Yellow
                    $counts.updated++
                }
                else {
                    $null = $app.InvokeMethod($k.Create, @((New-QSMasterItemProps $kind $row)))
                    Write-Host "Created: $kind '$($row.Navn)'" -ForegroundColor Green
                    $counts.created++
                }
            }

            if ($RemoveMissing) {
                foreach ($e in $existing | Where-Object { -not $matched.ContainsKey($_.Props.qInfo.qId) }) {
                    $null = $app.InvokeMethod($k.Destroy, @($e.Props.qInfo.qId))
                    Write-Host "Deleted: $kind '$($e.Props.qMetaDef.title)'" -ForegroundColor Red
                    $counts.deleted++
                }
            }
        }

        if ($counts.created + $counts.updated + $counts.deleted -gt 0) {
            $null = $app.InvokeMethod('DoSave', @())
        }

        Write-Host ""
        Write-Host ("Created: {0}  Updated: {1}  Unchanged: {2}  Deleted: {3}  Skipped: {4}" -f `
            $counts.created, $counts.updated, $counts.unchanged, $counts.deleted, $counts.skipped)
    }
    finally {
        $client.Disconnect()
    }
}

Export-ModuleMember -Function Export-QSMasterItem, Import-QSMasterItem