# Engine data access for the QS* modules.
# Every function takes an app from $client.OpenApp() (-App) or a client from Connect-SenseEngine (-Client)
# and returns raw engine data - no formatting. The class in SenseEngineClient.ps1 only handles the connection.

#region Private

# Creates a list session object, returns its qItems and destroys the session object again
function Get-QSSessionListItems($App, [hashtable]$Definition, [string]$LayoutKey) {
    $obj = $App.InvokeMethod('CreateSessionObject', @($Definition))
    try {
        $layout = $App.InvokeMethod('GetLayout', @(), $obj.qReturn.qHandle)
        @($layout.qLayout.$LayoutKey.qItems | Where-Object { $_ })
    }
    finally {
        try { $null = $App.InvokeMethod('DestroySessionObject', @($obj.qReturn.qGenericId)) } catch { }
    }
}

#endregion

#region App

function Get-QSAppTitle {
    [CmdletBinding()]
    param([Parameter(Mandatory)]$App)
    [string]$App.InvokeMethod('GetAppProperties', @()).qProp.qTitle
}

function Get-QSAppProperties {
    [CmdletBinding()]
    param([Parameter(Mandatory)]$App)
    $App.InvokeMethod('GetAppProperties', @()).qProp
}

function Get-QSScript {
    [CmdletBinding()]
    param([Parameter(Mandatory)]$App)
    [string]$App.InvokeMethod('GetScript', @()).qScript
}

# Replaces the load script (call DoSave afterwards to keep it)
function Set-QSScript {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]$App,
        [Parameter(Mandatory)][string]$Script
    )
    $null = $App.InvokeMethod('SetScript', @($Script))
    Write-Verbose "Script updated in $($App.AppId)"
}

#endregion

#region Objects

# Every object in the app as { qId; qType }
function Get-QSObjectInfos {
    [CmdletBinding()]
    param([Parameter(Mandatory)]$App)
    @($App.InvokeMethod('GetAllInfos', @()).qInfos)
}

# GetObject + GetProperties for a generic object (sheet, chart, container, master visualization ...)
function Get-QSObjectProperties {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]$App,
        [Parameter(Mandatory)][string]$Id
    )
    $h = $App.InvokeMethod('GetObject', @($Id)).qReturn.qHandle
    $App.InvokeMethod('GetProperties', @(), $h).qProp
}

# Sheets as list items: qInfo, qMeta, qData.title
function Get-QSSheets {
    [CmdletBinding()]
    param([Parameter(Mandatory)]$App)
    $def = @{
        qInfo             = @{ qType = 'SheetList' }
        qAppObjectListDef = @{ qType = 'sheet'; qData = @{ title = '/qMetaDef/title' } }
    }
    Get-QSSessionListItems $App $def 'qAppObjectList'
}

#endregion

#region Master items

# Master items of one kind as { Kind; Id; Handle; Props }. Items that cannot be read are skipped with a warning.
function Get-QSMasterItems {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]$App,
        [Parameter(Mandatory)][ValidateSet('measure', 'dimension')][string]$Kind
    )
    $spec = @{
        measure   = @{ ListType = 'MeasureList';   DefKey = 'qMeasureListDef';   LayoutKey = 'qMeasureList';   Get = 'GetMeasure' }
        dimension = @{ ListType = 'DimensionList'; DefKey = 'qDimensionListDef'; LayoutKey = 'qDimensionList'; Get = 'GetDimension' }
    }[$Kind]
    $def = @{ qInfo = @{ qType = $spec.ListType } }
    $def[$spec.DefKey] = @{ qType = $Kind }

    foreach ($i in (Get-QSSessionListItems $App $def $spec.LayoutKey)) {
        try {
            $h = $App.InvokeMethod($spec.Get, @($i.qInfo.qId)).qReturn.qHandle
            [pscustomobject]@{
                Kind   = $Kind
                Id     = $i.qInfo.qId
                Handle = $h
                Props  = $App.InvokeMethod('GetProperties', @(), $h).qProp
            }
        } catch {
            Write-Warning "Could not read $Kind $($i.qInfo.qId): $_"
        }
    }
}

#endregion

#region Data model, variables, bookmarks

# Data model fields (no derived calendar fields) with qName, qSrcTables, qTags ($key, $hidden ...)
function Get-QSDataModelFields {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]$App,
        [switch]$IncludeSystem
    )
    $def = @{
        qInfo         = @{ qType = 'FieldList' }
        qFieldListDef = @{ qShowSystem = [bool]$IncludeSystem; qShowHidden = $true; qShowSemantic = $true
                           qShowSrcTables = $true; qShowDerivedFields = $false; qShowImplicit = $false }
    }
    Get-QSSessionListItems $App $def 'qFieldList'
}

# Variables as list items: qName, qDefinition, qInfo, qIsScriptCreated, qIsReserved, qIsConfig - one call
function Get-QSVariableDefinitions {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]$App,
        [switch]$IncludeReserved      # also reserved (ThousandSep ...) and config variables
    )
    $def = @{
        qInfo            = @{ qType = 'VariableList' }
        qVariableListDef = @{ qType = 'variable'; qShowReserved = [bool]$IncludeReserved; qShowConfig = [bool]$IncludeReserved }
    }
    Get-QSSessionListItems $App $def 'qVariableList'
}

