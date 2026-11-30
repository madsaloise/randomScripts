# QlikDeploy.psm1 - shared functions for the Qlik Sense release pipeline.
# Written for unattended use on an Azure DevOps agent: no prompts, errors throw (fails the task).
#
# Talks to Qlik through your QRSClient class (QlikClasses\SenseQRSClient.ps1):
# Windows authentication through the virtual proxy, as the account the agent runs as.
# Requires Windows PowerShell 5.1 (the client's certificate policy does not work in PowerShell 7).

$script:Client = $null

function Get-QlikDeployConfig {
    return (Import-PowerShellDataFile -Path (Join-Path $PSScriptRoot 'config.psd1'))
}

function Write-Log {
    param(
        [string]$Message,
        [switch]$Warning
    )
    if ($Warning) { Write-Host "##vso[task.logissue type=warning]$Message" }   # shows as a warning in Azure DevOps
    else          { Write-Host $Message }
}

# ------------------------------------------------------------------ Connection
function Connect-QlikQRS {
    param(
        [Parameter(Mandatory)][string]$HostName
    )
    $qrsClientPath = Join-Path "$PSScriptRoot\QlikClasses" 'SenseQRSClient.ps1'
    if (-not (Test-Path $qrsClientPath)) { throw "SenseQRSClient.ps1 not found at: $qrsClientPath" }
    . $qrsClientPath
    $script:Client = [QRSClient]::new($HostName)
    # Check forbindelse til QRS
    try   { $script:Client.Invoke('about', 'GET', $null, $null) | Out-Null }
    catch { throw "Cannot reach QRS on $HostName as $env:USERDOMAIN\$env:USERNAME : $_" }
    Write-Log "Connected to QRS on $HostName"
}

# ------------------------------------------------------------------ QRS calls
function Invoke-Qrs {
    # Endpoint is relative to /qrs, e.g. 'app/full'. Query values are escaped by the client.
    param(
        [ValidateSet('GET', 'POST', 'PUT', 'DELETE')]
        [string]$Method = 'GET',
        [Parameter(Mandatory)][string]$Endpoint,
        [hashtable]$Query,
        $Body
    )
    if (-not $script:Client) { throw 'Not connected. Call Connect-QlikQRS first.' }
    return $script:Client.Invoke($Endpoint, $Method, $Body, $Query)
}

function Export-QrsApp {
    # Creates an export token, then downloads the file from the proxy. Without data unless -IncludeData.
    param(
        [Parameter(Mandatory)][string]$AppId,
        [Parameter(Mandatory)][string]$FilePath,
        [switch]$IncludeData
    )
    $token  = [guid]::NewGuid().ToString()
    $skip   = if ($IncludeData) { 'false' } else { 'true' }
    $export = Invoke-Qrs -Method POST -Endpoint "app/$AppId/export/$token" -Query @{ skipData = $skip }
    $script:Client.DownloadFile($export.downloadPath, $FilePath) | Out-Null   # Qlik removes the export after one download
    if (-not (Test-Path $FilePath) -or (Get-Item $FilePath).Length -eq 0) { throw "Export of app $AppId failed." }
}

function Import-QrsApp {
    # The client has no binary upload, so this posts the .qvf directly with the client's xrfkey and session.
    # The session is already logged in (Connect-QlikQRS calls 'about'), so the upload doesn't run into a
    # Windows-authentication challenge, which can close the connection while the file is being sent.
    param(
        [Parameter(Mandatory)][string]$FilePath,
        [Parameter(Mandatory)][string]$Name
    )
    $c   = $script:Client
    $uri = "$($c.BaseUrl)/app/upload?name=$([uri]::EscapeDataString($Name))&xrfkey=$($c.XrfKey)"
    $app = Invoke-RestMethod -Uri $uri -Method Post -InFile $FilePath -ContentType 'application/vnd.qlik.sense.app' `
                             -Headers @{ 'X-Qlik-Xrfkey' = $c.XrfKey; 'User-Agent' = 'Windows' } `
                             -WebSession $c.WebSession -TimeoutSec 3600
    if (-not $app.id) { throw "Import of $FilePath failed." }
    return $app
}

