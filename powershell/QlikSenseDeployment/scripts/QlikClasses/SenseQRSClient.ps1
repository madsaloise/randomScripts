class QRSClient {
    [string]$BaseUrl
    [string]$ServerRoot
    [string]$XrfKey
    [hashtable]$Headers
    [Microsoft.PowerShell.Commands.WebRequestSession]$WebSession
    QRSClient([string]$senseServer) {
        if ($senseServer -notmatch '^https://') {
            $senseServer = "https://$senseServer"
        }

        $this.ServerRoot = $senseServer
        $this.BaseUrl = "$senseServer/qrs"
        $this.XrfKey = $this.GenerateXrfKey()

        $this.Headers = @{
            "X-Qlik-Xrfkey" = $this.XrfKey
            "Content-Type" = "application/json"
            "Accept" = "application/json"
            "User-Agent" = "Windows"
        }
        $this.WebSession = New-Object Microsoft.PowerShell.Commands.WebRequestSession
        $this.WebSession.Credentials = [System.Net.CredentialCache]::DefaultCredentials
        $this.WebSession.UseDefaultCredentials = $true
        $this.ConfigureSecurity()
    }
    # Init methods
    hidden [string] GenerateXrfKey() {
        $chars = "0123456789abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ"
        $key = ""
        for ($i = 0; $i -lt 16; $i++) {
            $key += $chars[(Get-Random -Minimum 0 -Maximum $chars.Length)]
        }
        return $key
    }
    hidden [void] ConfigureSecurity() {
        [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
        if (-not ([System.Management.Automation.PSTypeName]'TrustAllCertsPolicy').Type) {
            Add-Type @"
using System.Net;
using System.Security.Cryptography.X509Certificates;
public class TrustAllCertsPolicy : ICertificatePolicy {
    public bool CheckValidationResult(
        ServicePoint srvPoint, X509Certificate certificate,
        WebRequest request, int certificateProblem) {
        return true;
    }
}
"@
        }
        [System.Net.ServicePointManager]::CertificatePolicy = New-Object TrustAllCertsPolicy
    }

    hidden [string] BuildUri([string]$endpoint, [hashtable]$queryParams) {
        $uri = "$($this.BaseUrl)/$endpoint"

        $queryString = "xrfkey=$($this.XrfKey)"

        if ($queryParams -and $queryParams.Count -gt 0) {
            foreach ($key in $queryParams.Keys) {
                $value = $queryParams[$key]
                $queryString += "&$key=$([System.Uri]::EscapeDataString($value))"
            }
        }

        return "$uri`?$queryString"
    }

    #Opret invoke til standardcalls forneden
    [object] Invoke([string]$endpoint, [string]$method, [object]$body, [hashtable]$queryParams) {
        $uri = $this.BuildUri($endpoint, $queryParams)

        $params = @{
            Uri = $uri
            Method = $method
            Headers = $this.Headers
            WebSession = $this.WebSession
        }

        if ($null -ne $body) {
            if ($body -is [string]) {
                $params.Body = $body
            }
            else {
                $params.Body = ($body | ConvertTo-Json -Depth 10)
            }
        }
        elseif ($method -in @("POST", "PUT", "DELETE")) {
            # Deaulter til tom body
            $params.Body = ""
        }

        try {
            $response = Invoke-RestMethod @params
            return $response
        }
        catch {
            $errorMessage = "QRS API Error on '$method $endpoint': $($_.Exception.Message)"
            if ($_.ErrorDetails.Message) {
                $errorMessage += "`nDetails: $($_.ErrorDetails.Message)"
            }
            throw $errorMessage
        }
    }

    # Downloader en fil fra den tempcontent(f.eks. downloadPath returneret af /app/{id}/export/{token}).
    [string] DownloadFile([string]$downloadPath, [string]$outFile) {
        $path = $downloadPath.TrimStart('/')
        $separator = if ($path -match '\?') { '&' } else { '?' }
        $uri = "$($this.ServerRoot)/$path$separator" + "xrfkey=$($this.XrfKey)"
        #Tempcontent leveres uden for /qrs; brug minimale headers + Windows auth direkte, så jeg ikke er afhængig af session cookie.
        $params = @{
            Uri                   = $uri
            Method                = "GET"
            Headers               = @{ "X-Qlik-Xrfkey" = $this.XrfKey; "User-Agent" = "Windows" }
            UseDefaultCredentials = $true
            OutFile               = $outFile
            TimeoutSec            = 3600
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
}
