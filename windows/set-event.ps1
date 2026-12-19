# Sets the current competition on a station. Meant to be pushed to all stations with Action1
# (or run as administrator) before each event.
#   set-event.ps1 -Name "Open de Beauvais 2027" -StartUrl "https://smoothcomp.com/fr/event/12345"
#   set-event.ps1 -Clear        # back to the default start page
# Firefox then opens this page at every start, and the wallpaper shows the event name.
param(
    [string]$Name = '',
    [string]$StartUrl = '',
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
    if ($StartUrl -notmatch '^https://') { throw 'StartUrl must be an https:// address' }
    [ordered]@{ name = $Name; start_url = $StartUrl; set_on = (Get-Date -Format s) } |
        ConvertTo-Json | Set-Content -Path $eventFile -Encoding UTF8
}
# Apply the browser start page now, without waiting for the next boot.
Start-ScheduledTask -TaskName 'Scoring station setup'
Write-Output "Event set on $env:COMPUTERNAME : $(if ($Clear) { 'cleared' } else { "$Name -> $StartUrl" })"
