function New-ReminderPopup {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory, Position = 0)]
        [string]$Text,
        
        # "dd-MM-yyyy", "dd/MM/yyyy", "dd-MM", eller "dd/MM" 
        [Parameter(Position = 1)]
        [string]$Date,

        # "HH", "HH:mm", eller "HH:mm:ss".
        [Parameter(Position = 2)]
        [string]$Time = (Get-Date -Format 'HH:mm:ss')
    )

    $Title    = "Reminder"
    $TaskName = "Reminder_$(Get-Date -Format 'yyyyMMdd_HHmmss')_$([guid]::NewGuid().ToString('N').Substring(0,6))"

    $timeFormats = [string[]]@('%H', 'HH', 'H:mm', 'HH:mm', 'H:mm:ss', 'HH:mm:ss')
    $tmp = [datetime]::MinValue
    $parsedTime = [datetime]::TryParseExact(
        $Time, $timeFormats,
        [System.Globalization.CultureInfo]::InvariantCulture,
        [System.Globalization.DateTimeStyles]::None, [ref]$tmp)
    if (-not $parsedTime) {
        throw "Kan ikke parse -Time '$Time'. Brug 'HH', 'HH:mm', eller 'HH:mm:ss'."
    }
    $tod = $tmp.TimeOfDay

    if ([string]::IsNullOrWhiteSpace($Date)) {
        $day = (Get-Date).Date
        $target = $day + $tod
        if ($target -le (Get-Date)) { $target = $target.AddDays(1) }
    }
    else {
        $longFormats  = [string[]]@('dd-MM-yyyy', 'dd/MM/yyyy')
        $shortFormats = [string[]]@('dd-MM', 'dd/MM')
        $tmp = [datetime]::MinValue
        $hasYear = [datetime]::TryParseExact(
            $Date, $longFormats,
            [System.Globalization.CultureInfo]::InvariantCulture,
            [System.Globalization.DateTimeStyles]::None, [ref]$tmp)
        if (-not $hasYear) {
            if (-not [datetime]::TryParseExact(
                    $Date, $shortFormats,
                    [System.Globalization.CultureInfo]::InvariantCulture,
                    [System.Globalization.DateTimeStyles]::None, [ref]$tmp)) {
                throw "Kan ikke parse -Date '$Date'. Brug 'dd-MM-yyyy', 'dd/MM/yyyy', 'dd-MM', eller 'dd/MM'."
            }
        }
        $target = $tmp.Date + $tod
        if (-not $hasYear -and $target -le (Get-Date)) {
            $target = $target.AddYears(1)
        }
    }

    if ($target -le (Get-Date)) {
        Write-Warning "Reminder-tid ($target) er i fortiden. Intet planlagt."
        return
    }

    $escText  = $Text  -replace "'", "''"
    $escTitle = $Title -replace "'", "''"

    $command = @"
Add-Type -AssemblyName PresentationFramework;
[System.Windows.MessageBox]::Show('$escText','$escTitle','OK','Information') | Out-Null;
Unregister-ScheduledTask -TaskName '$TaskName' -Confirm:`$false
"@

    $encoded = [Convert]::ToBase64String(
        [System.Text.Encoding]::Unicode.GetBytes($command)
    )

    $action    = New-ScheduledTaskAction -Execute 'powershell.exe' `
        -Argument "-NoProfile -WindowStyle Hidden -EncodedCommand $encoded"
    $trigger   = New-ScheduledTaskTrigger -Once -At $target
    $principal = New-ScheduledTaskPrincipal -UserId $env:USERNAME -LogonType Interactive -RunLevel Limited
    $settings  = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -StartWhenAvailable

    Register-ScheduledTask -TaskName $TaskName `
        -Action $action -Trigger $trigger -Principal $principal -Settings $settings `
        -Description "One-time reminder: $Text" | Out-Null

    [pscustomobject]@{
        TaskName = $TaskName
        FiresAt  = $target
        Message  = $Text
    }
}

function Get-ReminderPopup {
    Get-ScheduledTask | Where-Object { $_.TaskName -like 'Reminder_*' } |
        Select-Object TaskName,
            @{n='NextRun';e={ ($_ | Get-ScheduledTaskInfo).NextRunTime }},
            State, Description
}

function Remove-ReminderPopup {
    [CmdletBinding()]
    param([Parameter(Mandatory, ValueFromPipelineByPropertyName)][string]$TaskName)
    process {
        Unregister-ScheduledTask -TaskName $TaskName -Confirm:$false
    }
}