# Bookmarks as { Id; Handle; Layout } - the layout holds the stored selections
function Get-QSBookmarkLayouts {
    [CmdletBinding()]
    param([Parameter(Mandatory)]$App)
    $def = @{ qInfo = @{ qType = 'BookmarkList' }; qBookmarkListDef = @{ qType = 'bookmark' } }
    foreach ($i in (Get-QSSessionListItems $App $def 'qBookmarkList')) {
        try {
            $h = $App.InvokeMethod('GetBookmark', @($i.qInfo.qId)).qReturn.qHandle
            [pscustomobject]@{ Id = $i.qInfo.qId; Handle = $h; Layout = $App.InvokeMethod('GetLayout', @(), $h).qLayout }
        } catch {
            Write-Warning "Could not read bookmark $($i.qInfo.qId): $_"
        }
    }
}

#endregion

#region Server (client level)

# Apps the user can see, optionally only those in one stream
function Get-QSAppList {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]$Client,
        [string]$StreamId
    )
    foreach ($doc in @($Client.InvokeMethod('GetDocList', @(), -1).qDocList)) {
        $app = [pscustomobject]@{
            id         = $doc.qDocId
            name       = if ($doc.qDocName) { $doc.qDocName } else { $doc.qTitle }
            title      = $doc.qTitle
            streamId   = $doc.qMeta.stream.id
            streamName = if ($doc.qMeta.stream.name) { $doc.qMeta.stream.name } else { 'Personal' }
            modified   = $doc.qMeta.modifiedDate
        }
        if (-not $StreamId -or $app.streamId -eq $StreamId) { $app }
    }
}

# Streams that contain at least one app the user can see
function Get-QSStreamList {
    [CmdletBinding()]
    param([Parameter(Mandatory)]$Client)
    @($Client.InvokeMethod('GetDocList', @(), -1).qDocList) |
        Where-Object { $_.qMeta.stream.id } |
        Group-Object { $_.qMeta.stream.id } |
        ForEach-Object { [pscustomobject]@{ id = $_.Name; name = $_.Group[0].qMeta.stream.name } }
}

#endregion

#region Extract (former QlikApp.ExtractData)

# Same keys as the old ExtractData: appId, properties, script, sheets, variables, dimensions, measures, fields, extractedAt
function Export-QSAppData {
    [CmdletBinding()]
    param([Parameter(Mandatory)]$App)

    Write-Host "`nExtracting App: $($App.AppId)" -ForegroundColor Cyan

    $properties = Get-QSAppProperties -App $App
    $script     = Get-QSScript -App $App
    $sheets     = @(Get-QSSheets -App $App)

    # full variable properties with the list flags, as before
    $variables = @(Get-QSVariableDefinitions -App $App -IncludeReserved | ForEach-Object {
        $item = $_
        try {
            $h     = $App.InvokeMethod('GetVariableById', @($item.qInfo.qId)).qReturn.qHandle
            $props = $App.InvokeMethod('GetProperties', @(), $h)
            $props | Add-Member -NotePropertyName qIsScriptCreated -NotePropertyValue $item.qIsScriptCreated -Force
            $props | Add-Member -NotePropertyName qIsReserved      -NotePropertyValue $item.qIsReserved -Force
            $props | Add-Member -NotePropertyName qIsConfig        -NotePropertyValue $item.qIsConfig -Force
            $props
        } catch {
            Write-Warning "Could not get properties for variable $($item.qInfo.qId): $_"
            $item
        }
    })

    $dimensions = @(Get-QSMasterItems -App $App -Kind dimension | ForEach-Object { [pscustomobject]@{ qProp = $_.Props } })
    $measures   = @(Get-QSMasterItems -App $App -Kind measure   | ForEach-Object { [pscustomobject]@{ qProp = $_.Props } })
    $fields     = @(Get-QSDataModelFields -App $App -IncludeSystem)

    Write-Host ("Retrieved properties, script, {0} sheets, {1} variables, {2} dimensions, {3} measures, {4} fields" -f
        $sheets.Count, $variables.Count, $dimensions.Count, $measures.Count, $fields.Count) -ForegroundColor Green

    @{
        appId       = $App.AppId
        properties  = $properties
        script      = $script
        sheets      = $sheets
        variables   = $variables
        dimensions  = $dimensions
        measures    = $measures
        fields      = $fields
        extractedAt = (Get-Date).ToString('o')
    }
}

#endregion

#region qix.json reference (interactive use)

# Engine method documentation from qix.json, e.g. Get-QSQixMethodInfo -Path .\Qlik\docs\qix.json -Name 'Doc.Get*'
function Get-QSQixMethodInfo {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Path,
        [string]$Name = '*'
    )
    $spec = Get-Content -Path $Path -Raw | ConvertFrom-Json
    foreach ($m in @($spec.methods) | Where-Object { $_.name -like $Name }) {
        [pscustomobject]@{
            Name        = $m.name
            Description = $m.description
            Parameters  = $m.params
            Result      = $m.result
            Deprecated  = [bool]$m.'x-qlik-deprecated'
            Stability   = $m.'x-qlik-stability'
        }
    }
}

#endregion

Export-ModuleMember -Function Get-QSAppTitle, Get-QSAppProperties, Get-QSScript, Set-QSScript,
    Get-QSObjectInfos, Get-QSObjectProperties, Get-QSSheets, Get-QSMasterItems,
    Get-QSDataModelFields, Get-QSVariableDefinitions, Get-QSBookmarkLayouts,
    Get-QSAppList, Get-QSStreamList, Export-QSAppData, Get-QSQixMethodInfo