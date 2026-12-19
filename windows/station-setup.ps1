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

# 1. Computer name, from the serial number and stations.csv
$serial = (Get-CimInstance Win32_BIOS).SerialNumber.Trim()
$name = $null
if ($Config.forced_name) { $name = $Config.forced_name }
else {
    $row = Get-Content (Join-Path $Folder 'stations.csv') -Encoding UTF8 |
        Where-Object { $_ -and -not $_.StartsWith('#') } | ConvertFrom-Csv -Delimiter ';' |
        Where-Object { $_.serial_number -eq $serial } | Select-Object -First 1
    if ($row) { $name = $row.name }
}
$known = [bool]$name
if (-not $name) {
    $tail = ($serial -replace '[^A-Za-z0-9]', '')
    $name = 'PC-' + $tail.Substring([Math]::Max(0, $tail.Length - 8))
}
$State['serial_number'] = $serial
$State['target_name'] = $name
if ($env:COMPUTERNAME -ne $name) {
    Rename-Computer -NewName $name -Force -ErrorAction SilentlyContinue
    $Reboot = $true
    Set-Step 'name' $known "renamed to $name (reboot needed)"
} else {
    Set-Step 'name' $known $(if ($known) { $name } else { "$name is not in stations.csv: unknown role" })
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
        'MicrosoftCorporationII.MicrosoftFamily','Microsoft.MicrosoftStickyNotes','Microsoft.WindowsSoundRecorder'
    Get-AppxProvisionedPackage -Online | Where-Object { $unwanted -contains $_.DisplayName } |
        ForEach-Object { Remove-AppxProvisionedPackage -Online -PackageName $_.PackageName -ErrorAction SilentlyContinue | Out-Null }
    Get-AppxPackage -AllUsers | Where-Object { $unwanted -contains $_.Name } |
        Remove-AppxPackage -AllUsers -ErrorAction SilentlyContinue
    New-Item $marker -ItemType File -Force | Out-Null
}
Set-Step 'apps_removed' $true ''

# 3. Power: no sleep on AC, closing the lid does nothing (head judge laptop driving an HDMI screen)
powercfg /change standby-timeout-ac 0 | Out-Null
powercfg /change monitor-timeout-ac 0 | Out-Null
powercfg /change hibernate-timeout-ac 0 | Out-Null
powercfg /setacvalueindex SCHEME_CURRENT SUB_BUTTONS LIDACTION 0 | Out-Null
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

# 4. Wi-Fi networks (if configured), before waiting for Internet: most stations are set up
#    without a cable. Several networks can be listed (venue, office, a phone hotspot used for setup).
foreach ($net in @($Config.wifi)) {
    if (-not $net.ssid) { continue }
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
    Set-Step "wifi" ($LASTEXITCODE -eq 0) "$($net.ssid) $out"
    netsh wlan connect name="$($net.ssid)" 2>&1 | Out-Null
}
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

# Some PCs leave the factory with a wrong clock (seen: 2024 on a PC set up in 2026): downloads
# then fail on "certificate not yet valid". Force a time sync as soon as Internet is there.
if ($online) {
    Start-Service w32time -ErrorAction SilentlyContinue
    w32tm /resync /force | Out-Null
}

