#!/system/bin/sh
# zygisk_stage_b.sh — Stage B: EBG two-pass Zygisk Next recipe on NOH + guard.
#
# Recipe (from WM-BT/IonStack-EBG 踩坑记录.md §4.2, adapted for NOH):
#   1. magisk --install-module zygisknext.zip  -> lands in modules_update/
#      (live Magisk only stages it) -> manually cp to modules/ -> rm disable
#   2. pass 1: magisk-adb/setup.sh up   (start magiskd)
#   3. magisk --sqlite ... zygisk=0      (must be written after magiskd is up)
#   4. pass 2: magisk-adb/setup.sh up   (post-fs-data starts zygiskd, restarts
#      zygote -> injection window; the Huawei risk point)
#   5. verify: module.prop self-check, zygote maps zygisk, zygiskd, .abort_msg
#
# Guard: zygisk_guard.sh check before install, arm before pass 2 (injecting
# setup), and the caller schedules `stable` after the boot stays healthy; two
# armed-but-never-stable boots auto-disable the module.
#
# Output: /data/local/tmp/stage_b.log
exec >> /data/local/tmp/stage_b.log 2>&1
echo ""
echo "===== stage B start $(date) ====="

M=/debug_ramdisk/magisk
MOD=/data/adb/modules/zygisksu
RDIR=/data/local/tmp/magisk-adb
GUARD=/data/local/tmp/zygisk_guard.sh
ZIP=/data/local/tmp/zygisknext-1.5.3.zip

echo "-- guard check --"
sh "$GUARD" check
grc=$?
echo "guard_check_rc=$grc"
if [ "$grc" -eq 3 ]; then
  echo "GUARD: zygisksu disabled after repeated failures; abort stage B"
  echo "===== stage B aborted (guard) ====="
  exit 9
fi

echo "-- ensure zygisknext.zip --"
if [ ! -f "$ZIP" ]; then
  echo "ERROR: missing $ZIP"
  exit 2
fi

echo "-- install module (if module.prop absent) --"
if [ ! -f "$MOD/module.prop" ]; then
  "$M" --install-module "$ZIP" 2>&1 | tail -3
  mkdir -p "$MOD"
  cp -rf /data/adb/modules_update/zygisksu/. "$MOD/" 2>&1 | tail -2
fi
rm -f "$MOD/disable"
echo "module.prop:"; tail -3 "$MOD/module.prop" 2>/dev/null
echo "zygiskd bins: $(ls "$MOD/bin" 2>/dev/null | tr '\n' ' ')"

echo "-- guard arm (before injecting setup) --"
sh "$GUARD" arm

echo "-- pass 1: setup up (start magiskd) --"
FORCE=1 sh "$RDIR/setup.sh" up 2>&1 | tail -6
echo "pass1_rc=$?"
sleep 2

echo "-- sqlite zygisk=0 (after magiskd up) --"
"$M" --sqlite "INSERT OR REPLACE INTO settings(key,value) VALUES('zygisk',0)" 2>&1
echo "sqlite_rc=$?"
"$M" --sqlite "SELECT key,value FROM settings" 2>&1 | head -6

echo "-- pass 2: setup up (zygiskd + zygote restart -> injection) --"
FORCE=1 sh "$RDIR/setup.sh" up 2>&1 | tail -6
echo "pass2_rc=$?"
sleep 5

echo "-- verify --"
echo "boot_completed=$(getprop sys.boot_completed) uptime=$(cut -d' ' -f1 /proc/uptime)"
echo "module self-check (tail):"; tail -2 /data/adb/modules/zygisksu/module.prop 2>/dev/null
echo "abort_msg=$(cat /data/adb/zygisksu/.abort_msg 2>/dev/null)"
echo "zygiskd=$(pidof zygiskd 2>/dev/null)"
ZP=$(pidof zygote64 2>/dev/null | awk '{print $1}')
echo "zygote64=$ZP"
if [ -n "$ZP" ]; then
  echo "zygote_maps_zygisk=$(grep -c zygisk /proc/$ZP/maps 2>/dev/null)"
  grep zygisk /proc/$ZP/maps 2>/dev/null | head -3
fi
echo "settings_zygisk=$("$M" --sqlite "SELECT value FROM settings WHERE key='zygisk'" 2>/dev/null)"
echo "===== stage B done ====="
