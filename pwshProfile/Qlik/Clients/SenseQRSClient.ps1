class QRSClient {
    [string]$BaseUrl
    [string]$ServerRoot
    [string]$XrfKey
    [hashtable]$Headers
    #[Microsoft.PowerShell.Commands.WebRequestSession]
    $WebSession

    QRSClient([string]$senseServer) {
        if ($senseServer -notmatch '^https://') {
            $senseServer = "https://$senseServer"
        }

        $this.ServerRoot = $senseServer
        $this.BaseUrl = "$senseServer/qrs"
        $this.XrfKey = $this.GenerateXrfKey()

        $this.Headers = @{
            "X-Qlik-Xrfkey" = $this.XrfKey
            "Content-Type"  = "application/json"
            "Accept"        = "application/json"
            "User-Agent"    = "Windows"
        }
        $this.WebSession = New-Object Microsoft.PowerShell.Commands.WebRequestSession
        $this.WebSession.Credentials = [System.Net.CredentialCache]::DefaultCredentials
        $this.WebSession.UseDefaultCredentials = $true

        # Warmup
        try { $this.Invoke("about") | Out-Null } catch { }

        Write-Host "Connected to Qlik Sense QRS: $senseServer" -ForegroundColor Green
    }

    #Connection
    hidden [string] GenerateXrfKey() {
        $chars = "0123456789abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ"
        $key = ""
        for ($i = 0; $i -lt 16; $i++) {
            $key += $chars[(Get-Random -Minimum 0 -Maximum $chars.Length)]
        }
        return $key
    }

    hidden [string] BuildUri([string]$endpoint, [hashtable]$queryParams) {
        $uri = "$($this.BaseUrl)/$($endpoint.TrimStart('/'))"
        $queryString = "xrfkey=$($this.XrfKey)"

        if ($queryParams -and $queryParams.Count -gt 0) {
            foreach ($key in $queryParams.Keys) {
                $queryString += "&$key=$([System.Uri]::EscapeDataString([string]$queryParams[$key]))"
            }
        }

        return "$uri`?$queryString"
    }

    [object] Invoke([string]$endpoint) {
        return $this.Invoke($endpoint, "GET", $null, $null)
    }

    [object] Invoke([string]$endpoint, [string]$method) {
        return $this.Invoke($endpoint, $method, $null, $null)
    }

    [object] Invoke([string]$endpoint, [string]$method, [object]$body) {
        return $this.Invoke($endpoint, $method, $body, $null)
    }

    [object] Invoke([string]$endpoint, [string]$method, [object]$body, [hashtable]$queryParams) {
        $params = @{
            Uri        = $this.BuildUri($endpoint, $queryParams)
            Method     = $method
            Headers    = $this.Headers
            WebSession = $this.WebSession
        }

        if ($null -ne $body) {
            $params.Body = if ($body -is [string]) { $body } else { $body | ConvertTo-Json -Depth 10 }
        }
        elseif ($method -in @("POST", "PUT", "DELETE")) {
            # QRS rejects bodyless writes without Content-Length; force an empty body.
            $params.Body = ""
        }

        try {
            return Invoke-RestMethod @params
        }
        catch {
            $errorMessage = "QRS API Error on '$method $endpoint': $($_.Exception.Message)"
            if ($_.ErrorDetails.Message) {
                $errorMessage += "`nDetails: $($_.ErrorDetails.Message)"
            }
            throw $errorMessage
        }
    }

    # Downloads a file served from the virtual proxy root (e.g. the downloadPath returned by /app/{id}/export/{token}).
    [string] DownloadFile([string]$downloadPath, [string]$outFile) {
        return $this.DownloadFile($downloadPath, $outFile, 3600)
    }

    [string] DownloadFile([string]$downloadPath, [string]$outFile, [int]$timeoutSec) {
        $path = $downloadPath.TrimStart('/')
        $separator = if ($path -match '\?') { '&' } else { '?' }
        $uri = "$($this.ServerRoot)/$path$separator" + "xrfkey=$($this.XrfKey)"

        # Tempcontent lives outside /qrs
        $params = @{
            Uri                   = $uri
            Method                = "GET"
            Headers               = @{ "X-Qlik-Xrfkey" = $this.XrfKey; "User-Agent" = "Windows" }
            UseDefaultCredentials = $true
            OutFile               = $outFile
            TimeoutSec            = $timeoutSec
        }

        try {
            Invoke-WebRequest @params | Out-Null
            return (Resolve-Path $outFile).Path
        }
        catch {
            $errorMessage = "QRS download error on '$downloadPath': $($_.Exception.Message)"
            if ($_.ErrorDetails.Message) {
                $errorMessage += "`nDetails: $($_.ErrorDetails.Message)"
            }
            throw $errorMessage
        }
    }

    [void] Disconnect() {
        Write-Host "Disconnecting from QRS: $($this.BaseUrl)" -ForegroundColor Yellow
        $this.Headers = $null
        $this.XrfKey = $null
        $this.BaseUrl = $null
        Write-Host "QRS client disconnected" -ForegroundColor Green
    }
}
