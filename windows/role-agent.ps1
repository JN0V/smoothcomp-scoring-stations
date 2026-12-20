# Runs in the background of the station account's session (started by session-start.ps1), for the
# roles that need something to keep happening:
#   - display: shows the "current matches" TV view of today's competition, full screen, and moves
#     on by itself to the next session of the day (Saturday -> Saturday evening gala -> Sunday);
#   - scoreboard: keeps the sound on the TV (HDMI) at full volume, for the end-of-round signals.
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

function Start-Display {
    $firefox = "${env:ProgramFiles}\Mozilla Firefox\firefox.exe"
    $shown = ''
    while ($true) {
        try {
            $url = Get-DisplayUrl
            if (-not $url) { $url = $Public.default_start_url; Write-Log 'no competition found for today' }
            $running = Get-Process firefox -ErrorAction SilentlyContinue
            if ($url -ne $shown -or -not $running) {
                Write-Log "display: $url"
                $running | Stop-Process -Force -ErrorAction SilentlyContinue
                Start-Sleep -Seconds 2
                # Kiosk: full screen, no browser bars. Alt+F4 closes it; the agent opens it again.
                Install-UserContent | Out-Null
                Start-Process $firefox -ArgumentList '--kiosk', $url
                $shown = $url
                # First start of Firefox on this PC: its profile is created now; once it is, hide
                # the cookie banner and start again.
                Start-Sleep -Seconds 20
                if (Install-UserContent) {
                    Get-Process firefox -ErrorAction SilentlyContinue | Stop-Process -Force
                    Start-Sleep -Seconds 2
                    Start-Process $firefox -ArgumentList '--kiosk', $url
                }
            }
        } catch { Write-Log "display: $_" }
        Start-Sleep -Seconds 300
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
    // Active playback devices, as "id|friendly name".
    public static string[] Outputs() {
      IMMDeviceCollection col; Enumerator().EnumAudioEndpoints(0, 1, out col);
      int n; col.GetCount(out n);
      var result = new string[n];
      var nameKey = new PropertyKey { fmtid = new Guid("A45C254E-DF1C-4EFD-8020-67D146A850E0"), pid = 14 };
      for (int i = 0; i < n; i++) {
        IMMDevice dev; col.Item(i, out dev);
        string id; dev.GetId(out id);
        IPropertyStore store; dev.OpenPropertyStore(0, out store);
        PropVariant v; store.GetValue(ref nameKey, out v);
        result[i] = id + "|" + Marshal.PtrToStringUni(v.pointer);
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

function Start-Sound {
    # Every 30 s: the TV may be plugged in after sign-in, and someone may turn the sound down.
    $last = ''
    while ($true) {
        try {
            $tv = [ScoringStation.Audio]::Outputs() | Where-Object { ($_ -split '\|', 2)[1] -match 'HDMI|DisplayPort|TV|Display Audio|NVIDIA High Definition|AMD High Definition' } |
                Select-Object -First 1
            if ($tv) {
                $id = ($tv -split '\|', 2)[0]
                if ([ScoringStation.Audio]::DefaultOutput() -ne $id) { [ScoringStation.Audio]::SetDefault($id) }
            }
            [ScoringStation.Audio]::FullVolume()
            $now = if ($tv) { "TV: $(($tv -split '\|', 2)[1])" } else { 'no TV output: laptop speakers' }
            if ($now -ne $last) { Write-Log "sound: $now, full volume"; $last = $now }
        } catch { Write-Log "sound: $_" }
        Start-Sleep -Seconds 30
    }
}

Write-Log "----- role agent started: $Role -----"
switch ($Role) {
    'display' { Start-Display }
    'scoreboard' { Start-Sound }
}
