# setup-all.ps1 - temporary root + Magisk/Zygisk + Vector (Windows helper)
#
#   .\setup-all.ps1 -Adb C:\path\to\adb.exe -Serial 192.168.1.50:5555
#   .\setup-all.ps1 -Adb adb -Serial 192.168.1.50:5555 -Passes 8
#
# Research/education use only, on a device you own. Everything it does is
# per-boot and lost on a real reboot; re-run it after rebooting.
#
# This script only *drives* the process. It does not contain or ship any
# exploit binary: you must build/provide that yourself (see README).

param(
    [Parameter(Mandatory = $true)][string]$Serial,
    [string]$Adb    = 'adb',
    [string]$Lab    = (Join-Path $PSScriptRoot '.'),
    [int]$Passes    = 6,
    [int]$Rounds    = 3
)

function Say($m, $c = 'Gray') { Write-Host $m -ForegroundColor $c }

function Connect {
    & $Adb connect $Serial 2>&1 | Out-Null
    for ($i = 0; $i -lt 30; $i++) {
        $out = & $Adb devices 2>&1
        if ($out -match [regex]::Escape($Serial) + '\s+device') { return $true }
        Start-Sleep -Seconds 4
        & $Adb connect $Serial 2>&1 | Out-Null
    }
    return $false
}

function Rooted {
    $r = & $Adb -s $Serial shell '/dev/.hagisk_dev/hu -c id' 2>&1
    return ($r -match 'uid=0')
}

function PushIfMissing([string]$local, [string]$remote) {
    $have = & $Adb -s $Serial shell "test -s $remote && echo yes" 2>&1
    if ($have -notmatch 'yes') {
        if (Test-Path $local) {
            & $Adb -s $Serial push $local $remote 2>&1 | Out-Null
            & $Adb -s $Serial shell "chmod 755 $remote" 2>&1 | Out-Null
        }
    }
}

if (-not (Get-Command $Adb -ErrorAction SilentlyContinue) -and -not (Test-Path $Adb)) {
    Say "adb not found: $Adb" 'Red'; exit 1
}

$ok = $false
for ($p = 1; $p -le $Passes; $p++) {
    Say "[pass $p/$Passes] connecting ..."
    if (-not (Connect)) { Say '  offline; waiting 30s' 'Yellow'; Start-Sleep -Seconds 30; continue }

    PushIfMissing (Join-Path $Lab 'root-retry.sh')            '/data/local/tmp/root-retry.sh'
    PushIfMissing (Join-Path $Lab 'start-magisk-detached.sh') '/data/local/tmp/start-magisk-detached.sh'
    PushIfMissing (Join-Path $Lab 'setup-all.sh')             '/data/local/tmp/setup-all.sh'

    if (Rooted) { Say '  root already up' 'Green' }
    else {
        Say '  acquiring root ...'
        $r = & $Adb -s $Serial shell "sh /data/local/tmp/root-retry.sh $Rounds" 2>&1
        $r | Select-Object -Last 4 | ForEach-Object { Say "    $_" }
    }

    Start-Sleep -Seconds 3
    if (-not (Connect)) {
        Say '  phone rebooted (poisoned boot); next pass' 'Yellow'
        Start-Sleep -Seconds 25
        continue
    }
    if (-not (Rooted)) { Say '  no root yet; next pass' 'Yellow'; continue }

    Say '  running full setup (Magisk + Zygisk + Vector) ...'
    $out = & $Adb -s $Serial shell 'sh /data/local/tmp/setup-all.sh' 2>&1
    $out | ForEach-Object { Say "    $_" }

    Start-Sleep -Seconds 3
    & $Adb connect $Serial 2>&1 | Out-Null
    $st = & $Adb -s $Serial shell '/data/adb/modules/zygisk_vector/cli status 2>/dev/null | head -4' 2>&1
    $st | ForEach-Object { Say "  $_" }

    if ($st -match 'API Version') { $ok = $true; break }
    if (Rooted) { $ok = $true; break }
    Say '  setup incomplete; next pass' 'Yellow'
}

if ($ok) { Say 'DONE' 'Green'; exit 0 }
Say 'INCOMPLETE: check /data/local/tmp/setup-all.log' 'Red'
exit 1
