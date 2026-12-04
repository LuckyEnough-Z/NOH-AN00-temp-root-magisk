<#
.SYNOPSIS
    Long-duration stability test for the temp-root + Magisk live install.

.DESCRIPTION
    Screen off (Doze), poll every 10 minutes:
      su -c 'id -u'          -> root channel / KEEP_PERM supervisor alive?
      pidof magiskd          -> magiskd alive (and pid stability)?
      su -c 'cat /proc/self/attr/current' -> root shell SELinux context
      exploit process table  -> runner/supervisor survivors
      MemAvailable           -> memory headroom
    At ~30 min and ~60 min inject memory pressure (dd 2 GB then free) to test
    whether LMKD reclaims the KEEP_PERM supervisor / root runner.

    Output: NOH-Probe/logs/STABILITY_TEST.txt
#>
param(
    [int]$Polls = 8,
    [int]$IntervalMin = 10
)

$ErrorActionPreference = "Continue"
$adb = "adb"
$ws = $PSScriptRoot
$log = Join-Path $ws "NOH-Probe\logs\STABILITY_TEST.txt"

function Adb([string]$cmd) {
    return ((& $adb shell $cmd 2>&1) | ForEach-Object { ($_ -replace "`e\[[0-9;]*m", "").TrimEnd() }) -join "`n"
}
function W([string]$m) {
    $line = "[{0}] {1}" -f (Get-Date -Format "yyyy-MM-dd HH:mm:ss"), $m
    Add-Content -Path $log -Value $line -Encoding UTF8
    Write-Host $line
}

function Poll([int]$n) {
    $suId   = (Adb "/data/local/tmp/su -c 'id -u'").Trim()
    $ctx    = (Adb "/data/local/tmp/su -c 'cat /proc/self/attr/current'").Trim()
    $mkhd   = (Adb "pidof magiskd").Trim()
    $uid    = (Adb "id -u").Trim()
    $uptime = (Adb "cat /proc/uptime").Trim()
    $mem    = (Adb "grep -E 'MemAvailable|MemFree' /proc/meminfo").Trim()
    $procs  = (Adb "ps -A -o PID,USER,NAME 2>/dev/null | grep -E 'magiskd|\\[true\\]|^ *[0-9]+ +root +sh$' | head -6").Trim()
    $mv     = (Adb "/debug_ramdisk/magisk -v 2>/dev/null").Trim()
    W ("poll#{0} su_id='{1}' ctx='{2}' magiskd='{3}' magisk='{4}' shell_uid={5}" -f $n, $suId, $ctx, $mkhd, $mv, $uid)
    W ("        mem: {0}" -f (($mem -split "`n") -join " | "))
    W ("        uptime: {0}" -f $uptime)
    W ("        procs: {0}" -f (($procs -split "`n") -join " | "))
    return [pscustomobject]@{ SuOk=($suId -eq "0"); Magiskd=($mkhd.Length -gt 0) }
}

function Pressure([string]$tag, [int]$mb) {
    W ("pressure({0}): allocating {1} MB in /data/local/tmp" -f $tag, $mb)
    $r = Adb ("/data/local/tmp/su -c 'dd if=/dev/zero of=/data/local/tmp/mem_pressure.bin bs=1M count={0} conv=fsync 2>&1 | tail -2'" -f $mb)
    W ("pressure({0}) dd: {1}" -f $tag, ($r -split "`n")[-1])
    Start-Sleep -Seconds 30
    W ("pressure({0}) after-alloc: {1}" -f $tag, ((Adb "grep -E 'MemAvailable' /proc/meminfo").Trim()))
    Adb("/data/local/tmp/su -c 'rm -f /data/local/tmp/mem_pressure.bin'") | Out-Null
    Start-Sleep -Seconds 5
    W ("pressure({0}) file removed" -f $tag)
}

# ---------------------------------------------------------------------------
W "===== stability test start ====="
$init = Poll 0
if (-not $init.SuOk) { W "!! root channel not alive at start; aborting"; exit 1 }
W ("screen off / doze: " + (Adb "input keyevent KEYCODE_SLEEP; sleep 1; dumpsys power 2>/dev/null | grep -m1 mWakefulness="))

for ($i = 1; $i -le $Polls; $i++) {
    if ($i -eq 3) { Pressure "a" 2048 }
    if ($i -eq 6) { Pressure "b" 3072 }
    Start-Sleep -Seconds ($IntervalMin * 60)
    $p = Poll $i
    if (-not $p.Magiskd) { W ("!! poll#{0}: magiskd GONE" -f $i) }
    if (-not $p.SuOk) {
        W ("!! poll#{0}: root channel DOWN (retry once in 30s)" -f $i)
        Start-Sleep -Seconds 30
        $p2 = Poll ($i * 100)
        if ($p2.SuOk) { W "   recovered after retry" }
    }
}
W "===== stability test done ====="
