# Runs in the background of the station account's session (started by session-start.ps1), for the
# roles that need something to keep happening:
#   - display: shows the "current matches" TV view of today's competition, full screen, and moves
#     on by itself to the next session of the day (Saturday -> Saturday evening gala -> Sunday);
#     with a TV plugged in, everything goes to the TV only;
#   - scoreboard: keeps the sound on the TV (HDMI) at full volume, for the end-of-round signals;
#     extends the desktop to the TV and opens the Scoreboard's spectator view on it.
# On display stations, closing the lid does nothing while a TV is plugged in, and shuts the PC down
# otherwise; unplugging the TV once the lid is closed shuts it down too. On head judges it puts the PC to sleep, as set by station-setup.ps1: both screens are used.
# Logs to %LOCALAPPDATA%\ScoringStation\role-agent.log.
param([string]$Role = '')

$ErrorActionPreference = 'Continue'
$Folder = Split-Path -Parent $MyInvocation.MyCommand.Path
$Local = Join-Path $env:LOCALAPPDATA 'ScoringStation'
New-Item -ItemType Directory -Path $Local -Force | Out-Null
$LogFile = Join-Path $Local 'role-agent.log'
function Write-Log([string]$text) { Add-Content -Path $LogFile -Value "$(Get-Date -Format s)  $text" -Encoding UTF8 }
$Public = Get-Content (Join-Path $Folder 'public.json') -Raw -Encoding UTF8 | ConvertFrom-Json
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
$ProgressPreference = 'SilentlyContinue'

function Get-Page([string]$url) {
    (Invoke-WebRequest -Uri $url -UseBasicParsing -TimeoutSec 60 -UserAgent 'Mozilla/5.0 (Windows NT 10.0; Win64; x64)').Content
}

# --- Display: today's competition ------------------------------------------------------------------
# The TV view address is https://<host>/<lang>/event/<event>/schedule/matches?catid=<day>&tvmode=1&listView=full.
# <day> (catid) is one of the days listed on the public "matches" page, each with its date. The event
# is the one set by set-event.ps1 (event.json, event_url), or else found among the organization's
# upcoming events on Smoothcomp: the one with a day dated today.

function Get-EventDays([string]$eventHost, [string]$eventId) {
    $html = Get-Page "https://$eventHost/en/event/$eventId/schedule/matches"
    $select = [regex]::Match($html, '(?s)<select class="dateSelect.*?</select>').Value
    foreach ($m in [regex]::Matches($select, '(?s)<option[^>]*value="(\d+)"[^>]*>\s*(.*?)\s*</option>')) {
        $label = [Net.WebUtility]::HtmlDecode($m.Groups[2].Value) -replace '\s+', ' '
        $date = $null
        $d = [regex]::Match($label, '\d{1,2} [A-Za-z]+ \d{4}').Value
        if ($d) { $date = [datetime]::ParseExact($d, 'd MMMM yyyy', [Globalization.CultureInfo]::InvariantCulture) }
        [pscustomobject]@{ CatId = $m.Groups[1].Value; Label = $label; Date = $date; Plain = ($label -notmatch ' — ') }
    }
}

function Find-TodaysEvent([string]$eventHost) {
    # Smoothcomp's upcoming events page lists every organization's events: keep this host's.
    $html = Get-Page "https://$eventHost/en/events/upcoming"
    $ids = @([regex]::Matches(($html -replace '\\/', '/'), "https://$([regex]::Escape($eventHost))/[a-z_A-Z]+/event/(\d+)") |
        ForEach-Object { $_.Groups[1].Value } | Select-Object -Unique)
    foreach ($id in $ids) {
        try {
            if (@(Get-EventDays $eventHost $id | Where-Object { $_.Date -eq (Get-Date).Date }).Count) { return $id }
        } catch { Write-Log "event ${id}: $_" }
    }
    return $null
}

function Test-MatchesLeft([string]$eventHost, [string]$eventId, [string]$catId) {
    # The TV view's own refresh (&tvview=1): one "matches-list" per mat, empty once the mat is done.
    $html = Get-Page "https://$eventHost/en/event/$eventId/schedule/matches?catid=$catId&tvmode=1&listView=full&tvview=1"
    $lists = [regex]::Matches($html, '(?s)<div class="matches-list">(.*?)</div>\s*</div>\s*</div>')
    foreach ($l in $lists) { if ($l.Groups[1].Value -match '\S') { return $true } }
    return $false
}

