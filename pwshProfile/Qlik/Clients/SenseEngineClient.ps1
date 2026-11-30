class QlikApp {
    hidden [QlikEngineClient]$Engine
    [string]$AppId
    [int]$Handle

    QlikApp([QlikEngineClient]$engine, [string]$appId, [int]$handle) {
        $this.Engine = $engine
        $this.AppId = $appId
        $this.Handle = $handle
    }

    # Call på app handle
    [object] InvokeMethod([string]$method, [object]$params) {
        return $this.Engine.InvokeMethod($method, $params, $this.Handle)
    }

    # Call på specifikt handle
    [object] InvokeMethod([string]$method, [object]$params, [int]$handle) {
        return $this.Engine.InvokeMethod($method, $params, $handle)
    }
}

class QlikEngineClient {
    static [System.Net.Cookie]$CachedCookie

    [string]$HostName
    [string]$VirtualProxy
    [System.Net.WebSockets.ClientWebSocket]$WebSocket
    [int]$MessageIdCounter
    [bool]$IsConnected

    QlikEngineClient([string]$hostname, [string]$virtualProxy) {
        $this.HostName = $hostname
        $this.VirtualProxy = if ($virtualProxy -and -not $virtualProxy.StartsWith('/')) { "/$virtualProxy" } else { $virtualProxy }
        $this.MessageIdCounter = 0
        $this.IsConnected = $false

        $this.Connect()
    }

    #Connection
    hidden [void] Connect() {
        Write-Host "=== Connecting to Qlik Engine ===" -ForegroundColor Cyan
        Write-Host "Server: $($this.HostName)"
        Write-Host "Virtual Proxy: $(if ($this.VirtualProxy) { $this.VirtualProxy } else { '(central - no prefix)' })"
        Write-Host "Auth: Windows"
        Write-Host ""

        # session cookie
        Write-Host "Authenticating..." -NoNewline
        $cached = [QlikEngineClient]::CachedCookie
        if ($cached -and -not $cached.Expired -and $cached.Domain.TrimStart(".") -eq $this.HostName) {
            $sessionCookie = $cached
            Write-Verbose "Reusing session cookie"
        } else {
            $sessionCookie = $this.GetSessionCookie()
            [QlikEngineClient]::CachedCookie = $sessionCookie
        }
        Write-Host " OK" -ForegroundColor Green

        #Connectto engineData
        Write-Host "Opening WebSocket connection..." -NoNewline
        $this.ConnectWebSocket($sessionCookie)
        Write-Host " Connected" -ForegroundColor Green
        
        $this.IsConnected = $true
    }

    hidden [object] GetSessionCookie() {
        Add-Type -AssemblyName "System.Net.Http"

        $uri = "https://$($this.HostName)"
        $handler = New-Object System.Net.Http.HttpClientHandler
        $handler.UseDefaultCredentials = $true
        $handler.CookieContainer = New-Object System.Net.CookieContainer
        $client = New-Object System.Net.Http.HttpClient($handler)
        $client.DefaultRequestHeaders.Add("X-Qlik-xrfkey", "ABCDEFG123456789")
        $client.DefaultRequestHeaders.Add("User-Agent", "Windows")
        try {
            $response = $client.GetAsync($uri).Result
        } catch {
            Write-Host $_
        }

        $cookies = $handler.CookieContainer.GetCookies($uri)
        $sessionCookie = $cookies["X-Qlik-Session"]
        if ($sessionCookie) {
            Write-Verbose "Session Cookie retrieved: $($sessionCookie.Name) - $($sessionCookie.Value)"
        }
        return $sessionCookie
    }

    hidden [void] ConnectWebSocket([object]$sessionCookie) {
        # altid engineData on global
        $wsUri = "wss://$($this.HostName)$($this.VirtualProxy)/app/engineData"
        
        Write-Verbose "WebSocket URI: $wsUri"

        $this.WebSocket = New-Object System.Net.WebSockets.ClientWebSocket
        $this.WebSocket.Options.UseDefaultCredentials = $true

        if ($sessionCookie) {
            try {
                $cookieValue = "$($sessionCookie.Name)=$($sessionCookie.Value)"
                $this.WebSocket.Options.SetRequestHeader('Cookie', $cookieValue)
                Write-Verbose "Added session cookie: $($sessionCookie.Name)"
            } catch {
                Write-Verbose "Could not add cookie header: $_"
            }
        }
        
        $uri = [System.Uri] $wsUri
        try {
            $this.WebSocket.ConnectAsync($uri, [System.Threading.CancellationToken]::None).Wait()
        } catch {
            throw "Could not connect to the Qlik Engine at ${wsUri}: $($_.Exception.GetBaseException().Message)"
        }
    }

