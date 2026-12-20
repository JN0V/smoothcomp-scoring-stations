# Runs at every sign-in (machine Run key). On the station account:
#   - wallpaper showing the station's role in large letters;
#   - Smoothcomp Scoreboard installed if missing (per-user install, no admin rights needed);
#   - end-of-setup screen: green "ready", orange "setting up" or red "call the technical lead";
#   - launches the role's tool (Scoreboard, or Firefox on the current competition page).
# Smoothcomp sessions are kept: stations are signed in with generic accounts by default.

Add-Type -AssemblyName System.Windows.Forms, System.Drawing
# Real screen pixels (no blurry scaling), and text sized from the screen height so it reads from afar.
Add-Type -Namespace ScoringStation -Name Dpi -MemberDefinition '[DllImport("user32.dll")] public static extern bool SetProcessDPIAware();'
[ScoringStation.Dpi]::SetProcessDPIAware() | Out-Null
$ScreenHeight = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds.Height
# New-Item -Force on an existing registry key wipes it: only create keys that are missing.
function Ensure-Key([string]$key) { if (-not (Test-Path $key)) { New-Item $key -Force | Out-Null } }
# Windows opens the Start menu by itself just after sign-in, above every window. For the first
# minute, a full-screen form takes the focus back, closing the Start menu with Escape if needed.
Add-Type -Namespace ScoringStation -Name Focus -MemberDefinition @'
[DllImport("user32.dll")] public static extern System.IntPtr GetForegroundWindow();
[DllImport("user32.dll")] public static extern bool SetForegroundWindow(System.IntPtr h);
[DllImport("user32.dll")] public static extern void keybd_event(byte vk, byte scan, int flags, int extra);
'@
$SignInTime = Get-Date
function Register-KeepFocus($form) {
    $t = New-Object System.Windows.Forms.Timer; $t.Interval = 1000
    $until = $SignInTime.AddSeconds(90)   # copied: a closure does not see script variables
    $t.Add_Tick({
        if ((Get-Date) -gt $until) { $t.Stop(); return }
        if (-not $form.Visible -or -not $form.TopMost) { return }   # TopMost off: Wi-Fi list open
        if ([ScoringStation.Focus]::GetForegroundWindow() -ne $form.Handle) {
            [ScoringStation.Focus]::keybd_event(0x1B, 0, 0, 0); [ScoringStation.Focus]::keybd_event(0x1B, 0, 2, 0)
            [ScoringStation.Focus]::SetForegroundWindow($form.Handle) | Out-Null
            $form.Activate()
        }
    }.GetNewClosure())
    $form.Add_Shown({ $t.Start() }.GetNewClosure())
    $form.Add_FormClosed({ $t.Stop() }.GetNewClosure())
}
function New-Font([double]$fraction, [string]$style = 'Bold') {
    New-Object System.Drawing.Font 'Segoe UI', ([float]($ScreenHeight * $fraction)), ([System.Drawing.FontStyle]$style), ([System.Drawing.GraphicsUnit]::Pixel)
}
$Folder = Split-Path -Parent $MyInvocation.MyCommand.Path
$Local = Join-Path $env:LOCALAPPDATA 'ScoringStation'
New-Item -ItemType Directory -Path $Local -Force | Out-Null
# The window is hidden: keep everything it would have shown (errors included).
Start-Transcript -Path (Join-Path $Local 'session.log') -Force | Out-Null

# config.json is not readable by the station account (it holds secrets): public settings come
# from public.json, written next to it by build.py.
$Public = Get-Content (Join-Path $Folder 'public.json') -Raw -Encoding UTF8 | ConvertFrom-Json
$T = (Get-Content (Join-Path $Folder 'strings.json') -Raw -Encoding UTF8 | ConvertFrom-Json).($Public.language)
$IsStation = ($env:USERNAME -eq $Public.station_account)

# --- Role of this station -----------------------------------------------------------------------
$role = Get-Content (Join-Path $Folder 'roles.csv') -Encoding UTF8 | ConvertFrom-Csv -Delimiter ';' |
    Where-Object { $_.name -eq $env:COMPUTERNAME } | Select-Object -First 1
