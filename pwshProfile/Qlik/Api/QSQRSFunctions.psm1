# Repository (QRS) data access for the QS* modules.
# Every function takes a client from Connect-SenseQRS (-Client) and returns raw QRS data - no formatting.
# The class in SenseQRSClient.ps1 only handles authentication and transport.

#region Private

# GET on an entity type: by id, or a (filtered) list. -Full returns the full entity instead of the condensed one.
function Get-QRSEntity($Client, [string]$Type, [string]$Id, [string]$Filter, [switch]$Full) {
    if ($Id) {
        return $Client.Invoke("$Type/$Id")
    }
    $endpoint = if ($Full) { "$Type/full" } else { $Type }
    $query = if ($Filter) { @{ filter = $Filter } } else { $null }
    @($Client.Invoke($endpoint, 'GET', $null, $query))
}

#endregion

#region Generic

# Raw request for endpoints without a dedicated function, e.g. Invoke-QRSRequest -Client $qrs -Endpoint 'tag' -Method POST -Body @{ name = 'x' }
function Invoke-QRSRequest {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]$Client,
        [Parameter(Mandatory)][string]$Endpoint,
        [ValidateSet('GET', 'POST', 'PUT', 'DELETE')][string]$Method = 'GET',
        [object]$Body,
        [hashtable]$Query
    )
    $Client.Invoke($Endpoint, $Method, $Body, $Query)
}

#endregion

#region Server

function Get-QRSAbout {
    [CmdletBinding()]
    param([Parameter(Mandatory)]$Client)
    $Client.Invoke('about')
}

# Every QRS endpoint with method and parameters (former QRSClient.GetApiDescription)
function Get-QRSApiDescription {
    [CmdletBinding()]
    param([Parameter(Mandatory)]$Client)
    $Client.Invoke('about/api/description', 'GET', $null, @{ format = 'json'; extended = 'true' })
}

#endregion

#region Entities

# -Filter uses QRS filter syntax, e.g. "name eq 'Sales'" or "stream.name eq 'Finance'"
function Get-QRSApp {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]$Client,
        [string]$Id,
        [string]$Filter,
        [switch]$Full
    )
    Get-QRSEntity $Client 'app' $Id $Filter -Full:$Full
}

function Get-QRSStream {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]$Client,
        [string]$Id,
        [string]$Filter,
        [switch]$Full
    )
    Get-QRSEntity $Client 'stream' $Id $Filter -Full:$Full
}

function Get-QRSReloadTask {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]$Client,
        [string]$Id,
        [string]$Filter,
        [switch]$Full
    )
    Get-QRSEntity $Client 'reloadtask' $Id $Filter -Full:$Full
}

function Get-QRSDataConnection {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]$Client,
        [string]$Id,
        [string]$Filter,
        [switch]$Full
    )
    Get-QRSEntity $Client 'dataconnection' $Id $Filter -Full:$Full
}

#endregion

#region Export

# Exports an app to a .qvf: creates an export token, then downloads the file from the returned downloadPath
function Export-QRSApp {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]$Client,
        [Parameter(Mandatory)][string]$Id,
        [Parameter(Mandatory)][string]$OutFile,
        [switch]$SkipData,
        [int]$TimeoutSec = 3600
    )
    $token = [guid]::NewGuid().ToString()
    $query = if ($SkipData) { @{ skipData = 'true' } } else { $null }
    $export = $Client.Invoke("app/$Id/export/$token", 'POST', $null, $query)
    $Client.DownloadFile($export.downloadPath, $OutFile, $TimeoutSec)
}

#endregion

Export-ModuleMember -Function Invoke-QRSRequest, Get-QRSAbout, Get-QRSApiDescription,
    Get-QRSApp, Get-QRSStream, Get-QRSReloadTask, Get-QRSDataConnection, Export-QRSApp
