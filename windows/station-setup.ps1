# Scoring station setup — runs at EVERY boot as SYSTEM, from the scheduled task
# "Scoring station setup". Each step checks first whether it is already done:
# re-running the script (or rebooting the PC) only does what is missing.
# Output: <data folder>\state.json (read by the end-of-setup screen) and log.txt.

$ErrorActionPreference = 'Continue'
$Folder = Split-Path -Parent $MyInvocation.MyCommand.Path
$Log = Join-Path $Folder 'log.txt'
$Config = Get-Content (Join-Path $Folder 'config.json') -Raw -Encoding UTF8 | ConvertFrom-Json
$State = [ordered]@{}
$Reboot = $false

# New-Item -Force on an existing registry key wipes it: only create keys that are missing.
function Ensure-Key([string]$key) { if (-not (Test-Path $key)) { New-Item $key -Force | Out-Null } }
function Write-Log([string]$text) {
    Add-Content -Path $Log -Value "$(Get-Date -Format s)  $text" -Encoding UTF8
}
function Set-Step([string]$step, [bool]$ok, [string]$detail) {
    $State[$step] = [ordered]@{ ok = $ok; detail = $detail }
    Write-Log ("{0}: {1} {2}" -f $step, $(if ($ok) { 'OK' } else { 'FAILED' }), $detail)
}
function Get-File([string]$url, [string]$path) {
    $ProgressPreference = 'SilentlyContinue'
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    Invoke-WebRequest -Uri $url -OutFile $path -UseBasicParsing -TimeoutSec 600
}
function Test-Installed([string]$pattern) {
    $keys = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*',
            'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*'
    [bool](Get-ItemProperty $keys -ErrorAction SilentlyContinue | Where-Object { $_.DisplayName -like $pattern })
}

Write-Log '----- Station setup started -----'
# The session screen waits for a fresh summary: remove the previous one while this run works.
Remove-Item (Join-Path $Folder 'state.json') -Force -ErrorAction SilentlyContinue
Remove-Item (Join-Path $Folder 'rebooting.flag') -Force -ErrorAction SilentlyContinue