$label = if ($role) { $role.label } else { $T.unknown_role }
$launch = if ($role) { $role.launch } else { 'none' }

$startUrl = $Public.default_start_url
$eventFile = Join-Path $Folder 'event.json'
$eventName = ''
if (Test-Path $eventFile) {
    $evt = Get-Content $eventFile -Raw -Encoding UTF8 | ConvertFrom-Json
    if ($evt.start_url) { $startUrl = $evt.start_url }
    if ($evt.name) { $eventName = $evt.name }
}

# --- Wallpaper ------------------------------------------------------------------------------------
$screen = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
$img = New-Object System.Drawing.Bitmap $screen.Width, $screen.Height
$g = [System.Drawing.Graphics]::FromImage($img)
$g.TextRenderingHint = 'AntiAliasGridFit'
# Light background: organization logos are usually drawn for a white page.
$g.Clear([System.Drawing.Color]::FromArgb(245, 247, 251))
$g.InterpolationMode = 'HighQualityBicubic'
$center = New-Object System.Drawing.StringFormat
$center.Alignment = 'Center'; $center.LineAlignment = 'Center'
$navy = New-Object System.Drawing.SolidBrush ([System.Drawing.Color]::FromArgb(18, 32, 64))
$grey = New-Object System.Drawing.SolidBrush ([System.Drawing.Color]::FromArgb(90, 105, 130))
$h = $screen.Height; $w = $screen.Width
$logoFile = Join-Path $Folder 'logo.png'
if (Test-Path $logoFile) {
    # Organization logo (logo.png in the profile), centred in the top third.
    $logo = [System.Drawing.Image]::FromFile($logoFile)
    $lh = $h * 0.28; $lw = $lh * $logo.Width / $logo.Height
    $g.DrawImage($logo, [float](($w - $lw) / 2), [float]($h * 0.07), [float]$lw, [float]$lh)
    $logo.Dispose()
} else {
    $g.DrawString($Public.organization, (New-Font (1 / 20)), $grey,
        (New-Object System.Drawing.RectangleF 0, ($h * 0.12), $w, ($h * 0.15)), $center)
}
$g.DrawString($label, (New-Font (1 / 16)), $navy,
    (New-Object System.Drawing.RectangleF ($w * 0.05), ($h * 0.38), ($w * 0.9), ($h * 0.32)), $center)
$g.DrawString(("{0} {1}   {2}" -f $T.station, $env:COMPUTERNAME, $eventName), (New-Font (1 / 36) 'Regular'), $grey,
    (New-Object System.Drawing.RectangleF 0, ($h * 0.72), $w, ($h * 0.08)), $center)
$wallpaper = Join-Path $Local 'wallpaper.png'
$img.Save($wallpaper, [System.Drawing.Imaging.ImageFormat]::Png); $g.Dispose(); $img.Dispose()
Set-ItemProperty 'HKCU:\Control Panel\Desktop' -Name WallpaperStyle -Value '10'
Set-ItemProperty 'HKCU:\Control Panel\Desktop' -Name TileWallpaper -Value '0'
Add-Type -Namespace ScoringStation -Name Desktop -MemberDefinition '[DllImport("user32.dll", CharSet=CharSet.Unicode)] public static extern int SystemParametersInfo(int a, int b, string c, int d);'
[ScoringStation.Desktop]::SystemParametersInfo(20, 0, $wallpaper, 3) | Out-Null

