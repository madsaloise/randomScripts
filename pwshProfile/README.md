# PowerShell Profile Modules

Genbrugelige PowerShell moduler der kan importeres i dine scripts eller profile.

## Struktur

```
pwshProfile/
├─ profile.ps1                  # Importerer Andet\, Qlik\LoadQlikClients, Qlik\Api\QS* og Qlik\Tools\
├─ Andet/                       # Generelle moduler (ikke Qlik)
└─ Qlik/
   ├─ LoadQlikClients.psm1      # Connect-SenseEngine, Connect-SenseQRS, Connect-QlikView
   ├─ Clients/                  # Klasser - kun forbindelse/transport
   ├─ Api/                      # Rå dataadgang (QSEngineFunctions, QSQRSFunctions, QMCFunctions)
   ├─ Tools/                    # Brugsfunktioner (master items, item usage, unused items ...)
   └─ docs/qix.json             # Engine API reference (Get-QSQixMethodInfo)
```

Klasserne i `Qlik\Clients` holdes minimale; alt der læser eller ændrer indhold ligger som funktioner i `Qlik\Api`, der tager klienten (`-Client`) eller appen (`-App`) som parameter:

```powershell
$qrs  = Connect-SenseQRS -SenseServer "sense-server.domain.dk"
$apps = Get-QRSApp -Client $qrs -Filter "stream.name eq 'Finance'"

$engine = Connect-SenseEngine -SenseServer "sense-server.domain.dk"
$app    = $engine.OpenApp($apps[0].id, $true)
Get-QSMasterItems -App $app -Kind measure
```

## Moduler (Andet)

### EnhancedLogger.psm1
Avanceret logging modul med farvet console output og HTML log generation.

**Features:**
- Farvet output til console med ANSI codes
- Kan generere pæne HTML logs
- Forskellige log niveauer (info, warning, error, success)
- Brugt af mange andre scripts i dette repo

**Brug:**
```powershell
Import-Module .\pwshProfile\Andet\EnhancedLogger.psm1
Start-EnhancedLog -LogPath "C:\logs\mylog.html"
Write-EnhancedLog "Dette er en log besked" -ForegroundColor Green
Stop-EnhancedLog
```

### Send-OutlookMail.psm1
Wrapper til at sende emails via Outlook COM objektet.

**Brug:**
```powershell
Import-Module .\pwshProfile\Andet\Send-OutlookMail.psm1
Send-OutlookMail -To "email@domain.dk" -Subject "Test" -Body "Besked" -Attachments @("C:\fil.txt")
```

## Installation i Profile

Hvis du vil have disse moduler tilgængelige i alle dine PowerShell sessions, kan du importere dem i din PowerShell profile:

```powershell
# Åbn din profile
notepad $PROFILE

# Tilføj disse linjer
Import-Module "E:\MchWork-1\pwshProfile\Andet\EnhancedLogger.psm1"
Import-Module "E:\MchWork-1\pwshProfile\Andet\Send-OutlookMail.psm1"
```

## Tips

Disse moduler bruges også af andre scripts i dette repo - især MonthlyTasks bruger EnhancedLogger flittigt!