# ------------------------------------------------------------------ Lookups
function Get-QrsLiteral {
    param(
        [string]$Value
    )
    $Value.Replace("'", "''")
}

function Get-QrsStream {
    param(
        [Parameter(Mandatory)][string]$Name
    )
    $s = @(Invoke-Qrs -Endpoint 'stream' -Query @{ filter = "name eq '$(Get-QrsLiteral $Name)'" } | Where-Object { $_ })
    if ($s.Count -ne 1) { throw "Expected one stream named '$Name', found $($s.Count)." }
    return $s[0]
}

function Find-QrsApp {
    # App by name in a stream. $null if not there, error if the name is not unique.
    param(
        [Parameter(Mandatory)][string]$Name,
        [Parameter(Mandatory)][string]$StreamName
    )
    $stream = Get-QrsStream -Name $StreamName
    $apps   = @(Invoke-Qrs -Endpoint 'app/full' -Query @{ filter = "name eq '$(Get-QrsLiteral $Name)' and stream.id eq $($stream.id)" } | Where-Object { $_ })
    if ($apps.Count -gt 1) { throw "More than one app named '$Name' in stream '$StreamName'." }
    if ($apps.Count -eq 1) { return $apps[0] }
    return $null
}

function Find-QrsMarkedApp {
    # All apps with the release custom property (e.g. DeployStatus = ReadyForDeploy)
    param(
        [Parameter(Mandatory)][string]$PropertyName,
        [Parameter(Mandatory)][string]$PropertyValue
    )
    $filter = "customProperties.definition.name eq '$(Get-QrsLiteral $PropertyName)' and customProperties.value eq '$(Get-QrsLiteral $PropertyValue)'"
    $apps   = @(Invoke-Qrs -Endpoint 'app/full' -Query @{ filter = $filter } | Where-Object { $_ })
    return @($apps | Where-Object {
        @($_.customProperties | Where-Object { $_.definition.name -eq $PropertyName -and $_.value -eq $PropertyValue }).Count -gt 0
    })
}

function Clear-QrsMarkedApp {
    # Removes the release custom property from one app
    param(
        [Parameter(Mandatory)][string]$AppId,
        [Parameter(Mandatory)][string]$PropertyName
    )
    $app  = Invoke-Qrs -Endpoint "app/$AppId"
    $body = @{}
    foreach ($p in $app.PSObject.Properties) { $body[$p.Name] = $p.Value }   # send the full app so nothing else changes
    $body.customProperties = @($app.customProperties | Where-Object { $_.definition.name -ne $PropertyName })
    Invoke-Qrs -Method PUT -Endpoint "app/$AppId" -Body $body | Out-Null
}

# ------------------------------------------------------------------ Deploy
function Backup-QlikApp {
    # Exports the current version of each app that is about to be replaced in a stream.
    # Runs before any change, so a failed backup stops the stage with nothing touched.
    param(
        # Manifest entries (Name, File)
        [Parameter(Mandatory)][object[]]$Apps,
        [Parameter(Mandatory)][string]$StreamName,
        [Parameter(Mandatory)][string]$Path,
        [switch]$IncludeData
    )
    New-Item -ItemType Directory -Path $Path -Force | Out-Null
    foreach ($a in $Apps) {
        $existing = Find-QrsApp -Name $a.Name -StreamName $StreamName
        if (-not $existing) { Write-Log "No backup needed for '$($a.Name)' (new in '$StreamName')"; continue }
        $file = Join-Path $Path $a.File
        if (Test-Path $file) {   # stage re-run after a failure: the first backup is the real pre-release version
            Write-Log "Keeping backup from the earlier attempt: $file"; continue
        }
        Export-QrsApp -AppId $existing.id -FilePath $file -IncludeData:$IncludeData
        Write-Log "Backed up '$($a.Name)' from '$StreamName' to $file"
    }
}