# Clean taskbar on the station account: no pinned apps (Edge, Store...), no search box, no task view.
# Firefox and the Scoreboard are on the desktop. Done once: later sign-ins find nothing to clear.
if ($IsStation) {
    $adv = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced'
    Set-ItemProperty $adv -Name ShowTaskViewButton -Value 0 -Type DWord
    Set-ItemProperty $adv -Name TaskbarMn -Value 0 -Type DWord -ErrorAction SilentlyContinue
    Ensure-Key 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Search'
    Set-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Search' -Name SearchboxTaskbarMode -Value 0 -Type DWord
    $pinned = Join-Path $env:APPDATA 'Microsoft\Internet Explorer\Quick Launch\User Pinned\TaskBar'
    $taskband = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Taskband'
    Remove-Item (Join-Path ([Environment]::GetFolderPath('Desktop')) 'Microsoft Edge.lnk') -Force -ErrorAction SilentlyContinue
    # No taskbar on the TV: the spectator view and the TV view of display stations cover it whole,
    # even when the judge's window on the laptop has the focus.
    $restart = (Get-ItemProperty $adv -Name MMTaskbarEnabled -ErrorAction SilentlyContinue).MMTaskbarEnabled -ne 0
    Set-ItemProperty $adv -Name MMTaskbarEnabled -Value 0 -Type DWord
    $marker = Join-Path $Local 'taskbar-cleared.ok'
    if (-not (Test-Path $marker)) {
        Get-ChildItem $pinned -Filter *.lnk -ErrorAction SilentlyContinue | Remove-Item -Force
        Remove-Item $taskband -Recurse -Force -ErrorAction SilentlyContinue
        New-Item $marker -ItemType File -Force | Out-Null
        $restart = $true
    }
    if ($restart) {
        Stop-Process -Name explorer -Force -ErrorAction SilentlyContinue   # Windows restarts it at once
        Start-Sleep -Seconds 3
    }
}

# This account's own OneDrive copy (installed at first sign-in), then Microsoft's suggestions,
# tips and "finish setting up your device" screens.
if ($IsStation) {
    Get-Process OneDrive -ErrorAction SilentlyContinue | Stop-Process -Force
    $userOneDrive = Get-ChildItem (Join-Path $env:LOCALAPPDATA 'Microsoft\OneDrive') -Recurse -Filter OneDriveSetup.exe -ErrorAction SilentlyContinue |
        Select-Object -First 1
    if ($userOneDrive) { Start-Process $userOneDrive.FullName -ArgumentList '/uninstall' -Wait }
    Remove-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run' -Name OneDrive, OneDriveSetup -ErrorAction SilentlyContinue
    $cdm = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\ContentDeliveryManager'
    Ensure-Key $cdm
    foreach ($v in 'SilentInstalledAppsEnabled', 'SystemPaneSuggestionsEnabled', 'SoftLandingEnabled', 'SubscribedContentEnabled',
            'SubscribedContent-310093Enabled', 'SubscribedContent-338388Enabled', 'SubscribedContent-338389Enabled',
            'SubscribedContent-338393Enabled', 'SubscribedContent-353694Enabled', 'SubscribedContent-353696Enabled',
            'RotatingLockScreenOverlayEnabled', 'OemPreInstalledAppsEnabled', 'PreInstalledAppsEnabled') {
        Set-ItemProperty $cdm -Name $v -Value 0 -Type DWord
    }
    Ensure-Key 'HKCU:\Software\Microsoft\Windows\CurrentVersion\UserProfileEngagement'
    Set-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\UserProfileEngagement' -Name ScoobeSystemSettingEnabled -Value 0 -Type DWord
    $advanced = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced'
    Set-ItemProperty $advanced -Name Start_IrisRecommendations -Value 0 -Type DWord
    Set-ItemProperty $advanced -Name Start_TrackDocs -Value 0 -Type DWord
    Set-ItemProperty $advanced -Name Start_AccountNotifications -Value 0 -Type DWord
}

# No Windows notifications during competitions
Ensure-Key 'HKCU:\Software\Microsoft\Windows\CurrentVersion\PushNotifications'
Set-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\PushNotifications' -Name ToastEnabled -Value 0 -Type DWord