function Get-DisplayUrl {
    $eventHost = $Public.smoothcomp_host; $eventId = $null
    $eventFile = Join-Path $Folder 'event.json'
    if (Test-Path $eventFile) {
        $evt = Get-Content $eventFile -Raw -Encoding UTF8 | ConvertFrom-Json
        if ($evt.display_url) { return $evt.display_url }   # set by hand: used as is
        $m = [regex]::Match("$($evt.event_url) $($evt.start_url)", 'https://([^/\s]+)/[^/\s]+/event/(\d+)')
        if ($m.Success) { $eventHost = $m.Groups[1].Value; $eventId = $m.Groups[2].Value }
    }
    if (-not $eventHost) { return $null }
    if (-not $eventId) { $eventId = Find-TodaysEvent $eventHost }
    if (-not $eventId) { return $null }
    $days = @(Get-EventDays $eventHost $eventId)
    $today = @($days | Where-Object { $_.Date -eq (Get-Date).Date } | Sort-Object { -not $_.Plain })
    if (-not $today.Count) {
        # Not a competition day (set-up the day before): the next day to come, else the first listed.
        $today = @($days | Where-Object { $_.Date -gt (Get-Date).Date } | Sort-Object Date | Select-Object -First 1)
        if (-not $today.Count) { $today = @($days | Select-Object -First 1) }
    }
    # The day's sessions in order (main session first, then "— Finals & Gala"...): the first with
    # matches left; when all are done, the last one.
    $pick = $today | Where-Object { Test-MatchesLeft $eventHost $eventId $_.CatId } | Select-Object -First 1
    if (-not $pick) { $pick = $today[-1] }
    $lang = if ($Public.language) { $Public.language } else { 'en' }
    "https://$eventHost/$lang/event/$eventId/schedule/matches?catid=$($pick.CatId)&tvmode=1&listView=full"
}

# Smoothcomp's cookie banner: nobody is there to answer it, and its answer is kept in a cookie
# encrypted by Smoothcomp, which cannot be set in advance. It is hidden instead, in every Firefox
# profile of the account (the profile only exists once Firefox has run). Returns $true when a
# profile got the file, as Firefox reads it at start only.
function Install-UserContent {
    $css = "@-moz-document domain(smoothcomp.com) { #cookieSnackbar, .cookie-wrapper { display: none !important; } }`r`n"
    $added = $false
    foreach ($dir in Get-ChildItem "$env:APPDATA\Mozilla\Firefox\Profiles" -Directory -ErrorAction SilentlyContinue) {
        $file = Join-Path $dir.FullName 'chrome\userContent.css'
        if ((Test-Path $file) -and (Get-Content $file -Raw) -eq $css) { continue }
        New-Item -ItemType Directory -Path (Split-Path $file) -Force | Out-Null
        Set-Content -Path $file -Value $css -NoNewline -Encoding UTF8
        Write-Log "cookie banner hidden in profile $($dir.Name)"
        $added = $true
    }
    return $added
}

$Firefox = "${env:ProgramFiles}\Mozilla Firefox\firefox.exe"
$Shown = ''
function Update-Display {
    # Taskbar hidden: it would show over the TV view whenever Firefox loses the focus.
    [ScoringStation.Placement]::AutoHideTaskbar()
    $url = Get-DisplayUrl
    if (-not $url) { $url = $Public.default_start_url }
    $running = Get-Process firefox -ErrorAction SilentlyContinue
    if ($url -eq $script:Shown -and $running) { return }
    Write-Log "display: $url"
    $running | Stop-Process -Force -ErrorAction SilentlyContinue
    Start-Sleep -Seconds 2
    # Kiosk: full screen, no browser bars. Alt+F4 closes it; the agent opens it again.
    Install-UserContent | Out-Null
    Start-Process $Firefox -ArgumentList '--kiosk', $url
    $script:Shown = $url
    # First start of Firefox on this PC: its profile is created now; once it is, hide the cookie
    # banner and start again.
    Start-Sleep -Seconds 20
    if (Install-UserContent) {
        Get-Process firefox -ErrorAction SilentlyContinue | Stop-Process -Force
        Start-Sleep -Seconds 2
        Start-Process $Firefox -ArgumentList '--kiosk', $url
    }
}