function Copy-QrsApp {
    # Server-side copy, including data. Returns the new (unpublished) app.
    param(
        [Parameter(Mandatory)][string]$AppId,
        [Parameter(Mandatory)][string]$Name
    )
    $app = Invoke-Qrs -Method POST -Endpoint "app/$AppId/copy" -Query @{ name = $Name }
    if (-not $app.id) { throw "Copy of app $AppId failed." }
    return $app
}

function Install-QlikApp {
    # Puts an unpublished staging app live in a stream:
    #   app with that name already in the stream -> replace its content (keeps ID, tasks, security, links), delete staging app
    #   otherwise                                -> publish the staging app under its final name
    param(
        [Parameter(Mandatory)][string]$StagingAppId,
        [Parameter(Mandatory)][string]$Name,
        [Parameter(Mandatory)][string]$StreamName
    )
    try {
        $existing = Find-QrsApp -Name $Name -StreamName $StreamName
        if ($existing) {
            Invoke-Qrs -Method PUT -Endpoint "app/$StagingAppId/replace" -Query @{ app = $existing.id } | Out-Null
            Invoke-Qrs -Method DELETE -Endpoint "app/$StagingAppId" | Out-Null
            Write-Log "Replaced '$Name' in '$StreamName'"
            return $existing.id
        }
        $stream = Get-QrsStream -Name $StreamName
        Invoke-Qrs -Method PUT -Endpoint "app/$StagingAppId/publish" -Query @{ stream = $stream.id; name = $Name } | Out-Null
        Write-Log "Published new app '$Name' to '$StreamName'"
        return $StagingAppId
    }
    catch {
        try { Invoke-Qrs -Method DELETE -Endpoint "app/$StagingAppId" | Out-Null } catch { }   # don't leave staging apps behind
        throw
    }
}

function Invoke-QlikReload {
    # Reloads an app with its reload task (creates one, without schedule, if missing) and waits.
    param(
        [Parameter(Mandatory)][string]$AppId,
        [Parameter(Mandatory)][string]$AppName,
        [int]$TimeoutMinutes = 60
    )

    $task = @(Invoke-Qrs -Endpoint 'reloadtask/full' -Query @{ filter = "app.id eq $AppId" } | Where-Object { $_ }) | Select-Object -First 1
    if (-not $task) {
        $task = Invoke-Qrs -Method POST -Endpoint 'reloadtask/create' -Body @{
            task = @{ name = "Reload - $AppName"; taskType = 0; enabled = $true; taskSessionTimeout = 1440; maxRetries = 0; app = @{ id = $AppId } }
            schemaEvents = @(); compositeEvents = @()
        }
        Write-Log "Created reload task 'Reload - $AppName' (no schedule - add one in the QMC)" -Warning
    }

    $before = Invoke-Qrs -Endpoint "reloadtask/$($task.id)"
    $prev   = [string]$before.operational.lastExecutionResult.startTime
    Invoke-Qrs -Method POST -Endpoint "task/$($task.id)/start" | Out-Null
    Write-Log "Reloading '$AppName'..."

    # 7 = FinishedSuccess; 6 Aborted, 8 FinishedFail, 9 Skipped, 11 Error
    $deadline = (Get-Date).AddMinutes($TimeoutMinutes)
    while ((Get-Date) -lt $deadline) {
        Start-Sleep -Seconds 10
        $r = (Invoke-Qrs -Endpoint "reloadtask/$($task.id)").operational.lastExecutionResult
        if (-not $r -or [string]$r.startTime -eq $prev) { continue }
        switch ([int]$r.status) {
            7                      { Write-Log "Reload of '$AppName' succeeded"; return }
            { $_ -in 6, 8, 9, 11 } { throw "Reload of '$AppName' failed (status $($r.status)). See the task log in the QMC." }
        }
    }
    throw "Reload of '$AppName' did not finish within $TimeoutMinutes minutes."
}

Export-ModuleMember -Function Get-QlikDeployConfig, Write-Log, Connect-QlikQRS, Export-QrsApp, Import-QrsApp,
                              Find-QrsApp, Find-QrsMarkedApp, Clear-QrsMarkedApp, Backup-QlikApp, Copy-QrsApp, Install-QlikApp, Invoke-QlikReload