# --- Waiting screen while the machine setup is not finished ----------------------------------------
$stateFile = Join-Path $Folder 'state.json'
function Read-State { if (Test-Path $stateFile) { Get-Content $stateFile -Raw -Encoding UTF8 | ConvertFrom-Json } }
$state = Read-State
if (-not $state) {
    # TopMost, so that it covers the Start menu Windows opens at the first sign-in. It steps back
    # while the Windows network list is open, and comes back on top once Internet is there.
    $wait = New-Object System.Windows.Forms.Form
    $wait.WindowState = 'Maximized'; $wait.FormBorderStyle = 'None'; $wait.TopMost = $true
    $wait.BackColor = [System.Drawing.Color]::DarkOrange
    $msg = New-Object System.Windows.Forms.Label
    $msg.Dock = 'Fill'; $msg.TextAlign = 'MiddleCenter'; $msg.ForeColor = 'White'
    $msg.Font = New-Font 0.075
    $msg.Text = $T.setup_running
    # A real-looking button: blue, centred, with a white frame, on an orange band.
    $band = New-Object System.Windows.Forms.Panel
    $band.Dock = 'Bottom'; $band.Height = [int]($ScreenHeight * 0.2); $band.Visible = $false
    $wifiButton = New-Object System.Windows.Forms.Button
    $wifiButton.Text = [char]0x25B6 + '  ' + $T.choose_wifi
    $wifiButton.Size = New-Object System.Drawing.Size ([int]($ScreenHeight * 0.9)), ([int]($ScreenHeight * 0.13))
    $wifiButton.Font = New-Font 0.05
    $wifiButton.FlatStyle = 'Flat'; $wifiButton.FlatAppearance.BorderSize = 6
    $wifiButton.FlatAppearance.BorderColor = [System.Drawing.Color]::White
    $wifiButton.BackColor = [System.Drawing.Color]::FromArgb(0, 95, 184); $wifiButton.ForeColor = 'White'
    $wifiButton.Cursor = [System.Windows.Forms.Cursors]::Hand
    $band.Add_Resize({ $wifiButton.Left = [int](($band.Width - $wifiButton.Width) / 2); $wifiButton.Top = [int](($band.Height - $wifiButton.Height) / 2) })
    $band.Controls.Add($wifiButton)
    $wifiButton.Add_Click({ $wait.TopMost = $false; Start-Process 'ms-availablenetworks:' })
    $wait.Controls.Add($msg); $wait.Controls.Add($band)
    $wait.Add_Shown({ $wait.Activate() })
    Register-KeepFocus $wait
    function Test-Online {
        try { $c = New-Object Net.Sockets.TcpClient; $ok = $c.ConnectAsync('www.google.com', 443).Wait(3000); $c.Close(); $ok } catch { $false }
    }
    $timer = New-Object System.Windows.Forms.Timer; $timer.Interval = 5000
    $timer.Add_Tick({
        if (Test-Path $stateFile) { $wait.Close(); return }
        if (Test-Path (Join-Path $Folder 'rebooting.flag')) { $band.Visible = $false; $msg.Text = $T.rebooting; return }
        $offline = -not (Test-Online)
        $band.Visible = $offline
        if (-not $offline -and -not $wait.TopMost) { $wait.TopMost = $true; $wait.Activate() }
        $msg.Text = if ($offline) { $T.setup_running + "`n`n" + $T.no_internet_hint } else { $T.setup_running }
    })
    $timer.Start(); [void]$wait.ShowDialog(); $timer.Stop()
    $state = Read-State
}

