# Sets the current competition on a station. Meant to be pushed to all stations with Action1
# (or run as administrator) before each event.
#   set-event.ps1 -Name "Open de Beauvais 2027" -EventUrl "https://ffaemc.smoothcomp.com/fr/event/12345"
#   set-event.ps1 -Clear        # back to the defaults
# -EventUrl: the competition; display stations show its "current matches" for the day (without it,
#   they look for the organization's competition of the day by themselves).
# -StartUrl: the page Firefox opens on the judges' stations (default: the login page).
# -DisplayUrl: a TV view address for the display stations, used as is (overrides the automatic choice).
# The wallpaper shows the event name.
param(
    [string]$Name = '',
    [string]$StartUrl = '',
    [string]$EventUrl = '',
    [string]$DisplayUrl = '',
    [switch]$Clear,
    [string]$DataFolder = ''
)

if (-not $DataFolder) {
    $task = Get-ScheduledTask -TaskName 'Scoring station setup' -ErrorAction Stop
    $DataFolder = Split-Path -Parent (($task.Actions[0].Arguments -split '"')[1])
}
$eventFile = Join-Path $DataFolder 'event.json'

if ($Clear) {
    Remove-Item $eventFile -Force -ErrorAction SilentlyContinue
} else {
    foreach ($u in $StartUrl, $EventUrl, $DisplayUrl) {
        if ($u -and $u -notmatch '^https://') { throw "$u : addresses must start with https://" }
    }
    [ordered]@{ name = $Name; start_url = $StartUrl; event_url = $EventUrl; display_url = $DisplayUrl; set_on = (Get-Date -Format s) } |
        ConvertTo-Json | Set-Content -Path $eventFile -Encoding UTF8
}
# Apply the browser start page now, without waiting for the next boot.
Start-ScheduledTask -TaskName 'Scoring station setup'
Write-Output "Event set on $env:COMPUTERNAME : $(if ($Clear) { 'cleared' } else { "$Name $EventUrl" })"
