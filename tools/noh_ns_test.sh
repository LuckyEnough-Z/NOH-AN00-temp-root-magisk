#!/system/bin/sh
# noh_ns_test.sh -- does a live Magisk module mount propagate into the
# mount namespaces of already-running processes (system_server/init)?
exec >> /data/local/tmp/ns_test.log 2>&1
echo ""
echo "===== module namespace test $(date) ====="
M=/debug_ramdisk/magisk

SS=$(pidof system_server 2>/dev/null | awk '{print $1}')
echo "system_server=$SS"
echo "-- baseline: shell hosts --"
head -2 /system/etc/hosts | tr '\n' '|'; echo
echo "-- baseline: /system/etc mounts in system_server mountinfo --"
grep -E ' /system/etc' /proc/$SS/mountinfo 2>/dev/null | head -3
echo "-- baseline: shell sees marker? --"
cat /system/etc/noh_marker.txt 2>&1 | head -1

echo "-- install module --"
$M --install-module /data/local/tmp/noh_overlay_test.zip 2>&1 | tail -4
echo "install rc=$?"
ls -la /data/adb/modules/noh_overlay_test 2>/dev/null | head -4

echo "-- activate via post-fs-data (live, no reboot) --"
$M --post-fs-data 2>&1 | tail -3
echo "postfs rc=$?"
sleep 2

echo "-- shell (new process) view --"
echo "shell_marker=$(cat /system/etc/noh_marker.txt 2>/dev/null | head -1)"
echo "shell_hosts=$(head -1 /system/etc/hosts 2>/dev/null)"
grep -E ' /system/etc' /proc/self/mountinfo | head -4

echo "-- system_server (pre-existing) namespace view --"
SS=$(pidof system_server 2>/dev/null | awk '{print $1}')
echo "ss=$SS"
echo "ss_mountinfo:"
grep -E ' /system/etc|noh' /proc/$SS/mountinfo 2>/dev/null | head -6
echo "ss_root_marker=$(cat /proc/$SS/root/system/etc/noh_marker.txt 2>/dev/null | head -1)"
echo "ss_root_hosts=$(head -1 /proc/$SS/root/system/etc/hosts 2>/dev/null)"
echo "init_root_marker=$(cat /proc/1/root/system/etc/noh_marker.txt 2>/dev/null | head -1)"
echo "init_root_hosts=$(head -1 /proc/1/root/system/etc/hosts 2>/dev/null)"

echo "-- shell own namespace mountinfo (for reference) --"
grep -E ' /system/etc' /proc/self/mountinfo | head -4

echo "===== verdict inputs ====="
SM=$(cat /system/etc/noh_marker.txt 2>/dev/null | head -1)
SMR=$(cat /proc/$SS/root/system/etc/noh_marker.txt 2>/dev/null | head -1)
IMR=$(cat /proc/1/root/system/etc/noh_marker.txt 2>/dev/null | head -1)
echo "shell_marker='$SM' ss_root_marker='$SMR' init_root_marker='$IMR'"
if [ "$SM" = "noh-overlay-marker-v1" ]; then echo "SHELL_SEES_OVERLAY=YES"; else echo "SHELL_SEES_OVERLAY=NO"; fi
if [ "$SMR" = "noh-overlay-marker-v1" ]; then echo "SYSTEM_SERVER_SEES_OVERLAY=YES"; else echo "SYSTEM_SERVER_SEES_OVERLAY=NO"; fi
if [ "$IMR" = "noh-overlay-marker-v1" ]; then echo "INIT_SEES_OVERLAY=YES"; else echo "INIT_SEES_OVERLAY=NO"; fi
echo "===== done ====="