# --- Smoothcomp Scoreboard (electron-builder installer: per-user, silent with /S) -------------------
function Find-Scoreboard {
    Get-ChildItem (Join-Path $env:LOCALAPPDATA 'Programs') -Recurse -Filter 'Smoothcomp*.exe' -ErrorAction SilentlyContinue |
        Where-Object { $_.Name -notlike '*Uninstall*' } | Select-Object -First 1
}
$scoreboard = Find-Scoreboard
$scoreboardError = ''
# Keeps a screen responding while something long runs (otherwise Windows greys it: "not responding").
function Wait-Pumping([scriptblock]$done) {
    while (-not (& $done)) { [System.Windows.Forms.Application]::DoEvents(); Start-Sleep -Milliseconds 200 }
}
if ($IsStation -and -not $scoreboard) {
    $busy = New-Object System.Windows.Forms.Form
    $busy.WindowState = 'Maximized'; $busy.FormBorderStyle = 'None'; $busy.TopMost = $true
    $busy.BackColor = [System.Drawing.Color]::DarkOrange
    $busyText = New-Object System.Windows.Forms.Label
    $busyText.Dock = 'Fill'; $busyText.TextAlign = 'MiddleCenter'; $busyText.ForeColor = 'White'
    $busyText.Font = New-Font 0.075
    $busyText.Text = $T.installing_scoreboard
    $busy.Controls.Add($busyText); Register-KeepFocus $busy; $busy.Show(); $busy.Activate()
    [System.Windows.Forms.Application]::DoEvents()
    try {
        $ProgressPreference = 'SilentlyContinue'
        [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
        $base = 'https://download.smoothcomp.com/scoreboard/win-x64/'
        $yml = (Invoke-WebRequest "$($base)latest.yml" -UseBasicParsing).Content
        if ($yml -is [byte[]]) { $yml = [Text.Encoding]::UTF8.GetString($yml) }
        $file = ([regex]::Match($yml, '(?m)^path:\s*(.+)$')).Groups[1].Value.Trim()
        $sha512 = ([regex]::Match($yml, '(?m)^sha512:\s*(.+)$')).Groups[1].Value.Trim()
        $exe = Join-Path $Local 'scoreboard-setup.exe'
        # Download in a background runspace: the orange screen keeps responding meanwhile.
        $job = [powershell]::Create().AddScript({
            param($url, $out)
            $ProgressPreference = 'SilentlyContinue'
            [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
            Invoke-WebRequest $url -OutFile $out -UseBasicParsing
        }).AddArgument($base + [uri]::EscapeDataString($file)).AddArgument($exe)
        $handle = $job.BeginInvoke()
        Wait-Pumping { $handle.IsCompleted }
        $job.EndInvoke($handle) | Out-Null
        if ($job.HadErrors) { throw "download failed: $($job.Streams.Error[0])" }
        $job.Dispose()
        $hash = [Convert]::ToBase64String(([Security.Cryptography.SHA512]::Create()).ComputeHash([IO.File]::ReadAllBytes($exe)))
        if ($hash -ne $sha512) { throw 'downloaded file does not match its published checksum' }
        $setup = Start-Process $exe -ArgumentList '/S' -PassThru
        Wait-Pumping { $setup.HasExited }
        Remove-Item $exe -Force
        $scoreboard = Find-Scoreboard
    } catch { $scoreboardError = "$_"; Write-Output "Scoreboard install failed: $_" }
    $busy.Close()
}

# --- Role chooser: this PC is not in stations.csv and has no role name yet ------------------------
# The station account writes the chosen name in role-request.txt and restarts; at boot the machine
# setup (SYSTEM) renames the PC, which then comes back with its role.
if ($IsStation -and -not $role -and $state) {
    $roles = @(Get-Content (Join-Path $Folder 'roles.csv') -Encoding UTF8 | ConvertFrom-Csv -Delimiter ';')
    $chooser = New-Object System.Windows.Forms.Form
    $chooser.WindowState = 'Maximized'; $chooser.FormBorderStyle = 'None'; $chooser.TopMost = $true
    $chooser.BackColor = [System.Drawing.Color]::FromArgb(18, 32, 64)
    $title = New-Object System.Windows.Forms.Label
    $title.Dock = 'Top'; $title.Height = [int]($ScreenHeight * 0.14); $title.TextAlign = 'MiddleCenter'
    $title.ForeColor = 'White'; $title.Font = New-Font 0.05; $title.Text = $T.choose_role
    $grid = New-Object System.Windows.Forms.FlowLayoutPanel
    $grid.Dock = 'Fill'; $grid.AutoScroll = $true
    $grid.Padding = New-Object System.Windows.Forms.Padding ([int]($ScreenHeight * 0.03))
    $bw = [int]([System.Windows.Forms.Screen]::PrimaryScreen.Bounds.Width * 0.45); $bh = [int]($ScreenHeight * 0.09)
    foreach ($r in $roles) {
        $b = New-Object System.Windows.Forms.Button
        $b.Text = $r.label; $b.Tag = $r; $b.Size = New-Object System.Drawing.Size $bw, $bh
        $b.Font = New-Font 0.028; $b.BackColor = 'White'; $b.FlatStyle = 'Flat'
        $b.Margin = New-Object System.Windows.Forms.Padding ([int]($ScreenHeight * 0.01))
        $b.Add_Click({
            $picked = $this.Tag
            $chooser.TopMost = $false
            $answer = [System.Windows.Forms.MessageBox]::Show(($T.confirm_role -f $picked.label, $picked.name),
                $Public.organization, 'YesNo', 'Question')
            $chooser.TopMost = $true
            if ($answer -eq 'Yes') {
                Set-Content -Path (Join-Path $Folder 'role-request.txt') -Value $picked.name -Encoding ASCII
                $chooser.Tag = 'restart'; $chooser.Close()
            }
        })
        $grid.Controls.Add($b)
    }
    $chooser.Controls.Add($grid); $chooser.Controls.Add($title)
    Register-KeepFocus $chooser
    [void]$chooser.ShowDialog()
    if ($chooser.Tag -eq 'restart') { shutdown.exe /r /t 5; Stop-Transcript | Out-Null; exit }
}

# --- End-of-setup screen ----------------------------------------------------------------------------
$problems = @()
if ($state) {
    foreach ($s in $state.failed) { $problems += "• $($T.steps.$s) : $($state.$s.detail)" }
} else { $problems += "• $($T.no_summary)" }
# The Scoreboard only blocks the roles that use it.
if ($IsStation -and -not $scoreboard -and $launch -eq 'scoreboard') { $problems += "• $($T.scoreboard_missing) $scoreboardError" }

$form = New-Object System.Windows.Forms.Form
$form.WindowState = 'Maximized'; $form.FormBorderStyle = 'None'; $form.TopMost = $true
$text = New-Object System.Windows.Forms.Label
$text.Dock = 'Fill'; $text.TextAlign = 'MiddleCenter'; $text.ForeColor = 'White'
$text.Font = New-Font 0.075
$button = New-Object System.Windows.Forms.Button
$button.Text = 'OK'; $button.Dock = 'Bottom'; $button.Height = [int]($ScreenHeight * 0.12)
$button.Font = New-Font 0.05; $button.BackColor = 'White'
$button.Add_Click({ $form.Close() })
if ($problems.Count -eq 0) {
    $form.BackColor = [System.Drawing.Color]::ForestGreen
    $text.Text = "$($T.ready)`n`n$label`n($env:COMPUTERNAME)"
    $auto = New-Object System.Windows.Forms.Timer; $auto.Interval = 15000
    $auto.Add_Tick({ $form.Close() }); $auto.Start()
} else {
    $form.BackColor = [System.Drawing.Color]::Firebrick
    $text.Font = New-Font 0.04
    $text.Text = ($T.problem -f $env:COMPUTERNAME) + "`n`n" + ($problems -join "`n") + "`n`n" + $T.try_first
}
$form.Controls.Add($text); $form.Controls.Add($button)
Register-KeepFocus $form
[void]$form.ShowDialog()

# --- Launch the role's tool ------------------------------------------------------------------------
if ($IsStation) {
    # Roles whose work goes on in the background: displays (today's TV view, full screen) and
    # head judges (sound on the TV at full volume).
    if ($launch -in 'display', 'scoreboard') {
        Start-Process conhost.exe -ArgumentList '--headless', 'powershell.exe', '-NoProfile', '-ExecutionPolicy', 'Bypass',
            '-File', "`"$Folder\role-agent.ps1`"", '-Role', $launch
    }
    switch ($launch) {
        'scoreboard' { if ($scoreboard) { Start-Process $scoreboard.FullName } }
        { $_ -in 'browser', 'chrome' } {   # 'chrome': former name, still accepted
            $firefox = "${env:ProgramFiles}\Mozilla Firefox\firefox.exe"
            if (Test-Path $firefox) { Start-Process $firefox -ArgumentList $startUrl }
        }
    }
}
Stop-Transcript | Out-Null
