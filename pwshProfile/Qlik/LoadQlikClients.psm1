function Connect-QlikView {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$QmsHost,
        
        [Parameter(Mandatory = $false)]
        [int]$QmsPort = 4799,
        
        [Parameter(Mandatory = $false)]
        [string]$InterfaceVersion = "IQMS9",

        [Parameter(Mandatory = $false)]
        [switch]$LoadOperations
    )
    
    $scriptPath = "$PSScriptRoot\Clients"
    $qvClientPath = Join-Path $scriptPath "QlikViewClient.ps1"

    Import-module -Name "$PSScriptRoot\Api\QMCFunctions.psm1" -Force
    
    if (-not (Test-Path $qvClientPath)) {
        throw "QlikViewClient.ps1 not found at: $qvClientPath"
    }
    
    . $qvClientPath

    return [QMSClient]::new($QmsHost, $QmsPort, $InterfaceVersion, [bool]$LoadOperations)
}

function Connect-SenseQRS {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$SenseServer
    )
    
    $scriptPath = "$PSScriptRoot\Clients"
    $qrsClientPath = Join-Path $scriptPath "SenseQRSClient.ps1"
    
    if (-not (Test-Path $qrsClientPath)) {
        throw "SenseQRSClient.ps1 not found at: $qrsClientPath"
    }

    . $qrsClientPath

    return [QRSClient]::new($SenseServer)
}

function Connect-SenseEngine {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$SenseServer,

        [Parameter(Mandatory = $false)]
        [string]$VirtualProxy = "",

        [Parameter(Mandatory = $false)]
        [string]$AppId = ""
    )

    $scriptPath = "$PSScriptRoot\Clients"
    $engineClientPath = Join-Path $scriptPath "SenseEngineClient.ps1"

    if (-not (Test-Path $engineClientPath)) {
        throw "SenseEngineClient.ps1 not found at: $engineClientPath"
    }

    . $engineClientPath

    $client = [QlikEngineClient]::new($SenseServer, $VirtualProxy)
    if ($AppId) {
        $client | Add-Member -MemberType NoteProperty -Name App -Value $client.OpenApp($AppId) -Force
    }
    return $client
}


Export-ModuleMember -Function Connect-QlikView, Connect-SenseQRS, Connect-SenseEngine
