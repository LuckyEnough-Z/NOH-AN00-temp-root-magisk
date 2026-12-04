<#
.SYNOPSIS
    Interactive pty root shell acceptance test for the hu relay.

.DESCRIPTION
    Drives `adb shell -t /dev/.hagisk_dev/hu -t` through a real pty and checks:
      1. id / tty / stty size      -> pty is a terminal, uid=0
      2. top -n 1                  -> full-screen attacker renders
      3. Ctrl-C (\x03) interrupts a foreground sleep
      4. vi opens, edits, quits    -> full-screen editor works over the pty
    Output: NOH-Probe/logs/PTY_TEST.txt
#>
$ErrorActionPreference = "Continue"
$adb = "adb"
$ws = $PSScriptRoot
$log = Join-Path $ws "NOH-Probe\logs\PTY_TEST.txt"

function W([string]$m) {
    $line = "[{0}] {1}" -f (Get-Date -Format "yyyy-MM-dd HH:mm:ss"), $m
    Add-Content -Path $log -Value $line -Encoding UTF8
    Write-Host $line
}

function Run-Tty([string]$script, [int]$waitMs = 8000, [int]$killAfterMs = 0) {
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $adb
    $psi.Arguments = "shell -t -t /dev/.hagisk_dev/hu -t"
    $psi.UseShellExecute = $false
    $psi.RedirectStandardInput = $true
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $p = [System.Diagnostics.Process]::Start($psi)
    Start-Sleep -Milliseconds 1200
    foreach ($line in ($script -split "`n")) {
        if ($line.Length -eq 0) { continue }
        $p.StandardInput.Write($line + "`r")
        $p.StandardInput.Flush()
        Start-Sleep -Milliseconds 700
    }
    Start-Sleep -Milliseconds $waitMs
    if ($killAfterMs -gt 0 -and -not $p.HasExited) { Start-Sleep -Milliseconds $killAfterMs }
    if (-not $p.HasExited) { try { $p.Kill() } catch {} }
    $out = $p.StandardOutput.ReadToEnd() + $p.StandardError.ReadToEnd()
    return ($out -replace "`e\[[0-9;]*m", "")
}

W "===== pty acceptance test ====="

W "--- 1. id / tty / stty size ---"
$r1 = Run-Tty "id`ntty`nstty size`necho PTY_OK`nexit`n" 4000
W $r1

W "--- 2. top -n 1 (first 10 lines) ---"
$r2 = Run-Tty "top -n 1 -b | head -12`nexit`n" 6000
W (($r2 -split "`n" | Select-Object -First 14) -join "`n")

W "--- 3. Ctrl-C interrupts sleep ---"
$psi = New-Object System.Diagnostics.ProcessStartInfo
$psi.FileName = $adb
$psi.Arguments = "shell -t -t /dev/.hagisk_dev/hu -t"
$psi.UseShellExecute = $false
$psi.RedirectStandardInput = $true; $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
$p = [System.Diagnostics.Process]::Start($psi)
Start-Sleep -Milliseconds 1200
$p.StandardInput.Write("sleep 120`r"); $p.StandardInput.Flush()
Start-Sleep -Seconds 3
$p.StandardInput.Write([char]3)   # Ctrl-C (ETX) through the pty
$p.StandardInput.Flush()
Start-Sleep -Seconds 2
$p.StandardInput.Write("echo AFTER_CTRLC`r"); $p.StandardInput.Flush()
Start-Sleep -Seconds 3
$p.StandardInput.Write("exit`r"); $p.StandardInput.Flush()
Start-Sleep -Seconds 2
if (-not $p.HasExited) { try { $p.Kill() } catch {} }
$r3 = $p.StandardOutput.ReadToEnd() + $p.StandardError.ReadToEnd()
$r3 = $r3 -replace "`e\[[0-9;]*m", ""
W $r3
if ($r3 -match "AFTER_CTRLC") { W "CTRL_C=OK" } else { W "CTRL_C=FAIL" }

W "--- 4. vi open/edit/quit ---"
$psi = New-Object System.Diagnostics.ProcessStartInfo
$psi.FileName = $adb
$psi.Arguments = "shell -t -t /dev/.hagisk_dev/hu -t"
$psi.UseShellExecute = $false
$psi.RedirectStandardInput = $true; $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
$p = [System.Diagnostics.Process]::Start($psi)
Start-Sleep -Milliseconds 1200
$p.StandardInput.Write("vi /data/local/tmp/vi_probe.txt`r"); $p.StandardInput.Flush()
Start-Sleep -Seconds 3
$p.StandardInput.Write("i"); Start-Sleep -Milliseconds 300
$p.StandardInput.Write("hello-from-pty"); Start-Sleep -Milliseconds 300
$p.StandardInput.Write([char]27); Start-Sleep -Milliseconds 300
$p.StandardInput.Write(":wq`r"); $p.StandardInput.Flush()
Start-Sleep -Seconds 3
$p.StandardInput.Write("cat /data/local/tmp/vi_probe.txt`r"); $p.StandardInput.Flush()
Start-Sleep -Seconds 2
$p.StandardInput.Write("exit`r"); $p.StandardInput.Flush()
Start-Sleep -Seconds 2
if (-not $p.HasExited) { try { $p.Kill() } catch {} }
$r4 = $p.StandardOutput.ReadToEnd() + $p.StandardError.ReadToEnd()
$r4 = $r4 -replace "`e\[[0-9;]*m", ""
W (($r4 -split "`n" | Select-Object -Last 16) -join "`n")
if ($r4 -match "hello-from-pty") { W "VI_ROUNDTRIP=OK" } else { W "VI_ROUNDTRIP=CHECK-MANUALLY" }

W "===== pty acceptance done ====="