# 0. Wait for the end of the Windows welcome screens (OOBE): never reboot during setup.
for ($i = 0; $i -lt 180; $i++) {
    $image = (Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Setup\State' -ErrorAction SilentlyContinue).ImageState
    if ($image -eq 'IMAGE_STATE_COMPLETE') { break }
    Start-Sleep -Seconds 10
}

# 1. Computer name = role. In order: the role picked on screen (role-request.txt, written by the
#    station account from the role chooser), the forced name (tests), the serial number in
#    stations.csv, then the current name if it already is a role. Otherwise the name is left as is
#    and the session shows the role chooser.
$serial = (Get-CimInstance Win32_BIOS).SerialNumber.Trim()
$roleNames = @(Get-Content (Join-Path $Folder 'roles.csv') -Encoding UTF8 | ConvertFrom-Csv -Delimiter ';' | ForEach-Object { $_.name })
$requestFile = Join-Path $Folder 'role-request.txt'
$requested = if (Test-Path $requestFile) { (Get-Content $requestFile -Raw -ErrorAction SilentlyContinue) } else { '' }
$requested = "$requested".Trim()
$name = $null
if ($requested -and $roleNames -contains $requested) { $name = $requested; Write-Log "Role picked on screen: $name" }
elseif ($Config.forced_name) { $name = $Config.forced_name }
else {
    $row = Get-Content (Join-Path $Folder 'stations.csv') -Encoding UTF8 |
        Where-Object { $_ -and -not $_.StartsWith('#') } | ConvertFrom-Csv -Delimiter ';' |
        Where-Object { $_.serial_number -eq $serial } | Select-Object -First 1
    if ($row) { $name = $row.name }
    elseif ($roleNames -contains $env:COMPUTERNAME) { $name = $env:COMPUTERNAME }
}
if ($requested) { Set-Content -Path $requestFile -Value '' -Encoding ASCII }   # request handled
$known = [bool]$name
if (-not $name) { $name = $env:COMPUTERNAME }
$State['serial_number'] = $serial
$State['target_name'] = $name
if ($env:COMPUTERNAME -ne $name) {
    Rename-Computer -NewName $name -Force -ErrorAction SilentlyContinue
    $Reboot = $true
    Set-Step 'name' $known "renamed to $name (reboot needed)"
} else {
    Set-Step 'name' $known $(if ($known) { $name } else { "serial number $serial is not in stations.csv: pick the role on screen" })
}

# 2. Preinstalled apps that a scoring station does not need (once, before any user signs in).
#    Quick Assist is kept on purpose: it is the remote-help fallback.
$marker = Join-Path $Folder 'apps-removed.ok'
if (-not (Test-Path $marker)) {
    $unwanted = 'Microsoft.BingNews','Microsoft.BingWeather','Microsoft.BingSearch','Microsoft.GetHelp',
        'Microsoft.Getstarted','Microsoft.MicrosoftOfficeHub','Microsoft.MicrosoftSolitaireCollection',
        'Microsoft.People','Microsoft.PowerAutomateDesktop','Microsoft.Todos','Microsoft.WindowsFeedbackHub',
        'Microsoft.WindowsMaps','Microsoft.ZuneMusic','Microsoft.ZuneVideo','Clipchamp.Clipchamp',
        'MSTeams','MicrosoftTeams','Microsoft.OutlookForWindows','Microsoft.549981C3F5F10','Microsoft.Copilot',
        'Microsoft.YourPhone','Microsoft.Windows.DevHome','Microsoft.GamingApp','Microsoft.XboxGamingOverlay',
        'Microsoft.Xbox.TCUI','Microsoft.XboxIdentityProvider','Microsoft.XboxSpeechToTextOverlay',
        'MicrosoftCorporationII.MicrosoftFamily','Microsoft.MicrosoftStickyNotes','Microsoft.WindowsSoundRecorder',
        'Microsoft.WindowsAlarms','Microsoft.WindowsCamera','microsoft.windowscommunicationsapps','Microsoft.MicrosoftJournal',
        'Microsoft.MixedReality.Portal','Microsoft.SkypeApp','Microsoft.Office.OneNote','Microsoft.Wallet',
        'Microsoft.XboxGameOverlay','Microsoft.Edge.GameAssist','Microsoft.StartExperiencesApp','MicrosoftWindows.CrossDevice',
        'Microsoft.MicrosoftPCManager','Microsoft.BingTranslator','Microsoft.WindowsMaps','Microsoft.Windows.Ai.Copilot.Provider'
    # Kept on purpose: Quick Assist (remote help), Notepad, Calculator, Paint, Photos, Snipping Tool, Store.
    Get-AppxProvisionedPackage -Online | Where-Object { $unwanted -contains $_.DisplayName } |
        ForEach-Object { Remove-AppxProvisionedPackage -Online -PackageName $_.PackageName -ErrorAction SilentlyContinue | Out-Null }
    Get-AppxPackage -AllUsers | Where-Object { $unwanted -contains $_.Name } |
        Remove-AppxPackage -AllUsers -ErrorAction SilentlyContinue
    New-Item $marker -ItemType File -Force | Out-Null
}
Set-Step 'apps_removed' $true ''

# OneDrive: not used on a scoring station (and nags "not set up"). Uninstalled for the machine,
# blocked by policy, and kept from installing itself for new accounts. Each account's own copy is
# removed by session-start.ps1.
Get-Process OneDrive -ErrorAction SilentlyContinue | Stop-Process -Force
foreach ($setup in @("$env:SystemRoot\System32\OneDriveSetup.exe", "$env:SystemRoot\SysWOW64\OneDriveSetup.exe") +
        @(Get-ChildItem "${env:ProgramFiles}\Microsoft OneDrive\*\OneDriveSetup.exe", "${env:ProgramFiles(x86)}\Microsoft OneDrive\*\OneDriveSetup.exe" -ErrorAction SilentlyContinue | ForEach-Object FullName)) {
    if (Test-Path $setup) { Start-Process $setup -ArgumentList '/uninstall', '/allusers' -Wait -ErrorAction SilentlyContinue }
}
Ensure-Key 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\OneDrive'
Set-ItemProperty 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\OneDrive' -Name DisableFileSyncNGSC -Value 1 -Type DWord
reg.exe load 'HKU\ScoringDefault' "$env:SystemDrive\Users\Default\NTUSER.DAT" 2>&1 | Out-Null
reg.exe delete 'HKU\ScoringDefault\Software\Microsoft\Windows\CurrentVersion\Run' /v OneDriveSetup /f 2>&1 | Out-Null
[gc]::Collect()
reg.exe unload 'HKU\ScoringDefault' 2>&1 | Out-Null
# No Microsoft "suggestions": consumer apps installed by themselves, tips, Start recommendations.
Ensure-Key 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\CloudContent'
foreach ($v in 'DisableWindowsConsumerFeatures', 'DisableSoftLanding', 'DisableCloudOptimizedContent', 'DisableConsumerAccountStateContent') {
    Set-ItemProperty 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\CloudContent' -Name $v -Value 1 -Type DWord
}
Ensure-Key 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\Explorer'
Set-ItemProperty 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\Explorer' -Name HideRecommendedSection -Value 1 -Type DWord

# 3. Power: no sleep on AC. Closing the lid puts the PC to sleep (head judges need both screens);
# display stations change it themselves (role-agent.ps1): nothing while a TV is plugged in, shut
# down otherwise.
powercfg /change standby-timeout-ac 0 | Out-Null
powercfg /change monitor-timeout-ac 0 | Out-Null
powercfg /change hibernate-timeout-ac 0 | Out-Null
powercfg /setacvalueindex SCHEME_CURRENT SUB_BUTTONS LIDACTION 1 | Out-Null
powercfg /setactive SCHEME_CURRENT | Out-Null
Set-Step 'power' $true ''

# 3b. Windows Update: never at the wrong moment. Updates themselves are pushed by Action1, at
#     maintenance time; Windows must not restart or nag during a competition.
$wu = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate'
Ensure-Key $wu; Ensure-Key "$wu\AU"
Set-ItemProperty "$wu\AU" -Name NoAutoRebootWithLoggedOnUsers -Value 1 -Type DWord
foreach ($v in @(
    @('SetActiveHours', 1), @('ActiveHoursStart', 7), @('ActiveHoursEnd', 23),
    # No update notifications on the judges' screen (2 = none, restart warnings included)
    @('SetUpdateNotificationLevel', 1), @('UpdateNotificationLevel', 2),
    # Yearly feature updates 6 months late, monthly fixes 7 days late (Pro: ignored by Home)
    @('DeferFeatureUpdates', 1), @('DeferFeatureUpdatesPeriodInDays', 180),
    @('DeferQualityUpdates', 1), @('DeferQualityUpdatesPeriodInDays', 7))) {
    Set-ItemProperty $wu -Name $v[0] -Value $v[1] -Type DWord
}
# Active hours outside policies too: Windows Home reads these.
$ux = 'HKLM:\SOFTWARE\Microsoft\WindowsUpdate\UX\Settings'
Ensure-Key $ux
Set-ItemProperty $ux -Name ActiveHoursStart -Value 7 -Type DWord
Set-ItemProperty $ux -Name ActiveHoursEnd -Value 23 -Type DWord
Set-ItemProperty $ux -Name SmartActiveHoursState -Value 0 -Type DWord
Set-Step 'updates' $true ''

# 4. Wi-Fi networks, before waiting for Internet: most stations are set up without a cable.
#    Each role has its own networks (roles.csv, column wifi: SSIDs separated by commas, * for all):
#    at a competition, Sanda, each Taolu area and the displays are on different Wi-Fi networks.
#    A network that no role names (the setup hotspot, the office) goes on every station.
#    Networks of other roles are removed, so a station moved to another role follows.
$roles = @(Get-Content (Join-Path $Folder 'roles.csv') -Encoding UTF8 | ConvertFrom-Csv -Delimiter ';')
$split = { param($v) @("$v" -split ',' | ForEach-Object { $_.Trim() } | Where-Object { $_ }) }
$named = @($roles | ForEach-Object { & $split $_.wifi } | Where-Object { $_ -ne '*' })
$myRole = $roles | Where-Object { $_.name -eq $name } | Select-Object -First 1
$mine = if ($myRole) { & $split $myRole.wifi } else { @() }
$wanted = @(); $unwanted = @()
foreach ($net in @($Config.wifi)) {
    if (-not $net.ssid) { continue }
    if ($mine -contains '*' -or $mine -contains $net.ssid) { $wanted = @($net) + $wanted }   # role networks first
    elseif ($named -notcontains $net.ssid) { $wanted += $net }                               # common networks
    else { $unwanted += $net }
}
foreach ($net in $unwanted) { netsh wlan delete profile name="$($net.ssid)" 2>&1 | Out-Null }
$wifiOk = $true; $wifiDetail = @()
foreach ($net in $wanted) {
    $ssid = [Security.SecurityElement]::Escape($net.ssid)
    $key = [Security.SecurityElement]::Escape($net.key)
    $wlan = @"
<?xml version="1.0"?>
<WLANProfile xmlns="http://www.microsoft.com/networking/WLAN/profile/v1">
  <name>$ssid</name>
  <SSIDConfig><SSID><name>$ssid</name></SSID></SSIDConfig>
  <connectionType>ESS</connectionType><connectionMode>auto</connectionMode>
  <MSM><security>
    <authEncryption><authentication>WPA2PSK</authentication><encryption>AES</encryption><useOneX>false</useOneX></authEncryption>
    <sharedKey><keyType>passPhrase</keyType><protected>false</protected><keyMaterial>$key</keyMaterial></sharedKey>
  </security></MSM>
</WLANProfile>
"@
    $tmp = Join-Path $Folder 'wifi.xml'
    Set-Content -Path $tmp -Value $wlan -Encoding UTF8
    $out = netsh wlan add profile filename="$tmp" user=all 2>&1
    Remove-Item $tmp -Force
    if ($LASTEXITCODE -ne 0) { $wifiOk = $false; $wifiDetail += "$($net.ssid): $out" } else { $wifiDetail += $net.ssid }
}
# Connect now to the first wanted network in range (role networks come first).
$visible = (netsh wlan show networks 2>&1) -join "`n"
$target = $wanted | Where-Object { $visible -match [regex]::Escape(": $($_.ssid)") } | Select-Object -First 1
if ($target) { netsh wlan connect name="$($target.ssid)" 2>&1 | Out-Null }
if ($wanted.Count) { Set-Step 'wifi' $wifiOk ($wifiDetail -join ', ') }
$wifiAdapter = [bool](Get-NetAdapter -ErrorAction SilentlyContinue | Where-Object { $_.PhysicalMediaType -match '802.11' })
$State['wifi_adapter'] = $wifiAdapter

# 5. Network: wait for Internet access.
#    First run with nobody signed in (automatic sign-in not set yet): 1 minute only, so the PC reboots into the station
#    session quickly. Later runs: up to 30 minutes, while someone picks a Wi-Fi network from the
#    session screen (session-start.ps1 offers the Windows network list).
$wlState = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Winlogon'
$firstRun = ($wlState.AutoAdminLogon -ne '1' -and -not (Get-Process explorer -ErrorAction SilentlyContinue))
$tries = if ($firstRun) { 6 } else { 180 }
$online = $false
for ($i = 0; $i -lt $tries; $i++) {
    if (Test-NetConnection -ComputerName 'www.google.com' -Port 443 -InformationLevel Quiet -WarningAction SilentlyContinue) { $online = $true; break }
    Start-Sleep -Seconds 10
}
Set-Step 'internet' $online $(if ($online) { '' } elseif (-not $wifiAdapter) { 'no Internet access, and no working Wi-Fi card (driver missing?): use a network cable or a USB-Ethernet adapter' } else { 'no Internet access' })

# 5b. Station scripts: the latest published release, so installed PCs get fixes without being
#     reinstalled and the answer file only changes with its secrets. Only a release published on
#     the project's GitHub page counts (not every change), only the known script files are taken,
#     and each must match the SHA-256 listed in the release manifest. Applies at the next restart.
$updatable = 'station-setup.ps1', 'session-start.ps1', 'set-event.ps1', 'role-agent.ps1', 'strings.json'
$versionFile = Join-Path $Folder 'version.txt'
$current = if (Test-Path $versionFile) { (Get-Content $versionFile -Raw).Trim() } else { '' }
if ($online -and $Config.update_url) {
    try {
        $staging = Join-Path $env:TEMP 'station-update'
        Remove-Item $staging -Recurse -Force -ErrorAction SilentlyContinue
        New-Item -ItemType Directory -Path $staging -Force | Out-Null
        Get-File ($Config.update_url + 'release.json') (Join-Path $staging 'release.json')
        $release = Get-Content (Join-Path $staging 'release.json') -Raw -Encoding UTF8 | ConvertFrom-Json
        # A new version, or a script file missing (added by a later version than this PC's setup).
        $missing = @($updatable | Where-Object { -not (Test-Path (Join-Path $Folder $_)) })
        if ($release.version -and ($release.version -ne $current -or $missing.Count)) {
            foreach ($f in $updatable) {
                $expected = $release.files.$f
                if (-not $expected) { throw "release $($release.version) lacks $f" }
                Get-File ($Config.update_url + $f) (Join-Path $staging $f)
                $hash = (Get-FileHash (Join-Path $staging $f) -Algorithm SHA256).Hash
                if ($hash -ne $expected) { throw "$f does not match the release manifest" }
            }
            # Windows PowerShell 5.1 reads a script without byte order mark as ANSI: rewrite in UTF-8 with BOM.
            $utf8Bom = New-Object System.Text.UTF8Encoding($true)
            foreach ($f in $updatable) {
                $text = [Text.Encoding]::UTF8.GetString([IO.File]::ReadAllBytes((Join-Path $staging $f))).TrimStart([char]0xFEFF)
                [IO.File]::WriteAllText((Join-Path $Folder $f), $text, $utf8Bom)
            }
            Set-Content -Path $versionFile -Value $release.version -Encoding ASCII
            Write-Log "Station scripts updated: $current -> $($release.version) (active at the next restart)"
            $current = $release.version
        }
        Remove-Item $staging -Recurse -Force -ErrorAction SilentlyContinue
    } catch { Write-Log "Station scripts update skipped: $_" }
}
$State['scripts_version'] = $current

# Some PCs leave the factory with a wrong clock (seen: 2024 on a PC set up in 2026): downloads
# then fail on "certificate not yet valid". Force a time sync as soon as Internet is there.
if ($online) {
    Start-Service w32time -ErrorAction SilentlyContinue
    w32tm /resync /force | Out-Null
}

# 6. Browser: Firefox ESR, enterprise MSI. Firefox applies its policies (policies.json) on any PC,
#    unlike Chrome, which ignores start page and search engine policies outside a managed domain.
$firefox = "${env:ProgramFiles}\Mozilla Firefox\firefox.exe"
if (-not (Test-Path $firefox) -and $online) {
    try {
        $lang = if ($Config.language -eq 'fr') { 'fr' } else { 'en-US' }
        $msi = Join-Path $env:TEMP 'firefox.msi'
        Get-File "https://download.mozilla.org/?product=firefox-esr-msi-latest-ssl&os=win64&lang=$lang" $msi
        $p = Start-Process msiexec.exe -ArgumentList "/i `"$msi`" /qn /norestart DESKTOP_SHORTCUT=true TASKBAR_SHORTCUT=false" -Wait -PassThru
        Write-Log "Firefox install: msiexec exit code $($p.ExitCode)"
        Remove-Item $msi -Force -ErrorAction SilentlyContinue
    } catch { Write-Log "Firefox: $_" }
}
Set-Step 'browser' (Test-Path $firefox) ''

# 7. Browser settings. Sessions are kept: by default a station is signed in to Smoothcomp with a
#    generic account. Start page: the current competition (event.json, pushed before each event by
#    set-event.ps1) or the default page. Rewritten at every run, so a new event applies at once.
$startUrl = $Config.default_start_url
$evt = $null
$eventFile = Join-Path $Folder 'event.json'
if (Test-Path $eventFile) {
    $evt = Get-Content $eventFile -Raw -Encoding UTF8 | ConvertFrom-Json
    if ($evt.start_url) { $startUrl = $evt.start_url }
}
$bookmarks = @(@{ toplevel_name = 'Smoothcomp' }, @{ name = 'Smoothcomp'; url = $Config.default_start_url })
if ($startUrl -ne $Config.default_start_url) {
    $bookmarks += @{ name = $(if ($evt.name) { $evt.name } else { 'Competition' }); url = $startUrl }
}
$policies = @{ policies = [ordered]@{
    Homepage = @{ URL = $startUrl; StartPage = 'homepage' }
    SearchEngines = @{ Default = 'Google' }
    DisplayBookmarksToolbar = 'always'; ManagedBookmarks = $bookmarks; NoDefaultBookmarks = $true
    DisableTelemetry = $true; DisableFirefoxStudies = $true; DisablePocket = $true
    DisableFirefoxAccounts = $true; DisableProfileImport = $true; DontCheckDefaultBrowser = $true
    OverrideFirstRunPage = ''; OverridePostUpdatePage = ''
    # No terms-of-use notice at first start, no offer to translate pages.
    SkipTermsOfUse = $true; TranslateEnabled = $false
    Preferences = @{
        'browser.translations.enable' = @{ Value = $false; Status = 'locked' }
        # Display stations restart Firefox on a new session of the day: no "restore session" page.
        'browser.sessionstore.resume_from_crash' = @{ Value = $false; Status = 'locked' }
        # Nor the "restore previous tabs?" bar shown after Firefox was closed.
        'browser.startup.couldRestoreSession.count' = @{ Value = -1; Status = 'locked' }
        # Lets role-agent.ps1 hide Smoothcomp's cookie banner on display stations (userContent.css).
        'toolkit.legacyUserProfileCustomizations.stylesheets' = @{ Value = $true; Status = 'locked' }
    }
    OfferToSaveLogins = $false; PasswordManagerEnabled = $false
    AutofillAddressEnabled = $false; AutofillCreditCardEnabled = $false
    FirefoxHome = @{ SponsoredTopSites = $false; SponsoredPocket = $false; Pocket = $false }
    FirefoxSuggest = @{ SponsoredSuggestions = $false; ImproveSuggest = $false; WebSuggestions = $false }
    UserMessaging = @{ ExtensionRecommendations = $false; FeatureRecommendations = $false; UrlbarInterventions = $false
                       SkipOnboarding = $true; MoreFromMozilla = $false; Locked = $true }
} }
$distribution = "${env:ProgramFiles}\Mozilla Firefox\distribution"
if (Test-Path (Split-Path $distribution)) {
    New-Item -ItemType Directory -Path $distribution -Force | Out-Null
    [IO.File]::WriteAllText((Join-Path $distribution 'policies.json'), ($policies | ConvertTo-Json -Depth 6), (New-Object Text.UTF8Encoding($false)))
}

# Firefox as the default browser, for every account (applied at sign-in). The ProgId suffix is
# the hash of the default install folder, C:\Program Files\Mozilla Firefox.
$assoc = Join-Path $Folder 'default-apps.xml'
@'
<?xml version="1.0" encoding="UTF-8"?>
<DefaultAssociations>
  <Association Identifier=".htm" ProgId="FirefoxHTML-308046B0AF4A39CB" ApplicationName="Firefox" />
  <Association Identifier=".html" ProgId="FirefoxHTML-308046B0AF4A39CB" ApplicationName="Firefox" />
  <Association Identifier=".pdf" ProgId="FirefoxPDF-308046B0AF4A39CB" ApplicationName="Firefox" />
  <Association Identifier="http" ProgId="FirefoxURL-308046B0AF4A39CB" ApplicationName="Firefox" />
  <Association Identifier="https" ProgId="FirefoxURL-308046B0AF4A39CB" ApplicationName="Firefox" />
</DefaultAssociations>
'@ | Set-Content -Path $assoc -Encoding UTF8
Ensure-Key 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\System'
Set-ItemProperty 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\System' -Name DefaultAssociationsConfiguration -Value $assoc -Type String
Set-Step 'browser_settings' $true $startUrl

# Edge: uninstalled. Edge's setup only allows it on PCs of the European Economic Area, and an
# unattended install leaves the device region unset (United States): set it to France (GeoID 84),
# and add the empty legacy Edge file that setup.exe expects before it agrees to uninstall.
# WebView2, which Windows and some apps use to show web pages, is a separate component and stays.
Set-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Control Panel\DeviceRegion' -Name DeviceRegion -Value 84 -Type DWord -ErrorAction SilentlyContinue
$edgeSetup = Get-ChildItem "${env:ProgramFiles(x86)}\Microsoft\Edge\Application\*\Installer\setup.exe" -ErrorAction SilentlyContinue |
    Select-Object -First 1
if ($edgeSetup) {
    $legacy = "$env:SystemRoot\SystemApps\Microsoft.MicrosoftEdge_8wekyb3d8bbwe"
    New-Item -ItemType Directory -Path $legacy -Force | Out-Null
    if (-not (Test-Path "$legacy\MicrosoftEdge.exe")) { New-Item -ItemType File -Path "$legacy\MicrosoftEdge.exe" | Out-Null }
    # Since Windows 11 24H2, setup.exe also refuses (exit code 532, "Stable is not uninstallable for
    # process") unless its parent process is one of Windows' own: SystemSettings.exe (Settings) or
    # dllhost.exe (Control Panel). It is started as a child of the dllhost.exe of the COM+ System
    # Application service, which runs as SYSTEM like this script.
    $state = 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\EdgeUpdate\ClientState\{56EB18F8-B008-4CBD-B6D2-8C97FE7E9062}'
    Remove-ItemProperty $state -Name experiment_control_labels -ErrorAction SilentlyContinue
    try {
        Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class ChildOf {
  [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
  struct STARTUPINFO {
    public int cb; public string lpReserved, lpDesktop, lpTitle;
    public int dwX, dwY, dwXSize, dwYSize, dwXCountChars, dwYCountChars, dwFillAttribute, dwFlags;
    public short wShowWindow, cbReserved2; public IntPtr lpReserved2, hStdInput, hStdOutput, hStdError;
  }
  [StructLayout(LayoutKind.Sequential)] struct STARTUPINFOEX { public STARTUPINFO StartupInfo; public IntPtr lpAttributeList; }
  [StructLayout(LayoutKind.Sequential)] struct PROCESS_INFORMATION { public IntPtr hProcess, hThread; public int dwProcessId, dwThreadId; }
  [DllImport("kernel32.dll", SetLastError = true)] static extern IntPtr OpenProcess(int access, bool inherit, int pid);
  [DllImport("kernel32.dll", SetLastError = true)] static extern bool InitializeProcThreadAttributeList(IntPtr list, int count, int flags, ref IntPtr size);
  [DllImport("kernel32.dll", SetLastError = true)] static extern bool UpdateProcThreadAttribute(IntPtr list, int flags, IntPtr attr, IntPtr value, IntPtr size, IntPtr prev, IntPtr retSize);
  [DllImport("kernel32.dll")] static extern void DeleteProcThreadAttributeList(IntPtr list);
  [DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
  static extern bool CreateProcess(string app, string cmd, IntPtr pa, IntPtr ta, bool inherit, int flags, IntPtr env, string dir, ref STARTUPINFOEX si, out PROCESS_INFORMATION pi);
  [DllImport("kernel32.dll")] static extern int WaitForSingleObject(IntPtr h, int ms);
  [DllImport("kernel32.dll")] static extern bool GetExitCodeProcess(IntPtr h, out int code);
  [DllImport("kernel32.dll")] static extern bool CloseHandle(IntPtr h);
  // Runs exe with the given parent process, waits for it, returns its exit code.
  public static int Run(string exe, string args, int parentPid) {
    IntPtr parent = OpenProcess(0x0080 /* PROCESS_CREATE_PROCESS */, false, parentPid);
    if (parent == IntPtr.Zero) throw new System.ComponentModel.Win32Exception();
    IntPtr size = IntPtr.Zero;
    InitializeProcThreadAttributeList(IntPtr.Zero, 1, 0, ref size);
    IntPtr list = Marshal.AllocHGlobal(size), value = Marshal.AllocHGlobal(IntPtr.Size);
    try {
      if (!InitializeProcThreadAttributeList(list, 1, 0, ref size)) throw new System.ComponentModel.Win32Exception();
      Marshal.WriteIntPtr(value, parent);
      if (!UpdateProcThreadAttribute(list, 0, (IntPtr)0x00020000 /* PARENT_PROCESS */, value, (IntPtr)IntPtr.Size, IntPtr.Zero, IntPtr.Zero))
        throw new System.ComponentModel.Win32Exception();
      var si = new STARTUPINFOEX(); si.StartupInfo.cb = Marshal.SizeOf(si); si.lpAttributeList = list;
      PROCESS_INFORMATION pi;
      if (!CreateProcess(exe, "\"" + exe + "\" " + args, IntPtr.Zero, IntPtr.Zero, false,
          0x00080000 /* EXTENDED_STARTUPINFO_PRESENT */ | 0x08000000 /* CREATE_NO_WINDOW */, IntPtr.Zero, null, ref si, out pi))
        throw new System.ComponentModel.Win32Exception();
      WaitForSingleObject(pi.hProcess, -1);
      int code; GetExitCodeProcess(pi.hProcess, out code);
      CloseHandle(pi.hThread); CloseHandle(pi.hProcess);
      return code;
    } finally {
      DeleteProcThreadAttributeList(list); Marshal.FreeHGlobal(list); Marshal.FreeHGlobal(value); CloseHandle(parent);
    }
  }
}
'@
        Start-Service COMSysApp
        $parentPid = (Get-CimInstance Win32_Service -Filter "Name = 'COMSysApp'").ProcessId
        $code = [ChildOf]::Run($edgeSetup.FullName,
            '--uninstall --msedge --channel=stable --system-level --force-uninstall --delete-profile --verbose-logging', $parentPid)
        Write-Log "Edge uninstall: exit code $code"
    } catch {
        Write-Log "Edge uninstall: $_"
    }
}
Remove-Item (Join-Path $env:PUBLIC 'Desktop\Microsoft Edge.lnk') -Force -ErrorAction SilentlyContinue
Remove-Item "$env:ProgramData\Microsoft\Windows\Start Menu\Programs\Microsoft Edge.lnk" -Force -ErrorAction SilentlyContinue
$edgeUpdate = 'HKLM:\SOFTWARE\Policies\Microsoft\EdgeUpdate'
Ensure-Key $edgeUpdate
Set-ItemProperty $edgeUpdate -Name CreateDesktopShortcutDefault -Value 0 -Type DWord
Set-ItemProperty $edgeUpdate -Name 'CreateDesktopShortcut{56EB18F8-B008-4CBD-B6D2-8C97FE7E9062}' -Value 0 -Type DWord
# Edge Update must not put Edge back.
Set-ItemProperty $edgeUpdate -Name 'Install{56EB18F8-B008-4CBD-B6D2-8C97FE7E9062}' -Value 0 -Type DWord

# Taskbar: no widgets, no Copilot, no Store pin (the station account's pins are cleared at sign-in).
foreach ($p in @(
    @('HKLM:\SOFTWARE\Policies\Microsoft\Dsh', 'AllowNewsAndInterests', 0),
    @('HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsCopilot', 'TurnOffWindowsCopilot', 1),
    @('HKLM:\SOFTWARE\Policies\Microsoft\Windows\Explorer', 'NoPinningStoreToTaskbar', 1),
    @('HKLM:\SOFTWARE\Policies\Microsoft\Windows\Windows Chat', 'ChatIcon', 3))) {
    Ensure-Key $p[0]
    Set-ItemProperty $p[0] -Name $p[1] -Value $p[2] -Type DWord
}

# 8. Action1 agent (organization-specific install link, from build.py)
if (Test-Installed 'Action1*') {
    Set-Step 'action1' $true ''
} elseif (-not $Config.action1_url) {
    Set-Step 'action1' $false 'Action1 link not configured (expected during the first tests)'
} elseif ($online) {
    try {
        $msi = Join-Path $env:TEMP 'action1_agent.msi'
        Get-File $Config.action1_url $msi
        # Unattended install: the token ties the agent to the organization (Action1 > Deploy agent).
        $msiArgs = "/i `"$msi`" /qn /norestart"
        if ($Config.action1_token) { $msiArgs += " INSTALLATION_TOKEN=$($Config.action1_token)" }
        $p = Start-Process msiexec.exe -ArgumentList $msiArgs -Wait -PassThru
        Write-Log "Action1 agent install: msiexec exit code $($p.ExitCode)"
        Remove-Item $msi -Force -ErrorAction SilentlyContinue
    } catch { Write-Log "Action1: $_" }
    Set-Step 'action1' (Test-Installed 'Action1*') ''
} else {
    Set-Step 'action1' $false 'no Internet access'
}

# 9. Automatic sign-in to the station account, and the session script
$wl = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Winlogon'
if ((Get-ItemProperty $wl).AutoAdminLogon -ne '1') { $Reboot = $true }
Set-ItemProperty $wl -Name AutoAdminLogon -Value '1' -Type String
Set-ItemProperty $wl -Name DefaultUserName -Value $Config.station_account -Type String
Set-ItemProperty $wl -Name DefaultDomainName -Value '.' -Type String
Set-ItemProperty $wl -Name DefaultPassword -Value '' -Type String
# The answer file signs in once (AutoLogonCount); remove the count to make it permanent.
Remove-ItemProperty $wl -Name AutoLogonCount -ErrorAction SilentlyContinue
Set-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Run' -Name 'ScoringStation' -Type String `
    -Value "conhost.exe --headless powershell.exe -NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$Folder\session-start.ps1`""
Set-Step 'auto_sign_in' $true ''

# 10. Summary for the end-of-setup screen
$failed = @($State.Keys | Where-Object { $State[$_] -is [System.Collections.IDictionary] -and -not $State[$_].ok })
# During the first tests, without an Action1 link, a missing agent does not block the green light.
if (-not $Config.action1_url) { $failed = @($failed | Where-Object { $_ -ne 'action1' }) }
$State['failed'] = $failed
$State['ready'] = ($failed.Count -eq 0)
$State['date'] = (Get-Date -Format s)
if ($Reboot) {
    # No summary yet: the setup goes on after the reboot. The orange screen announces the reboot.
    Write-Log 'Rebooting to apply the computer name and automatic sign-in'
    New-Item (Join-Path $Folder 'rebooting.flag') -ItemType File -Force | Out-Null
    shutdown.exe /r /t 30
} else {
    $State | ConvertTo-Json -Depth 4 | Set-Content -Path (Join-Path $Folder 'state.json') -Encoding UTF8
    Write-Log "Summary: ready = $($State['ready'])"
}
