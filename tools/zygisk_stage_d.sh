#!/system/bin/sh
# zygisk_stage_d.sh — Stage D: Vector (LSPosed successor) on top of Zygisk Next.
#
# Preconditions: stage B succeeded (zygisksu module injected into zygote, ZN
# self-check all green). Vector is a Zygisk module; its zygote lib is loaded by
# ZN on the next zygote start, and its daemon (vectord) must be started manually
# because live Magisk never runs module service.sh.
#
# Steps:
#   1. guard arm (crash guard covers both zygisksu and zygisk_vector)
#   2. setup pass -> restart zygote -> ZN loads Vector's zygisk/arm64-v8a.so
#   3. start Vector daemon (service.sh -> vectord)
#   4. install manager.apk if absent, then verify via `cli status` / modules ls
#   5. verification output (vectord, zygote maps, framework status)
#
# Output: /data/local/tmp/stage_d.log
exec >> /data/local/tmp/stage_d.log 2>&1
echo ""
echo "===== stage D start $(date) ====="

M=/debug_ramdisk/magisk
VDIR=/data/adb/modules/zygisk_vector
GUARD=/data/local/tmp/zygisk_guard.sh

echo "-- modules --"; ls /data/adb/modules
echo "-- guard arm --"; sh "$GUARD" arm

echo "-- setup pass: restart zygote so ZN loads Vector libs --"
FORCE=1 sh /data/local/tmp/magisk-adb/setup.sh up 2>&1 | tail -5
sleep 2
i=0
while [ $i -lt 60 ]; do
  sleep 2; i=$((i+1))
  [ "$(getprop sys.boot_completed)" = "1" ] && break
done
echo "boot_completed=$(getprop sys.boot_completed) waited=$((i*2))s"
sleep 3

echo "-- start Vector daemon --"
if ! pidof vectord >/dev/null 2>&1; then
  ( cd "$VDIR" && nohup sh ./service.sh >/dev/null 2>&1 & )
  sleep 10
fi

echo "-- install manager.apk (if absent) --"
if ! pm list packages 2>/dev/null | grep -q org.matrix.vector.manager; then
  cp "$VDIR/manager.apk" /data/local/tmp/vector-manager.apk 2>/dev/null
  pm install -r -g /data/local/tmp/vector-manager.apk 2>&1 | tail -2
fi

echo "-- verify --"
echo "vectord=$(pidof vectord 2>/dev/null)"
ZP=$(pidof zygote64 2>/dev/null | awk '{print $1}')
echo "zygote64=$ZP zygote_maps_vector=$(grep -c vector /proc/$ZP/maps 2>/dev/null) zygote_maps_zygisk=$(grep -c zygisk /proc/$ZP/maps 2>/dev/null)"
echo "manager=$(pm list packages 2>/dev/null | grep -iE 'vector' | tr '\n' ' ')"
cd "$VDIR" && sh ./cli --json status 2>&1 | head -12
echo "stage_d_guard:"; sh "$GUARD" status 2>&1 | tail -3
echo "===== stage D done ====="