# 6. Google Chrome (enterprise build, for all users)
if (-not (Test-Installed 'Google Chrome*') -and $online) {
    try {
        $msi = Join-Path $env:TEMP 'chrome.msi'
        Get-File 'https://dl.google.com/dl/chrome/install/googlechromestandaloneenterprise64.msi' $msi
        Start-Process msiexec.exe -ArgumentList "/i `"$msi`" /qn /norestart" -Wait
    } catch { Write-Log "Chrome: $_" }
}
Set-Step 'chrome' (Test-Installed 'Google Chrome*') ''

# 7. Chrome policies. The browser keeps its session: by default a station is signed in to
#    Smoothcomp with a generic account, so the session must survive a reboot.
#    Start page: the current competition (event.json, pushed before each event) or the default page.
$startUrl = $Config.default_start_url
$eventFile = Join-Path $Folder 'event.json'
if (Test-Path $eventFile) {
    $evt = Get-Content $eventFile -Raw -Encoding UTF8 | ConvertFrom-Json
    if ($evt.start_url) { $startUrl = $evt.start_url }
}
$pol = 'HKLM:\SOFTWARE\Policies\Google\Chrome'
Remove-Item -Path "$pol\RestoreOnStartupURLs" -Recurse -Force -ErrorAction SilentlyContinue
New-Item -Path "$pol\RestoreOnStartupURLs" -Force | Out-Null
$policies = @{
    PasswordManagerEnabled = 0; TranslateEnabled = 0; BrowserSignin = 0; SyncDisabled = 1
    PromotionsEnabled = 0; DefaultBrowserSettingEnabled = 0; MetricsReportingEnabled = 0
    RestoreOnStartup = 4; AutofillAddressEnabled = 0; AutofillCreditCardEnabled = 0
}
$policies += @{
    # A preset search engine skips the "choose your search engine" screen.
    DefaultSearchProviderEnabled = 1; PrivacySandboxPromptEnabled = 0
    ShowHomeButton = 1; HomepageIsNewTabPage = 0; BookmarkBarEnabled = 1
}
foreach ($k in $policies.Keys) { Set-ItemProperty -Path $pol -Name $k -Value $policies[$k] -Type DWord }
$strings = @{
    DefaultSearchProviderName = 'Google'
    DefaultSearchProviderSearchURL = 'https://www.google.com/search?q={searchTerms}'
    HomepageLocation = $startUrl
    # Bookmarks bar: Smoothcomp, and the current competition page when one is set.
    ManagedBookmarks = (@(@{ toplevel_name = 'Smoothcomp' }; @{ name = 'Smoothcomp'; url = $Config.default_start_url }) +
        @(if ($startUrl -ne $Config.default_start_url) { @{ name = $(if ($evt.name) { $evt.name } else { 'Competition' }); url = $startUrl } }) |
        ConvertTo-Json -Compress)
}
foreach ($k in $strings.Keys) { Set-ItemProperty -Path $pol -Name $k -Value $strings[$k] -Type String }

# Chrome ignores the start page, home page and search engine policies on a PC that is not joined to a
# domain or enrolled in Chrome Browser Cloud Management: the same settings also go in
# initial_preferences, read when an account opens Chrome for the first time.
$chromeDir = "${env:ProgramFiles}\Google\Chrome\Application"
if (Test-Path $chromeDir) {
    $prefs = [ordered]@{
        homepage = $startUrl; homepage_is_newtabpage = $false
        browser = @{ show_home_button = $true }
        bookmark_bar = @{ show_on_all_tabs = $true }
        session = @{ restore_on_startup = 4; startup_urls = @($startUrl) }
        first_run_tabs = @($startUrl)
        sync_promo = @{ show_on_first_run_allowed = $false }
        distribution = @{
            skip_first_run_ui = $true; suppress_first_run_bubble = $true; suppress_first_run_default_browser_prompt = $true
            import_bookmarks = $false; import_history = $false; import_search_engine = $false; make_chrome_default = $false
        }
    }
    [IO.File]::WriteAllText((Join-Path $chromeDir 'initial_preferences'), ($prefs | ConvertTo-Json -Depth 5), (New-Object Text.UTF8Encoding($false)))
    # The desktop shortcut opens the start page whatever Chrome remembers.
    $lnk = Join-Path $env:PUBLIC 'Desktop\Google Chrome.lnk'
    if (Test-Path $lnk) {
        $sc = (New-Object -ComObject WScript.Shell).CreateShortcut($lnk)
        $sc.Arguments = $startUrl; $sc.Save()
    }
}

# No Edge icon on the desktop, now or after an Edge update ({56EB18F8...} is Edge's stable channel).
Remove-Item (Join-Path $env:PUBLIC 'Desktop\Microsoft Edge.lnk') -Force -ErrorAction SilentlyContinue
$edgeUpdate = 'HKLM:\SOFTWARE\Policies\Microsoft\EdgeUpdate'
Ensure-Key $edgeUpdate
Set-ItemProperty $edgeUpdate -Name CreateDesktopShortcutDefault -Value 0 -Type DWord
Set-ItemProperty $edgeUpdate -Name 'CreateDesktopShortcut{56EB18F8-B008-4CBD-B6D2-8C97FE7E9062}' -Value 0 -Type DWord

# Chrome as the default browser, for every account (applied at sign-in).
$assoc = Join-Path $Folder 'default-apps.xml'
@'
<?xml version="1.0" encoding="UTF-8"?>
<DefaultAssociations>
  <Association Identifier=".htm" ProgId="ChromeHTML" ApplicationName="Google Chrome" />
  <Association Identifier=".html" ProgId="ChromeHTML" ApplicationName="Google Chrome" />
  <Association Identifier=".pdf" ProgId="ChromeHTML" ApplicationName="Google Chrome" />
  <Association Identifier="http" ProgId="ChromeHTML" ApplicationName="Google Chrome" />
  <Association Identifier="https" ProgId="ChromeHTML" ApplicationName="Google Chrome" />
</DefaultAssociations>
'@ | Set-Content -Path $assoc -Encoding UTF8
Ensure-Key 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\System'
Set-ItemProperty 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\System' -Name DefaultAssociationsConfiguration -Value $assoc -Type String

# Taskbar: no widgets, no Copilot, no Store pin (the station account's pins are cleared at sign-in).
foreach ($p in @(
    @('HKLM:\SOFTWARE\Policies\Microsoft\Dsh', 'AllowNewsAndInterests', 0),
    @('HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsCopilot', 'TurnOffWindowsCopilot', 1),
    @('HKLM:\SOFTWARE\Policies\Microsoft\Windows\Explorer', 'NoPinningStoreToTaskbar', 1),
    @('HKLM:\SOFTWARE\Policies\Microsoft\Windows\Windows Chat', 'ChatIcon', 3))) {
    Ensure-Key $p[0]
    Set-ItemProperty $p[0] -Name $p[1] -Value $p[2] -Type DWord
}
Remove-ItemProperty -Path $pol -Name ForceEphemeralProfiles -ErrorAction SilentlyContinue
Set-ItemProperty -Path "$pol\RestoreOnStartupURLs" -Name '1' -Value $startUrl -Type String
Set-Step 'chrome_policies' $true $startUrl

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
