<#
.SYNOPSIS
    Drive N reboot->autoroot->magisk cycles and record success-rate stats.

.DESCRIPTION
    The autoroot watcher already handles every boot.  This driver simply keeps
    the device rebooting and watches NOH-Probe/logs/autoroot.txt until N boot
    outcomes (ROOT + MAGISK ready / FAILED) have been recorded, then summarises
    them with tools/autoroot_stats.py.

    * After a SUCCESS the watcher idles on that boot, so the driver reboots.
    * After a FAILURE the watcher auto-reboots itself; the driver just waits.
#>
param(
    [int]$Rounds = 4,
    [int]$TimeoutMin = 60
)

$ErrorActionPreference = "Continue"
$adb  = "adb"
$ws   = $PSScriptRoot
$log  = Join-Path $ws "NOH-Probe\logs\autoroot.txt"
$out  = Join-Path $ws "NOH-Probe\logs\AUTOROOT_STATS.txt"
$python = "<HOME>\.dsh\dsh-runtimes\dsh-primary-runtime\dependencies\python\python.exe"

function Count-Pat([string]$p) {
    if (-not (Test-Path $log)) { return 0 }
    return (Select-String -Path $log -Pattern $p -AllMatches -ErrorAction SilentlyContinue).Matches.Count
}

function Adb([string]$cmd) { return (& $adb shell $cmd 2>&1) -join "`n" }

$startOk   = Count-Pat "boot: ROOT \+ MAGISK ready"
$startFail = Count-Pat "boot: FAILED to obtain root"
$resolved  = 0
$deadline  = (Get-Date).AddMinutes($TimeoutMin)
Add-Content -Path $out -Value ("=== autoroot multi-round test started {0} (rounds={1}) ===" -f (Get-Date -Format "yyyy-MM-dd HH:mm:ss"), $Rounds) -Encoding UTF8

while ($resolved -lt $Rounds -and (Get-Date) -lt $deadline) {
    $okNow   = Count-Pat "boot: ROOT \+ MAGISK ready"
    $failNow = Count-Pat "boot: FAILED to obtain root"
    $resolved = ($okNow - $startOk) + ($failNow - $startFail)
    if ($resolved -ge $Rounds) { break }

    # A watcher cycle is in flight when there is a "new boot detected" without
    # a matching result line yet.  Approximate with line-order: check whether
    # the last boot marker is after the last result marker.
    $lines = Get-Content $log -Encoding UTF8
    $lastBoot = ($lines | Select-String "new boot detected" | Select-Object -Last 1).LineNumber
    $lastRes  = ($lines | Select-String "boot: ROOT \+ MAGISK ready|boot: FAILED" | Select-Object -Last 1).LineNumber
    $inFlight = ($lastBoot -and $lastBoot -gt $lastRes)

    if (-not $inFlight) {
        # watcher idle on a satisfied boot -> start the next cycle
        Write-Host ("[{0}] rebooting for round {1}/{2}" -f (Get-Date -Format "HH:mm:ss"), ($resolved + 1), $Rounds)
        & $adb reboot 2>&1 | Out-Null
        Start-Sleep -Seconds 20
        $deadlineBoot = (Get-Date).AddSeconds(300)
        while ((Get-Date) -lt $deadlineBoot) {
            if ((Adb "getprop sys.boot_completed").Trim() -eq "1") { break }
            Start-Sleep -Seconds 3
        }
        # give the watcher a moment to detect the new boot before polling again
        Start-Sleep -Seconds 45
    } else {
        Start-Sleep -Seconds 10
    }
}

$okEnd   = Count-Pat "boot: ROOT \+ MAGISK ready"
$failEnd = Count-Pat "boot: FAILED to obtain root"
Add-Content -Path $out -Value ("=== finished {0}: ok_delta={1} fail_delta={2} ===" -f (Get-Date -Format "yyyy-MM-dd HH:mm:ss"), ($okEnd - $startOk), ($failEnd - $startFail)) -Encoding UTF8
Add-Content -Path $out -Value "" -Encoding UTF8

# final stats: full log + the test window
$stats = & $python (Join-Path $ws "tools\autoroot_stats.py") 2>&1
Add-Content -Path $out -Value "--- full log stats ---" -Encoding UTF8
Add-Content -Path $out -Value ($stats -join "`n") -Encoding UTF8
Write-Host ($stats -join "`n")
