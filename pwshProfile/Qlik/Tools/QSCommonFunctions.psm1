Import-Module (Join-Path $PSScriptRoot '..\Api\QSEngineFunctions.psm1')

function Get-QSText($v) {
    if ($null -eq $v) { return '' }
    ([string]$v -replace '\r\n', "`n").Trim()
}


# expressions eller field refs
$script:ExprKeys = [System.Collections.Generic.HashSet[string]]::new([string[]]@(
    'qDef', 'qFieldDefs', 'qExpr', 'qExpression', 'qExpressions', 'qDefinition', 'qCond', 'qCondition',
    'qLabelExpression', 'qCalcCond', 'qCalcCondition', 'qSortByExpression', 'qv', 'qGrandTotalLabel',
    'qValueExpression', 'qStringExpression', 'showCondition', 'calcCondition', 'expression',
    'colorExpression', 'measureExpression'
), [System.StringComparer]::OrdinalIgnoreCase)

# field names
$script:FieldKeys = [System.Collections.Generic.HashSet[string]]::new([string[]]@(
    'qFieldDefs', 'field', 'fieldName', 'qFieldName', 'qField'
), [System.StringComparer]::OrdinalIgnoreCase)

# master item IDs
$script:LibKeys = [System.Collections.Generic.HashSet[string]]::new([string[]]@(
    'qLibraryId', 'libraryId', 'qExtendsId'
), [System.StringComparer]::OrdinalIgnoreCase)

# property tree walk
function Get-QSReferences($node) {
    $acc = [pscustomobject]@{
        Expressions = [System.Collections.Generic.List[string]]::new()
        PlainFields = [System.Collections.Generic.List[string]]::new()
        LibraryIds  = [System.Collections.Generic.List[string]]::new()
    }
    Add-QSReferences $node '' '' $acc
    return $acc
}

function Add-QSReferences($node, [string]$key, [string]$parentKey, $acc) {
    if ($null -eq $node) { return }

    if ($node -is [string]) {
        $s = $node.Trim()
        if (-not $s) { return }
        if ($script:LibKeys.Contains($key)) { $acc.LibraryIds.Add($s); return }
        # bookmark selections are stored as qFieldItems[].qDef.qName
        if ($script:FieldKeys.Contains($key) -or ($key -eq 'qName' -and $parentKey -eq 'qDef')) {
            if ($s.StartsWith('=')) { $acc.Expressions.Add($s) } else { $acc.PlainFields.Add($s.Trim('[', ']')) }
            return
        }
        if ($s.StartsWith('=') -or $script:ExprKeys.Contains($key)) { $acc.Expressions.Add($s) }
        return
    }
    if ($node -is [System.Collections.IList]) {
        foreach ($item in $node) { Add-QSReferences $item $key $parentKey $acc }
        return
    }
    if ($node -is [System.Collections.IDictionary]) {
        foreach ($k in @($node.Keys)) { Add-QSReferences $node[$k] $k $key $acc }
        return
    }
    if ($node -is [System.Management.Automation.PSCustomObject]) {
        foreach ($p in $node.PSObject.Properties) { Add-QSReferences $p.Value $p.Name $key $acc }
    }
}

function Get-QSFieldsInExpression($app, [string]$expr, [string[]]$allFields, $state) {
    if ($state.Cache.ContainsKey($expr)) { return $state.Cache[$expr] }
    $found = [System.Collections.Generic.HashSet[string]]::new()

    if ($state.ParserWorks) {
        try {
            $r = $app.InvokeMethod('GetFieldsFromExpression', @{ qExpr = $expr.TrimStart('=') })
            foreach ($f in @($r.qFieldNames)) { if ($f) { [void]$found.Add([string]$f) } }
        } catch {
            if ("$_" -match 'Code: -32601|Method not found') {
                Write-Warning 'GetFieldsFromExpression is not supported by this engine - using text matching only'
                $state.ParserWorks = $false
            }
        }
    }

    foreach ($f in $allFields) {
        if (-not $expr.Contains($f)) { continue }   # field names are case-sensitive
        $esc      = [regex]::Escape($f)
        $patterns = @([regex]::Escape('[' + $f.Replace(']', ']]') + ']'), ('"' + $esc + '"'), ('`' + $esc + '`'))
        if ($f -match '^[\p{L}_][\p{L}\p{N}_]*$') { $patterns += "(?<![\p{L}\p{N}_\.\$\]'])$esc(?![\p{L}\p{N}_'])" }
        foreach ($p in $patterns) { if ($expr -match $p) { [void]$found.Add($f); break } }
    }

    $result = @($found)
    $state.Cache[$expr] = $result
    return $result
}