# --- Scoreboard: sound on the TV, full volume ------------------------------------------------------
Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
namespace ScoringStation {
  [ComImport, Guid("A95664D2-9614-4F35-A746-DE8DB63617E6"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
  interface IMMDeviceEnumerator {
    int EnumAudioEndpoints(int dataFlow, int stateMask, out IMMDeviceCollection devices);
    int GetDefaultAudioEndpoint(int dataFlow, int role, out IMMDevice device);
  }
  [ComImport, Guid("0BD7A1BE-7A1A-44DB-8397-CC5392387B5E"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
  interface IMMDeviceCollection { int GetCount(out int count); int Item(int index, out IMMDevice device); }
  [ComImport, Guid("D666063F-1587-4E43-81F1-B948E807363F"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
  interface IMMDevice {
    int Activate(ref Guid iid, int clsCtx, IntPtr activationParams, [MarshalAs(UnmanagedType.IUnknown)] out object iface);
    int OpenPropertyStore(int access, out IPropertyStore store);
    int GetId([MarshalAs(UnmanagedType.LPWStr)] out string id);
  }
  [ComImport, Guid("886D8EEB-8CF2-4446-8D02-CDBA1DBDCF99"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
  interface IPropertyStore {
    int GetCount(out int count); int GetAt(int index, out PropertyKey key); int GetValue(ref PropertyKey key, out PropVariant value);
  }
  [StructLayout(LayoutKind.Sequential)] struct PropertyKey { public Guid fmtid; public int pid; }
  [StructLayout(LayoutKind.Explicit)] struct PropVariant { [FieldOffset(0)] public short vt; [FieldOffset(8)] public IntPtr pointer; }
  [ComImport, Guid("5CDF2C82-841E-4546-9722-0CF74078229A"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
  interface IAudioEndpointVolume {
    int RegisterControlChangeNotify(IntPtr n); int UnregisterControlChangeNotify(IntPtr n); int GetChannelCount(out int c);
    int SetMasterVolumeLevel(float db, ref Guid ctx); int SetMasterVolumeLevelScalar(float level, ref Guid ctx);
    int GetMasterVolumeLevel(out float db); int GetMasterVolumeLevelScalar(out float level);
    int SetChannelVolumeLevel(int ch, float db, ref Guid ctx); int SetChannelVolumeLevelScalar(int ch, float l, ref Guid ctx);
    int GetChannelVolumeLevel(int ch, out float db); int GetChannelVolumeLevelScalar(int ch, out float l);
    int SetMute([MarshalAs(UnmanagedType.Bool)] bool mute, ref Guid ctx); int GetMute(out bool mute);
  }
  // Undocumented but stable since Windows 7: the interface the Sound control panel uses.
  [ComImport, Guid("F8679F50-850A-41CF-9C72-430F290290C8"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
  interface IPolicyConfig {
    int GetMixFormat(); int GetDeviceFormat(); int ResetDeviceFormat(); int SetDeviceFormat();
    int GetProcessingPeriod(); int SetProcessingPeriod(); int GetShareMode(); int SetShareMode();
    int GetPropertyValue(); int SetPropertyValue();
    int SetDefaultEndpoint([MarshalAs(UnmanagedType.LPWStr)] string id, int role);
    int SetEndpointVisibility();
  }
  public static class Audio {
    static IMMDeviceEnumerator Enumerator() {
      return (IMMDeviceEnumerator)Activator.CreateInstance(Type.GetTypeFromCLSID(new Guid("BCDE0395-E52F-467C-8E3D-C4579291692E")));
    }
    // Active playback devices, as "id|friendly name|form factor" (9: HDMI or DisplayPort screen).
    public static string[] Outputs() {
      IMMDeviceCollection col; Enumerator().EnumAudioEndpoints(0, 1, out col);
      int n; col.GetCount(out n);
      var result = new string[n];
      var nameKey = new PropertyKey { fmtid = new Guid("A45C254E-DF1C-4EFD-8020-67D146A850E0"), pid = 14 };
      var formKey = new PropertyKey { fmtid = new Guid("1DA5D803-D492-4EDD-8C23-E0C0FFEE7F0E"), pid = 0 };
      for (int i = 0; i < n; i++) {
        IMMDevice dev; col.Item(i, out dev);
        string id; dev.GetId(out id);
        IPropertyStore store; dev.OpenPropertyStore(0, out store);
        PropVariant v; store.GetValue(ref nameKey, out v);
        PropVariant ff; store.GetValue(ref formKey, out ff);
        result[i] = id + "|" + Marshal.PtrToStringUni(v.pointer) + "|" + (ff.vt == 19 ? ff.pointer.ToInt64() & 0xFFFFFFFF : -1);
      }
      return result;
    }
    public static string DefaultOutput() {
      IMMDevice dev; Enumerator().GetDefaultAudioEndpoint(0, 1, out dev);
      string id; dev.GetId(out id); return id;
    }
    public static void SetDefault(string id) {
      var policy = (IPolicyConfig)Activator.CreateInstance(Type.GetTypeFromCLSID(new Guid("870AF99C-171D-4F9E-AF0D-E63DF40C2BC9")));
      for (int role = 0; role < 3; role++) policy.SetDefaultEndpoint(id, role);
    }
    public static void FullVolume() {
      IMMDevice dev; Enumerator().GetDefaultAudioEndpoint(0, 1, out dev);
      var iid = new Guid("5CDF2C82-841E-4546-9722-0CF74078229A"); object o;
      dev.Activate(ref iid, 23, IntPtr.Zero, out o);
      var vol = (IAudioEndpointVolume)o; var ctx = Guid.Empty;
      vol.SetMute(false, ref ctx); vol.SetMasterVolumeLevelScalar(1.0f, ref ctx);
    }
  }
}
'@

$LastSound = ''
function Update-Sound {
    # The TV may be plugged in after sign-in, and someone may turn the sound down. A TV is an output
    # of form factor 9 (sound sent through HDMI or DisplayPort), whatever its name in Windows'
    # language ("Son Intel(R) pour écrans", "NVIDIA High Definition Audio"...).
    $outputs = @([ScoringStation.Audio]::Outputs() | ForEach-Object {
        $id, $name, $form = $_ -split '\|', 3; [pscustomobject]@{ Id = $id; Name = $name; Form = [int]$form } })
    $tv = $outputs | Where-Object { $_.Form -eq 9 -or $_.Name -match 'HDMI|DisplayPort' } | Select-Object -First 1
    if ($tv -and [ScoringStation.Audio]::DefaultOutput() -ne $tv.Id) { [ScoringStation.Audio]::SetDefault($tv.Id) }
    [ScoringStation.Audio]::FullVolume()
    $now = if ($tv) { "TV: $($tv.Name)" } else { "no TV output: laptop speakers (outputs: $(($outputs | ForEach-Object Name) -join ', '))" }
    if ($now -ne $script:LastSound) { Write-Log "sound: $now, full volume"; $script:LastSound = $now }
}

# --- Screens and lid -------------------------------------------------------------------------------
# With a TV plugged in: display stations show everything on the TV only (laptop screen off, TV at
# its own resolution), head judges extend the desktop to it (scoring on the laptop, spectator view
# on the TV). On display stations, closing the lid does nothing while a TV is plugged in, and shuts
# the PC down when none is: a laptop closed and forgotten at the end of the day does not stay on.
Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
namespace ScoringStation {
  public static class Screens {
    [DllImport("user32.dll")] static extern int SetDisplayConfig(uint numPaths, IntPtr paths, uint numModes, IntPtr modes, uint flags);
    // 4: extend, 8: external only; with 0x80 (apply), Windows uses its saved settings for this set of screens.
    public static int Topology(uint topology) { return SetDisplayConfig(0, IntPtr.Zero, 0, IntPtr.Zero, topology | 0x80); }
    delegate bool EnumProc(IntPtr hwnd, IntPtr lParam);
    [DllImport("user32.dll")] static extern bool EnumWindows(EnumProc cb, IntPtr lParam);
    [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr hwnd);
    [DllImport("user32.dll")] static extern int GetWindowThreadProcessId(IntPtr hwnd, out int pid);
    [DllImport("user32.dll")] static extern int GetWindowTextLength(IntPtr hwnd);
    [StructLayout(LayoutKind.Sequential)] struct LASTINPUTINFO { public int cbSize; public uint dwTime; }
    [DllImport("user32.dll")] static extern bool GetLastInputInfo(ref LASTINPUTINFO info);
    // Seconds since the last key press or mouse move in this session.
    public static double IdleSeconds() {
      var info = new LASTINPUTINFO(); info.cbSize = Marshal.SizeOf(info); GetLastInputInfo(ref info);
      return unchecked((uint)Environment.TickCount - info.dwTime) / 1000.0;
    }
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetWindowText(IntPtr hwnd, System.Text.StringBuilder text, int max);
    // Visible, titled top-level windows of these processes, as "handle|title".
    public static string[] WindowTitles(int[] pids) {
      var titles = new System.Collections.ArrayList();
      EnumWindows((h, l) => { int pid; GetWindowThreadProcessId(h, out pid);
        int len = GetWindowTextLength(h);
        if (Array.IndexOf(pids, pid) >= 0 && IsWindowVisible(h) && len > 0) {
          var sb = new System.Text.StringBuilder(len + 1); GetWindowText(h, sb, len + 1); titles.Add(h.ToInt64() + "|" + sb.ToString());
        }
        return true; }, IntPtr.Zero);
      return (string[])titles.ToArray(typeof(string));
    }
  }
}
'@

function Test-TvPlugged {
    # Every screen Windows knows of, active or not: the laptop's own panel, plus the TV when plugged in.
    @(Get-PnpDevice -Class Monitor -PresentOnly -ErrorAction SilentlyContinue).Count -ge 2
}

function Set-Lid([int]$action) {
    # 0: do nothing, 3: shut down. On mains and on battery.
    powercfg /setacvalueindex SCHEME_CURRENT SUB_BUTTONS LIDACTION $action | Out-Null
    $ac = $LASTEXITCODE
    powercfg /setdcvalueindex SCHEME_CURRENT SUB_BUTTONS LIDACTION $action | Out-Null
    powercfg /setactive SCHEME_CURRENT | Out-Null
    if ($ac -ne 0) { Write-Log "lid: powercfg refused (exit code $ac)" }
}

function Hide-TvTaskbar {
    # Taskbar on the main screen only ("Show my taskbar on all displays" unticked): nothing over the
    # spectator view while the judge's window has the focus. Also set at sign-in by session-start.ps1;
    # done again here, with the notice the Settings app sends, in case Explorer did not take it.
    $adv = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced'
    $before = (Get-ItemProperty $adv -Name MMTaskbarEnabled -ErrorAction SilentlyContinue).MMTaskbarEnabled
    if ($before -ne 0) {
        Set-ItemProperty $adv -Name MMTaskbarEnabled -Value 0 -Type DWord
        [ScoringStation.Placement]::TraySettingsChanged()
        Write-Log "taskbar: removed from the TV (setting was $(if ($null -eq $before) { 'unset' } else { $before }))"
    }
}

$TvState = $null
$SpectatorWanted = $false
# Lid position. Windows only tells it to a window that asks for lid notices: a hidden window on its
# own thread receives them, the first one at once with the current position.
Add-Type -TypeDefinition @'
using System;
using System.Threading;
using System.Runtime.InteropServices;
namespace ScoringStation {
  public static class Lid {
    public static volatile int State = -1;   // -1 unknown, 0 closed, 1 open
    delegate IntPtr WndProc(IntPtr h, uint msg, IntPtr w, IntPtr l);
    static WndProc proc; static IntPtr oldProc;
    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    static extern IntPtr CreateWindowEx(int ex, string cls, string name, int style, int x, int y, int w, int h, IntPtr parent, IntPtr menu, IntPtr inst, IntPtr param);
    [DllImport("user32.dll")] static extern IntPtr SetWindowLongPtr(IntPtr h, int index, WndProc p);
    [DllImport("user32.dll")] static extern IntPtr CallWindowProc(IntPtr prev, IntPtr h, uint msg, IntPtr w, IntPtr l);
    [DllImport("user32.dll")] static extern IntPtr RegisterPowerSettingNotification(IntPtr h, ref Guid g, int flags);
    [StructLayout(LayoutKind.Sequential)] struct MSG { public IntPtr h; public uint msg; public IntPtr w, l; public int time, x, y; }
    [DllImport("user32.dll")] static extern int GetMessage(out MSG m, IntPtr h, uint min, uint max);
    [DllImport("user32.dll")] static extern bool TranslateMessage(ref MSG m);
    [DllImport("user32.dll")] static extern IntPtr DispatchMessage(ref MSG m);
    static IntPtr Proc(IntPtr h, uint msg, IntPtr w, IntPtr l) {
      // WM_POWERBROADCAST / PBT_POWERSETTINGCHANGE: GUID (16 bytes), data length (4), data (lid: 4 bytes).
      if (msg == 0x0218 && w.ToInt64() == 0x8013) State = Marshal.ReadInt32(l, 20) == 0 ? 0 : 1;
      return CallWindowProc(oldProc, h, msg, w, l);
    }
    public static void Watch() {
      var t = new Thread(() => {
        IntPtr h = CreateWindowEx(0, "STATIC", "ScoringStationLid", 0, 0, 0, 0, 0, IntPtr.Zero, IntPtr.Zero, IntPtr.Zero, IntPtr.Zero);
        proc = Proc; oldProc = SetWindowLongPtr(h, -4, proc);   // GWLP_WNDPROC
        var lid = new Guid("BA3E0F4D-B817-4094-A2D1-D56379E6A0F3");  // GUID_LIDSWITCH_STATE_CHANGE
        RegisterPowerSettingNotification(h, ref lid, 0);
        MSG m; while (GetMessage(out m, IntPtr.Zero, 0, 0) > 0) { TranslateMessage(ref m); DispatchMessage(ref m); }
      });
      t.IsBackground = true; t.Start();
    }
  }
}
'@

$ClosedWithoutTv = 0
function Update-Screens {
    $tv = Test-TvPlugged
    # Display stations: the lid closed on a TV, then the TV unplugged (packing up) also shuts the PC
    # down, as closing the lid would have. 30 s of grace for a cable that is only moved.
    if ($Role -eq 'display' -and -not $tv -and [ScoringStation.Lid]::State -eq 0) {
        $script:ClosedWithoutTv++
        if ($script:ClosedWithoutTv -ge 3) { Write-Log 'lid closed and no TV: shutting down'; Stop-Computer -Force; return }
    } else { $script:ClosedWithoutTv = 0 }
    if ($tv -eq $script:TvState) { return }
    $script:TvState = $tv
    if ($tv) {
        $topology = if ($Role -eq 'display') { 8 } else { 4 }
        $code = [ScoringStation.Screens]::Topology($topology)
        Write-Log "screens: TV plugged in, $(if ($topology -eq 8) { 'TV only' } else { 'extended' }) (code $code)"
        if ($Role -eq 'display') { Write-Log 'lid: do nothing'; Set-Lid 0 }
        Start-Sleep -Seconds 3
        $list = [Windows.Forms.Screen]::AllScreens | ForEach-Object { "$($_.Bounds.Width)x$($_.Bounds.Height)$(if ($_.Primary) { ' (main)' })" }
        Write-Log "screens: $($list -join ', ')"
        Hide-TvTaskbar
        if ($Role -eq 'scoreboard') { $script:SpectatorWanted = $true; $script:SpectatorSince = Get-Date; $script:SpectatorStep = '' }
    } else {
        Write-Log 'screens: no TV'
        if ($Role -eq 'display') { Write-Log 'lid: shut down'; Set-Lid 3 }
        $script:SpectatorWanted = $false
    }
}

# --- Head judge: spectator view on the TV ---------------------------------------------------------
# Each time a TV is plugged in, once the Scoreboard is open:
#   1. the judge's window is maximized on the laptop screen, moved back there first if it opened on
#      the TV (it reopens where it was last, possibly with another screen layout);
#   2. Window > Create Spectator View, unless the view is already there: the Scoreboard puts it on
#      the other screen;
#   3. Window > Maximize Spectator Window.
# The menu is used through UI Automation, as a screen reader would: no mouse move and no click.
# Opening the menu does take the keyboard for half a second, so it is only done when nobody has
# touched the keyboard or mouse for 20 seconds, never while the judge is typing. Not done again if
# the judge closes the view.
Add-Type -AssemblyName UIAutomationClient, UIAutomationTypes
Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
namespace ScoringStation {
  public static class Placement {
    [DllImport("user32.dll")] static extern bool ShowWindow(IntPtr h, int cmd);
    [DllImport("user32.dll")] static extern bool SetWindowPos(IntPtr h, IntPtr after, int x, int y, int cx, int cy, uint flags);
    // Restore, move to (x, y) keeping its size, then maximize on that screen.
    public static void MaximizeAt(IntPtr h, int x, int y) {
      ShowWindow(h, 9); SetWindowPos(h, IntPtr.Zero, x, y, 0, 0, 0x0001 | 0x0004); ShowWindow(h, 3);
    }
    public static void Maximize(IntPtr h) { ShowWindow(h, 3); }
    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    static extern IntPtr SendMessageTimeout(IntPtr h, uint msg, IntPtr w, string l, uint flags, uint timeout, out IntPtr result);
    // Tells Explorer that the taskbar settings changed, as the Settings app does.
    public static void TraySettingsChanged() {
      IntPtr r; SendMessageTimeout((IntPtr)0xFFFF, 0x001A, IntPtr.Zero, "TraySettings", 0x0002, 5000, out r);
    }
    [StructLayout(LayoutKind.Sequential)] struct RECT { public int left, top, right, bottom; }
    [StructLayout(LayoutKind.Sequential)] struct APPBARDATA {
      public int cbSize; public IntPtr hWnd; public uint uCallbackMessage, uEdge; public RECT rc; public IntPtr lParam;
    }
    [DllImport("shell32.dll")] static extern IntPtr SHAppBarMessage(uint msg, ref APPBARDATA data);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern IntPtr FindWindow(string cls, string title);
    // Taskbar set to hide itself (as in Settings > Personalization > Taskbar), at once.
    public static void AutoHideTaskbar() {
      var data = new APPBARDATA(); data.cbSize = Marshal.SizeOf(data);
      data.hWnd = FindWindow("Shell_TrayWnd", null); data.lParam = (IntPtr)1;   // ABS_AUTOHIDE
      SHAppBarMessage(0x0000000A, ref data);                                       // ABM_SETSTATE
    }
  }
}
'@

$LastSpectatorNote = ''
function Write-SpectatorNote([string]$text) {
    # Logged once per change, not every 30 s.
    if ($text -ne $script:LastSpectatorNote) { Write-Log "spectator view: $text"; $script:LastSpectatorNote = $text }
}

function Invoke-ScoreboardMenu([IntPtr]$window, [string]$itemName) {
    # Window > <item>. Returns 'done', 'greyed' or 'missing'.
    $A = [Windows.Automation.AutomationElement]
    $tree = [Windows.Automation.TreeScope]
    $isItem = New-Object Windows.Automation.PropertyCondition($A::ControlTypeProperty, [Windows.Automation.ControlType]::MenuItem)
    $items = @($A::FromHandle($window).FindAll($tree::Descendants, $isItem))
    $menu = $items | Where-Object { $_.Current.Name -eq 'Window' } | Select-Object -First 1
    if (-not $menu) {
        Write-SpectatorNote "no Window menu (menu items seen: $(($items | ForEach-Object { $_.Current.Name }) -join ', '))"
        return 'missing'
    }
    $expand = $menu.GetCurrentPattern([Windows.Automation.ExpandCollapsePattern]::Pattern)
    $expand.Expand(); Start-Sleep -Milliseconds 400
    $item = $A::RootElement.FindAll($tree::Descendants, $isItem) |
        Where-Object { $_.Current.Name -like "$itemName*" } | Select-Object -First 1
    if ($item -and $item.Current.IsEnabled) {
        $item.GetCurrentPattern([Windows.Automation.InvokePattern]::Pattern).Invoke()
        return 'done'
    }
    try { $expand.Collapse() } catch { [Windows.Forms.SendKeys]::SendWait('{ESC}') }
    if ($item) { return 'greyed' }
    Write-SpectatorNote "$itemName not found in the Window menu"
    return 'missing'
}

$SpectatorStep = ''
function Update-Spectator {
    if (-not $script:SpectatorWanted) { return }
    if (((Get-Date) - $script:SpectatorSince).TotalMinutes -gt 30) {
        Write-SpectatorNote "given up after 30 minutes at step '$script:SpectatorStep', until the TV is plugged in again"
        $script:SpectatorWanted = $false; return
    }
    $procs = @(Get-Process | Where-Object { $_.Path -match '\\Programs\\.*\\Smoothcomp[^\\]*\.exe$' })
    # The judge's window is titled "Smoothcomp v1.21.0", the spectator view "Smoothcomp".
    $windows = @([ScoringStation.Screens]::WindowTitles(@($procs | ForEach-Object Id)) | ForEach-Object {
        $h, $t = $_ -split '\|', 2; [pscustomobject]@{ Handle = [IntPtr][long]$h; Title = $t } })
    $judge = $windows | Where-Object { $_.Title -match '^Smoothcomp v' } | Select-Object -First 1
    $spectator = $windows | Where-Object { $_.Title -notmatch '^Smoothcomp v' } | Select-Object -First 1
    if (-not $judge) { Write-SpectatorNote "waiting for the Scoreboard to open (windows: $(($windows | ForEach-Object Title) -join ' | '))"; return }
    if (-not $script:SpectatorStep) { $script:SpectatorStep = 'place' }

    if ($script:SpectatorStep -eq 'place') {
        # The main screen always starts at (0, 0) of the desktop. (Screen.PrimaryScreen and
        # AllScreens are read once per process and would miss later changes; FromHandle is live.)
        if (-not [Windows.Forms.Screen]::FromHandle($judge.Handle).Primary) {
            [ScoringStation.Placement]::MaximizeAt($judge.Handle, 50, 50)
            Write-Log 'spectator view: judge window moved back to the laptop screen'
        } else {
            [ScoringStation.Placement]::Maximize($judge.Handle)
        }
        $script:SpectatorStep = 'create'
    }
    if ($script:SpectatorStep -eq 'create' -and $spectator) { $script:SpectatorStep = 'maximize' }
    if ([ScoringStation.Screens]::IdleSeconds() -lt 20) { Write-SpectatorNote "step '$script:SpectatorStep': waiting for 20 s without keyboard or mouse use"; return }

    if ($script:SpectatorStep -eq 'create') {
        switch (Invoke-ScoreboardMenu $judge.Handle 'Create Spectator') {
            'done' { Write-Log 'spectator view: created'; $script:SpectatorStep = 'maximize' }   # maximized next time, once open
            'greyed' { Write-SpectatorNote 'Create Spectator View greyed out, will try again' }
        }
        return
    }
    if ($script:SpectatorStep -eq 'maximize') {
        if (-not $spectator) { return }
        $result = Invoke-ScoreboardMenu $judge.Handle 'Maximize Spectator'
        if ($result -eq 'greyed') { Write-SpectatorNote 'Maximize Spectator Window greyed out, will try again'; return }
        if ($result -ne 'done') {
            # No menu reachable: maximize the window itself, on the screen where it is.
            [ScoringStation.Placement]::Maximize($spectator.Handle)
        }
        Write-Log "spectator view: maximized ($(if ($result -eq 'done') { 'Window menu' } else { 'window maximized directly' }))"
        $script:SpectatorWanted = $false; $script:SpectatorStep = ''
    }
}

Add-Type -AssemblyName System.Windows.Forms
Write-Log "----- role agent started: $Role -----"
if ($Role -eq 'display') { [ScoringStation.Lid]::Watch() }
# Every 10 s: screens and lid; every 30 s: sound and spectator view (head judges); every 5 minutes:
# the page shown (display stations).
$tick = 0
while ($true) {
    try { Update-Screens } catch { Write-Log "screens: $_" }
    if ($Role -eq 'scoreboard' -and $tick % 3 -eq 0) {
        try { Update-Sound } catch { Write-Log "sound: $_" }
        try { Update-Spectator } catch { Write-Log "spectator view: $_" }
    }
    if ($Role -eq 'display' -and $tick % 30 -eq 0) {
        try { Update-Display } catch { Write-Log "display: $_" }
    }
    $tick++
    Start-Sleep -Seconds 10
}
