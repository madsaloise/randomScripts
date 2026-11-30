class QMSClient {

    [string]$BaseUrl
    [string]$InterfaceVersion
    [string]$ServiceKey
    [string]$Namespace
    hidden [PSCustomObject]$MethodInfo
    hidden [PSCustomObject]$EnumInfo
    hidden [PSCustomObject]$DataObjectInfo
    hidden [bool]$OperationsLoaded = $false

    QMSClient([string]$qmsHost, [int]$qmsPort, [string]$iface) {
        $this.Init($qmsHost, $qmsPort, $iface, $false)
    }

    QMSClient([string]$qmsHost, [int]$qmsPort, [string]$iface, [bool]$loadOperations) {
        $this.Init($qmsHost, $qmsPort, $iface, $loadOperations)
    }

    hidden [void] Init([string]$qmsHost, [int]$qmsPort, [string]$iface, [bool]$loadOperations) {
        $this.BaseUrl          = "http://${qmsHost}:${qmsPort}/QMS/Service"
        $this.InterfaceVersion = $iface
        $this.Namespace        = Get-XmlNamespace -iface $iface
        $this.ServiceKey       = ""
        $this.MethodInfo       = [PSCustomObject]@{}
        $this.EnumInfo         = [PSCustomObject]@{}
        $this.DataObjectInfo   = [PSCustomObject]@{}

        # Init med service key, skal injectes i fremtidige kald
        $this.ServiceKey = $this.GetTimeLimitedServiceKey()
        Write-EnhancedLog "Connected using $iface. Service key: $($this.ServiceKey)"

        if ($loadOperations) {
            $this.LoadQMSOperations()
        }
    }

    # Lazy-load accessors: first call triggers LoadQMSOperations
    [PSCustomObject] GetMethodInfo() {
        if (-not $this.OperationsLoaded) { $this.LoadQMSOperations() }
        return $this.MethodInfo
    }

    [PSCustomObject] GetEnumInfo() {
        if (-not $this.OperationsLoaded) { $this.LoadQMSOperations() }
        return $this.EnumInfo
    }

    [PSCustomObject] GetDataObjectInfo() {
        if (-not $this.OperationsLoaded) { $this.LoadQMSOperations() }
        return $this.DataObjectInfo
    }
    #Starter en client
    [xml] Invoke([string]$operation, [string]$innerXml) {

        $soapAction = Get-SoapAction -iface $this.InterfaceVersion -operation $operation

        $client = New-Object System.Net.WebClient
        $client.Encoding = [System.Text.Encoding]::UTF8
        $client.Credentials = [System.Net.CredentialCache]::DefaultNetworkCredentials
        $client.Headers.Add("Content-Type", "text/xml; charset=utf-8")
        $client.Headers.Add("SOAPAction", "`"$soapAction`"")

        $key = if ($this.ServiceKey) { $this.ServiceKey } else { "" }
        $client.Headers.Add("X-Service-Key", $key)

        $envelope = @"
<?xml version="1.0" encoding="utf-8"?>
<soap:Envelope xmlns:soap="http://schemas.xmlsoap.org/soap/envelope/"
               xmlns:pix="$($this.Namespace)">
  <soap:Body>
    <pix:$operation>
      $innerXml
    </pix:$operation>
  </soap:Body>
</soap:Envelope>
"@
        try {
            $utf8 = [System.Text.Encoding]::UTF8
            $envelopeBytes = $utf8.GetBytes($envelope)
            $responseBytes = $client.UploadData($this.BaseUrl, "POST", $envelopeBytes)
            $response = $utf8.GetString($responseBytes)
            
            return [xml]$response
        }
        catch [System.Net.WebException] {
            $stream  = $_.Exception.Response.GetResponseStream()
            $reader  = New-Object System.IO.StreamReader($stream)
            $detail  = $reader.ReadToEnd()
            throw "SOAP fault on '$operation':`n$detail"
        }
    }

    # GetTimeLimitedServiceKey — bruges til connection
    # Reference: https://help.qlik.com/pt-PT/qlikview-developer/12.1/apis/QMS%20API/html/M_PIX_Services_V12_IQMS_GetTimeLimitedServiceKey.htm

    hidden [string] GetTimeLimitedServiceKey() {
        $response = $this.Invoke("GetTimeLimitedServiceKey", "")
        return $response.Envelope.Body.GetTimeLimitedServiceKeyResponse.GetTimeLimitedServiceKeyResult
    }

    # Load QMS operations from XSD (invoked lazily via GetMethodInfo/GetEnumInfo/GetDataObjectInfo, or eagerly via constructor switch)
    [void] LoadQMSOperations() {
        try {       
            # wsdl
            try {
                $wsdl = [xml](Invoke-WebRequest "$($this.BaseUrl)?wsdl" -UseBasicParsing).Content
                
                $wsdlImport = $wsdl.definitions.import | Where-Object { $_.namespace -eq $this.Namespace }
                if (-not $wsdlImport) {Write-Host "Could not find import for namespace: $($this.Namespace)" -ForegroundColor Yellow}

                $versionWsdl = [xml](Invoke-WebRequest $wsdlImport.location -UseBasicParsing).Content
                
                $schemaImport = $versionWsdl.definitions.types.schema.import | 
                Where-Object { $_.namespace -eq $this.Namespace }
                if (-not $schemaImport) {Write-Host "Could not find schema import for namespace: $($this.Namespace)" -ForegroundColor Yellow}

                #finder target 
                $targetXsd = [xml](Invoke-WebRequest $schemaImport.schemaLocation -UseBasicParsing).Content
                if (-not $targetXsd -or $targetXsd.schema.targetNamespace -ne $this.Namespace) {Write-Host "XSD validation failed for namespace: $($this.Namespace)" -ForegroundColor Yellow}
                
                # GetMethodInfo support objekter til at forklare datatype
                $versionWsdl.definitions.types.schema.import | ForEach-Object {
                    $ns = $_.namespace
                    # Focus on QMS data object namespaces
                    if ($ns -like "*PIX.QMSAPI*") {
                        try {
                            $schemaXml = [xml](Invoke-WebRequest $_.schemaLocation -UseBasicParsing).Content
                            
                            # simple
                            $schemaXml.schema.simpleType | Where-Object { $_.restriction.enumeration } | ForEach-Object {
                                $enumName = $_.name -replace '\.', '_'
                                $enumValues = $_.restriction.enumeration | Select-Object -ExpandProperty value
                                $this.EnumInfo | Add-Member -MemberType NoteProperty -Name $enumName -Value $enumValues -Force
                            }
                            
                            # complex types
                            $schemaXml.schema.complexType | ForEach-Object {
                                $typeName = $_.name -replace '\.', '_'
                                $properties = @()
                                if ($_.sequence.element) {
                                    $_.sequence.element | ForEach-Object {
                                        $properties += [PSCustomObject]@{
                                            Name = $_.name
                                            Type = $_.type -replace '.*:', ''
                                            MinOccurs = $_.minOccurs
                                            MaxOccurs = $_.maxOccurs
                                        }
                                    }
                                }
                                if ($properties.Count -gt 0) {
                                    $this.DataObjectInfo | Add-Member -MemberType NoteProperty -Name $typeName -Value $properties -Force
                                }
                            }
                        } catch {
                            Write-Verbose "Could not fetch schema: $($_.schemaLocation)"
                        }
                    }
                }
            } catch {
                throw $_ 
            }
            
            #build GetMethodInfo
            $targetXsd.schema.element | Where-Object { $_.name -notlike "*Response" } | ForEach-Object {
                $operationName = $_.name
                $inputElement = $_
                $outputElement = $targetXsd.schema.element | Where-Object { $_.name -eq "${operationName}Response" }
                
                # input 
                $params = @()
                if ($inputElement.complexType.sequence.element) {
                    $inputElement.complexType.sequence.element | ForEach-Object {
                        $params += [PSCustomObject]@{
                            Name = $_.name
                            Type = $_.type -replace '.*:', ''
                        }
                    }
                }
                
                #  output
                $returns = @()
                if ($outputElement.complexType.sequence.element) {
                    $outputElement.complexType.sequence.element | ForEach-Object {
                        $returns += [PSCustomObject]@{
                            Name = $_.name
                            Type = $_.type -replace '.*:', ''
                        }
                    }
                }
                
                # GetMethodInfo
                $methodInfo = [PSCustomObject]@{
                    Name       = $operationName
                    Parameters = $params
                    Returns    = $returns
                }
                
                $this.MethodInfo | Add-Member -MemberType NoteProperty -Name $operationName -Value $methodInfo -Force
            }

            $this.OperationsLoaded = $true
        }
        catch {
            Write-Warning "Failed to load QMS operation metadata: $_"
        }
    }

    <# InvokeMethod
     Returns the result element (Envelope.Body.FirstChild.FirstChild) (fits around 80% of api calls)
     Set returnFullResponse=$true for full envelope
    #>
    [object] InvokeMethod([string]$methodName, [hashtable]$parameters) {
        return $this.InvokeMethod($methodName, $parameters, $false)
    }
    
    [object] InvokeMethod([string]$methodName, [hashtable]$parameters, [bool]$returnFullResponse) {
        $innerXml = ""
        foreach ($key in $parameters.Keys) {
            $value = $parameters[$key]
            if ($value -is [array]) {
                $innerXml += "<pix:$key>"
                foreach ($item in $value) {
                    $innerXml += "<a:guid xmlns:a=`"http://schemas.microsoft.com/2003/10/Serialization/Arrays`">$item</a:guid>"
                }
                $innerXml += "</pix:$key>"
            }
            else {
                $innerXml += "<pix:$key>$value</pix:$key>"
            }
        }
        $response = $this.Invoke($methodName, $innerXml)
        
        if ($returnFullResponse) {
            return $response
        }
        else {
            # Ligner ret standard output fra API'et
            return $response.Envelope.Body.FirstChild.FirstChild
        }
    }


    [array] CheckLicenseServerStatus([string]$param) {
        $response = $this.InvokeMethod("CheckLicenseServerStatus", @{}, $true)
        $result = $response.Envelope.Body.CheckLicenseServerStatusResponse.CheckLicenseServerStatusResult
        return @($result)
    }
    
    [array] ListOperations() {
        return $this.GetMethodInfo().PSObject.Properties.Name
    }
    
    [void] Disconnect() {
        Write-Host "Disconnecting from QMS: $($this.BaseUrl)" -ForegroundColor Yellow
        $this.ServiceKey = $null
        $this.BaseUrl = $null
        $this.InterfaceVersion = $null
        Write-Host "QMS client disconnected" -ForegroundColor Green
    }
    
    <#
    Calling InvokeMethod 
        [array] NewMethod([string]$param) {
            $response = $this.InvokeMethod("GetNewMethod", @{ paramName = $param })
            $result = $response.Envelope.Body.GetNewMethodResponse.GetNewMethodResult.Items
            return @($result)
        }
    #>
}