# object id -> sheet title
function Get-QSSheetMap($app, $infos) {
    $map = @{}
    foreach ($info in $infos | Where-Object { $_.qType -eq 'sheet' }) {
        $h     = $app.InvokeMethod('GetObject', @($info.qId)).qReturn.qHandle
        $tree  = $app.InvokeMethod('GetFullPropertyTree', @(), $h).qPropEntry
        $title = Get-QSText $tree.qProperty.qMetaDef.title
        $stack = [System.Collections.Generic.Stack[object]]::new()
        $stack.Push($tree)
        while ($stack.Count) {
            $n = $stack.Pop()
            if ($n.qProperty.qInfo.qId) { $map[$n.qProperty.qInfo.qId] = $title }
            foreach ($c in @($n.qChildren)) { if ($c) { $stack.Push($c) } }
        }
    }
    return $map
}

# { Type; Name; Id; Sheet; Props; SelfId }
function Get-QSUsageSources($app, $masterItems, [switch]$NoSheetNames) {
    $infos    = Get-QSObjectInfos -App $app
    $sheetMap = if ($NoSheetNames) { @{} } else { Get-QSSheetMap $app $infos }
    $skip     = 'dimension', 'measure', 'variable', 'bookmark', 'appprops', 'LoadModel', 'embeddedsnapshot'

    # sheets, charts, containers, master visualizations, stories ...
    foreach ($info in $infos) {
        if ($info.qType -in $skip) { continue }
        try   { $p = Get-QSObjectProperties -App $app -Id $info.qId }
        catch { Write-Verbose "Skipping $($info.qType) $($info.qId): $_"; continue }

        $title = Get-QSText $(if ($p.qMetaDef.title) { $p.qMetaDef.title } else { $p.title })
        [pscustomobject]@{
            Type   = $info.qType
            Name   = $title
            Id     = $info.qId
            Sheet  = if ($info.qType -eq 'sheet') { $title } else { $sheetMap[$info.qId] }
            Props  = $p
            SelfId = $null
        }
    }

    # master items 
    foreach ($m in $masterItems) {
        [pscustomobject]@{ Type = "master $($m.Kind)"; Name = Get-QSText $m.Props.qMetaDef.title; Id = $m.Id
                           Sheet = $null; Props = $m.Props; SelfId = $m.Id }
    }

    # variables
    foreach ($v in (Get-QSVariableDefinitions -App $app)) {
        if ($v.qDefinition) {
            [pscustomobject]@{ Type = 'variable'; Name = $v.qName; Id = $v.qInfo.qId; Sheet = $null
                               Props = @{ qDefinition = [string]$v.qDefinition }; SelfId = $null }
        }
    }

    # bookmarks (stored selections)
    foreach ($b in (Get-QSBookmarkLayouts -App $app)) {
        [pscustomobject]@{ Type = 'bookmark'; Name = Get-QSText $b.Layout.qMeta.title; Id = $b.Id
                           Sheet = $null; Props = $b.Layout; SelfId = $null }
    }
}

<#
.SYNOPSIS
    Scans an open app and returns its fields, its master items and every place they are used.
.DESCRIPTION
    Core of Get-QSItemUsage and Get-QSUnusedItem. Needs an app opened WITH data
    (the field list and expression parsing need the data model).
.OUTPUTS
    Fields       data model fields: Field, Tables, IsKey
    MasterItems  Get-QSMasterItems results: Kind, Id, Handle, Props
    Usage        one row per item per place it is used:
                 ItemType, Item, ItemId, UsedInType, UsedIn, UsedInId, Sheet, Via
