<#
.SYNOPSIS
    NOH-AN00 one-click recovery launcher (host side).

.DESCRIPTION
    Use this when the phone lost root (reboot / crash / Magisk gone) or when the
    PC was restarted and the autoroot watcher is not running.

    It is safe to run at any time:
      1. if an autoroot watcher is already running, it only prints status and
         exits (never starts a second watcher - two watchers would both run the
         exploit on the same boot)
      2. otherwise restarts the adb server, waits for the phone, verifies the
         device-side toolchain (pushes from the FINAL archive if missing) and
         starts the watcher, which re-roots and reinstalls Magisk live on every
         boot (~2-3 minutes each).

.PARAMETER Once
    Process a single boot then exit (passed through to autoroot.ps1).

.EXAMPLE
    powershell -NoProfile -ExecutionPolicy Bypass -File .\noh-recover.ps1
    powershell -NoProfile -ExecutionPolicy Bypass -File .\noh-recover.ps1 -Once
#>
param(
    [switch]$Once
)

$ErrorActionPreference = "Continue"
$ws   = $PSScriptRoot
$adb  = "adb"
$log  = Join-Path $ws "NOH-Probe\logs\autoroot.txt"
$final = Get-ChildItem (Join-Path $ws "NOH-Probe\backup") -Directory -Filter "FINAL_*" -ErrorAction SilentlyContinue |
         Sort-Object Name -Descending | Select-Object -First 1

function Say([string]$m) { Write-Host ("[{0}] {1}" -f (Get-Date -Format "HH:mm:ss"), $m) }

Say "=== NOH one-click recovery ==="

# --- 0. never start a second watcher -------------------------------------
$running = Get-CimInstance Win32_Process -ErrorAction SilentlyContinue |
           Where-Object { $_.CommandLine -and $_.CommandLine -match 'autoroot\.ps1' -and $_.ProcessId -ne $PID }
if ($running) {
    Say "watcher already running (pid=$($running.ProcessId -join ',')) - nothing to start."
    Say "log tail ($log):"
    if (Test-Path $log) { Get-Content $log -Encoding UTF8 | Select-Object -Last 8 | ForEach-Object { Write-Host "  $_" } }
    exit 0
}

# --- 1. adb server + device ----------------------------------------------
Say "restarting adb server"
& $adb kill-server  2>&1 | Out-Null
& $adb start-server 2>&1 | Out-Null
Start-Sleep -Seconds 2
$deadline = (Get-Date).AddMinutes(3)
$online = $false
while ((Get-Date) -lt $deadline) {
    if (& $adb devices 2>&1 | Select-String "device$") { $online = $true; break }
    Start-Sleep -Seconds 2
}
if (-not $online) { Say "!! phone not online over adb; connect USB / enable USB debugging, then re-run."; exit 1 }
$boot = ((& $adb shell getprop sys.boot_completed 2>&1) -join "").Trim()
Say "device online (boot_completed=$boot)"

# --- 2. device-side toolchain check (restore from FINAL archive if needed) --
$need = @(
    @("/data/local/tmp/cve.so",      (Join-Path $final.FullName "bin\cve.so")),
    @("/data/local/tmp/trace_dump",  (Join-Path $final.FullName "bin\trace_dump")),
    @("/data/local/tmp/su",          (Join-Path $final.FullName "bin\su")),
    @("/data/local/tmp/hu",          (Join-Path $final.FullName "bin\hu")),
    @("/data/local/tmp/guard.sh",    (Join-Path $final.FullName "bin\guard.sh")),
    @("/data/local/tmp/magisk_chain.sh", (Join-Path $final.FullName "bin\magisk_chain.sh"))
)
foreach ($n in $need) {
    $devPath = $n[0]; $localPath = $n[1]
    $present = ((& $adb shell "ls $devPath 2>/dev/null" 2>&1) -join "")
    if ($present -notmatch [regex]::Escape((Split-Path $devPath -Leaf))) {
        if (Test-Path $localPath) {
            Say "push missing $devPath"
            & $adb push $localPath $devPath 2>&1 | Out-Null
            & $adb shell "chmod 755 $devPath; sync" 2>&1 | Out-Null
        } else {
            Say "!! $devPath missing and no local copy at $localPath"
        }
    }
}

# --- 3. start watcher -----------------------------------------------------
$args = @("-NoProfile", "-ExecutionPolicy", "Bypass", "-File", (Join-Path $ws "autoroot.ps1"), "-AutoRebootOnFail")
if ($Once) { $args += "-Once" }
Say "starting watcher: autoroot.ps1 -AutoRebootOnFail$(if($Once){' -Once'})"
& powershell @args