    [void] Disconnect() {
        if ($this.IsConnected -and $this.WebSocket) {
            Write-Host "Closing WebSocket..." -ForegroundColor Yellow
            try {
                $closeTask = $this.WebSocket.CloseAsync(
                    [System.Net.WebSockets.WebSocketCloseStatus]::NormalClosure,
                    "Done",
                    [Threading.CancellationToken]::None
                )
                $closeTask.Wait()
                $this.IsConnected = $false
                Write-Host "WebSocket closed." -ForegroundColor Green
            } catch {
                Write-Warning "Error closing WebSocket: $_"
            }
        }
    }

    hidden [void] SendJsonRpc([int]$id, [string]$method, [object]$params, [int]$handle) {
        $payload = @{
            jsonrpc = "2.0"
            id      = $id
            method  = $method
            handle  = $handle
            params  = $params
        } | ConvertTo-Json -Depth 100 -Compress   # SetProperties etc. > 10

        Write-Verbose "Sending -> $method (handle: $handle)"

        $bytes = [System.Text.Encoding]::UTF8.GetBytes($payload)
        $segment = New-Object System.ArraySegment[byte] -ArgumentList @(,$bytes)

        $sendTask = $this.WebSocket.SendAsync(
            $segment,
            [System.Net.WebSockets.WebSocketMessageType]::Text,
            $true,
            [Threading.CancellationToken]::None
        )
        $sendTask.Wait()
    }

    hidden [string] ReceiveEngineMessage() {
        $buffer = New-Object byte[] 65536
        $ms = New-Object System.IO.MemoryStream
        $result = $null

        do {
            $segment = New-Object System.ArraySegment[byte] -ArgumentList @(,$buffer)
            $result = $this.WebSocket.ReceiveAsync($segment, [Threading.CancellationToken]::None).Result
            if ($result.MessageType -eq [System.Net.WebSockets.WebSocketMessageType]::Close) {
                $this.IsConnected = $false
                throw "Engine closed the WebSocket: $($this.WebSocket.CloseStatusDescription)"
            }
            $ms.Write($buffer, 0, $result.Count)
        } while (-not $result.EndOfMessage)

        return [System.Text.Encoding]::UTF8.GetString($ms.ToArray())
    }

    hidden [object] GetResponseById([int]$id) {
        $timeout = 0
        $maxIterations = 1000
        
        while ($timeout -lt $maxIterations) {
            $raw = $this.ReceiveEngineMessage()
            try {
                $msg = $raw | ConvertFrom-Json
            } catch {
                $timeout++
                continue
            }
            if ($null -eq $msg.id) {
                Write-Verbose "Received Engine event: $($msg.method)"
                if ($msg.method -in 'OnMaxParallelSessionsExceeded', 'OnSessionTimedOut', 'OnSessionClosed',
                                    'OnEngineWebsocketFailed', 'OnLicenseAccessDenied', 'OnNoEngineAvailable') {
                    # A timed out- ny cookie
                    if ($msg.method -in 'OnSessionTimedOut', 'OnSessionClosed') {
                        [QlikEngineClient]::CachedCookie = $null
                    }
                    $this.IsConnected = $false
                    try { $this.WebSocket.Abort() } catch { }
                    throw "Engine session ended: $($msg.method)"
                }

                $timeout++
                continue
            }
            if ($msg.id -eq $id) {
                return $msg
            }
            $timeout++
        }
        throw "Timeout waiting for response with id: $id"
    }

    [object] InvokeMethod([string]$method, [object]$params) {
        return $this.InvokeMethod($method, $params, -1)
    }

    [object] InvokeMethod([string]$method, [object]$params, [int]$handle) {
        if (-not $this.IsConnected) {
            throw "WebSocket is not connected. Please reconnect."
        }
        #Venter til at vi får rigtigt response, id skal matche
        $this.MessageIdCounter++
        $id = $this.MessageIdCounter

        $this.SendJsonRpc($id, $method, $params, $handle)
        $response = $this.GetResponseById($id)

        if ($response.error) {
            throw "Engine API Error: $($response.error.message) (Code: $($response.error.code))"
        }

        return $response.result
    }

    [QlikApp] OpenApp([string]$appId) {
        return $this.OpenApp($appId, $false)
    }

    # noData = $true åbner uden data
    [QlikApp] OpenApp([string]$appId, [bool]$noData) {
        $result = $this.InvokeMethod("OpenDoc", @{ qDocName = $appId; qNoData = $noData }, -1)
        $appHandle = $result.qReturn.qHandle
        
        Write-Host "Opened app: $appId (Handle: $appHandle$(if ($noData) { ', no data' }))" -ForegroundColor Green
        return [QlikApp]::new($this, $appId, $appHandle)
    }
}