#>
function Find-QSItemUsage {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]$App,
        [switch]$NoSheetNames
    )

    $fields = @(Get-QSDataModelFields -App $App | ForEach-Object {
        [pscustomobject]@{ Field = [string]$_.qName; Tables = @($_.qSrcTables) -join ', '; IsKey = @($_.qTags) -contains '$key' }
    })
    $fieldSet  = [System.Collections.Generic.HashSet[string]]::new([string[]]@($fields | ForEach-Object Field))
    $allFields = @($fieldSet)

    $masterItems = @(Get-QSMasterItems -App $App -Kind measure) + @(Get-QSMasterItems -App $App -Kind dimension)
    $itemById    = @{}
    foreach ($m in $masterItems) {
        $itemById[$m.Id] = [pscustomobject]@{
            Type = if ($m.Kind -eq 'measure') { 'MasterMeasure' } else { 'MasterDimension' }
            Name = Get-QSText $m.Props.qMetaDef.title
        }
    }
    $measureByName = @{}
    foreach ($m in $masterItems | Where-Object Kind -eq 'measure') {
        foreach ($n in @($m.Props.qMetaDef.title, $m.Props.qMeasure.qLabel) | Where-Object { $_ }) { $measureByName[$n] = $m.Id }
    }

    $rows = [System.Collections.Generic.List[object]]::new()
    $seen = [System.Collections.Generic.HashSet[string]]::new()
    $addRow = {
        param($type, $name, $id, $src, $via)
        if (-not $seen.Add("$type|$name|$($src.Id)|$via")) { return }
        $rows.Add([pscustomobject]@{
            ItemType   = $type
            Item       = $name
            ItemId     = $id
            UsedInType = $src.Type
            UsedIn     = $src.Name
            UsedInId   = $src.Id
            Sheet      = $src.Sheet
            Via        = $via
        })
    }

    $sources = @(Get-QSUsageSources $App $masterItems -NoSheetNames:$NoSheetNames)
    $state   = @{ Cache = @{}; ParserWorks = $true }
    $i = 0
    foreach ($src in $sources) {
        $i++
        Write-Progress -Activity 'Checking usage' -Status "$($src.Type) $($src.Name)" -PercentComplete (100 * $i / $sources.Count)
        $refs = Get-QSReferences $src.Props

        # fields
        $found = [System.Collections.Generic.HashSet[string]]::new()
        foreach ($f in $refs.PlainFields) {
            if ($fieldSet.Contains($f) -or $f.Contains('.')) { [void]$found.Add($f) } else { $refs.Expressions.Add($f) }
        }
        foreach ($e in @($refs.Expressions | Select-Object -Unique)) {
            foreach ($f in Get-QSFieldsInExpression $App $e $allFields $state) { [void]$found.Add($f) }

            # master measures used by name: [Total Sales]
            foreach ($match in [regex]::Matches($e, '\[((?:[^\]]|\]\])+)\]')) {
                $name = $match.Groups[1].Value.Replace(']]', ']')
                $id   = $measureByName[$name]
                if ($id -and -not $fieldSet.Contains($name) -and $id -ne $src.SelfId) {
                    & $addRow 'MasterMeasure' $itemById[$id].Name $id $src 'by name'
                }
            }
        }
        foreach ($f in $found) {
            if ($fieldSet.Contains($f)) { & $addRow 'Field' $f $null $src ''; continue }
            # derived calendar field (OrderDate.autoCalendar.Year) -> source field
            $m = [regex]::Match($f, '^(.+)\.[^.]+\.[^.]+$')
            if ($m.Success -and $fieldSet.Contains($m.Groups[1].Value)) { & $addRow 'Field' $m.Groups[1].Value $null $src "derived: $f" }
        }

        # master items referenced by id
        foreach ($id in $refs.LibraryIds) {
            if ($id -ne $src.SelfId -and $itemById.ContainsKey($id)) {
                & $addRow $itemById[$id].Type $itemById[$id].Name $id $src ''
            }
        }
    }
    Write-Progress -Activity 'Checking usage' -Completed

    [pscustomobject]@{
        Fields      = $fields
        MasterItems = $masterItems
        Usage       = $rows.ToArray()
    }
}

Export-ModuleMember -Function Get-QSText, Get-QSReferences, Get-QSFieldsInExpression, Get-QSSheetMap, Get-QSUsageSources, Find-QSItemUsage