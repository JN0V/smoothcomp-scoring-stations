# Run by Windows Setup (specialize pass, SYSTEM) from the answer file.
# Receives the answer file, writes the station files to the data folder and schedules
# station-setup.ps1 at every boot.
param([xml]$Answers)

# Errors here are silent (Windows Setup ignores the exit code): keep a transcript for diagnosis.
Start-Transcript -Path 'C:\Windows\Temp\scoring-station-extract.log' -Append | Out-Null
$ErrorActionPreference = 'Stop'

$files = $Answers.unattend.Extensions.File
# Each file is base64 of its UTF-8 bytes (Windows Setup would turn accents into "?").
function Get-FileText($f) { [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($f.InnerText.Trim())) }
$config = Get-FileText ($files | Where-Object { $_.GetAttribute('name') -eq 'config.json' }) | ConvertFrom-Json
# During the specialize pass, %ProgramData% may be undefined: Windows is always on C: at that point.
$programData = $env:ProgramData
if (-not $programData) { $programData = 'C:\ProgramData' }
$Folder = Join-Path $programData $config.data_folder
New-Item -ItemType Directory -Path $Folder -Force | Out-Null
# Device region France (GeoID 84) before the first sign-in: Edge's setup only agrees to uninstall
# on PCs of the European Economic Area, and may read the region set at the end of Windows Setup.
New-Item -Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Control Panel\DeviceRegion' -Force -ErrorAction SilentlyContinue | Out-Null
Set-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Control Panel\DeviceRegion' -Name DeviceRegion -Value 84 -Type DWord -ErrorAction SilentlyContinue

# SIDs rather than names: group names are localized ("Administrateurs" on French Windows).
#   S-1-5-18 SYSTEM, S-1-5-32-544 Administrators, S-1-5-32-545 Users
icacls $Folder /inheritance:r /grant:r '*S-1-5-18:(OI)(CI)F' '*S-1-5-32-544:(OI)(CI)F' '*S-1-5-32-545:(OI)(CI)RX' | Out-Null

$utf8Bom = New-Object System.Text.UTF8Encoding($true)
foreach ($f in $files) {
    $path = Join-Path $Folder $f.GetAttribute('name')
    if ($f.GetAttribute('binary') -eq '1') { [IO.File]::WriteAllBytes($path, [Convert]::FromBase64String($f.InnerText.Trim())) }
    else { [IO.File]::WriteAllText($path, (Get-FileText $f), $utf8Bom) }
}
# The station account may write one thing: the role picked on screen when the PC is not listed.
$request = Join-Path $Folder 'role-request.txt'
Set-Content -Path $request -Value '' -Encoding ASCII
icacls $request /grant '*S-1-5-32-545:M' | Out-Null
# config.json holds secrets (Action1 link, Wi-Fi key): SYSTEM and administrators only.
icacls (Join-Path $Folder 'config.json') /inheritance:r /grant:r '*S-1-5-18:F' '*S-1-5-32-544:F' | Out-Null

# Scheduled task: station-setup.ps1 at every boot, as SYSTEM. Safe to re-run: it only does what is missing.
$action = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument "-NoProfile -ExecutionPolicy Bypass -File `"$Folder\station-setup.ps1`""
$trigger = New-ScheduledTaskTrigger -AtStartup
$principal = New-ScheduledTaskPrincipal -UserId 'SYSTEM' -RunLevel Highest
$settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit (New-TimeSpan -Hours 2)
Register-ScheduledTask -TaskName 'Scoring station setup' -Action $action -Trigger $trigger -Principal $principal -Settings $settings -Force | Out-Null

# Session script registered now, so that the very first sign-in already shows the setup screen.
Set-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Run' -Name 'ScoringStation' -Type String `
    -Value "conhost.exe --headless powershell.exe -NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$Folder\session-start.ps1`""

Add-Content -Path (Join-Path $Folder 'log.txt') -Value "$(Get-Date -Format s)  Station files extracted" -Encoding UTF8
Stop-Transcript | Out-Null
