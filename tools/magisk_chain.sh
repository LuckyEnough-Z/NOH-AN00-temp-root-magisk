#!/system/bin/sh
# magisk_chain.sh -- bring up Magisk live install on a rooted+permissive NOH device
RDIR=/data/local/tmp/magisk-adb
M=/debug_ramdisk/magisk
DB=/data/adb/magisk.db
log() { echo "$*"; }
log "== magisk_chain start $(date) =="
# --- LSPosed stack helpers (Zygisk Next + Vector) -------------------------
# The zygisksu module is started by `magisk --post-fs-data` inside setup; the
# Vector daemon (vectord) has a service.sh that live-Magisk does not run, so we
# start it ourselves. guard.sh arms before the injecting setup and marks the
# boot stable after surviving the injection window.
start_vectord() {
  if [ -f /data/adb/modules/zygisk_vector/service.sh ]; then
    if ! pidof vectord >/dev/null 2>&1; then
      ( cd /data/adb/modules/zygisk_vector; nohup sh ./service.sh >/dev/null 2>&1 & )
      sleep 2
      log "vector: daemon started (vectord=$(pidof vectord 2>/dev/null))"
    else
      log "vector: daemon already running (vectord=$(pidof vectord 2>/dev/null))"
    fi
  fi
}
schedule_stable() {
  if { [ -f /data/adb/modules/zygisksu/module.prop ] || [ -f /data/adb/modules/zygisk_vector/module.prop ]; } && [ -x /data/local/tmp/zygisk_guard.sh ]; then
    ZP=$(pidof zygote64 2>/dev/null | awk '{print $1}')
    if [ -n "$ZP" ] && grep -q zygisk /proc/$ZP/maps 2>/dev/null; then
      log "zygisk: libzygisk present in zygote64 maps, scheduling stable mark in 120s"
      ( sleep 120; if [ "$(getprop sys.boot_completed)" = "1" ] && pidof magiskd >/dev/null 2>&1; then sh /data/local/tmp/zygisk_guard.sh stable; else log "zygisk: boot not healthy, skip stable mark"; fi ) &
    fi
  fi
}
# Zygisk experiment guard: may disable the zygisksu/zygisk_vector modules after
# repeated armed-but-never-stable boots (see tools/zygisk_guard.sh).
if [ -x /data/local/tmp/zygisk_guard.sh ]; then
  sh /data/local/tmp/zygisk_guard.sh check
  log "zygisk_guard check rc=$?"
  if [ -f /data/adb/modules/zygisksu/module.prop ] || [ -f /data/adb/modules/zygisk_vector/module.prop ]; then
    sh /data/local/tmp/zygisk_guard.sh arm
    log "zygisk_guard armed (zygisk/vector module present)"
  fi
fi
_ru=$(id -u 2>/dev/null)
if [ "$_ru" != "0" ]; then
  log "!! magisk_chain NOT ROOT (uid=$_ru); aborting"
  exit 3
fi
log "running as uid 0"
if [ -f "$DB" ] && [ -x "$M" ]; then
    "$M" --sqlite "INSERT OR REPLACE INTO settings (key,value) VALUES('zygisk',0)" 2>/dev/null && log "zygisk=0"
fi
if pidof magiskd >/dev/null 2>&1 && [ -x "$M" ]; then
    if "$M" -v >/dev/null 2>&1; then
        log "magiskd already running: $("$M" -v)"
        log "su: $("$M" su -c id 2>&1 | head -1)"
        start_vectord
        schedule_stable
        log "== magisk_chain done =="
        exit 0
    fi
fi
killall -9 magiskd 2>/dev/null
killall -9 magisk 2>/dev/null
sleep 1
umount -l /debug_ramdisk 2>/dev/null
umount -l /debug_ramdisk 2>/dev/null
if [ ! -x "$RDIR/busybox" ] || [ ! -x "$RDIR/magisk" ]; then
    log "!! payload missing in $RDIR"
    exit 2
fi
FORCE=1 sh "$RDIR/setup.sh" up > /data/local/tmp/magisk-up.log 2>&1
log "setup rc=$?"
tail -5 /data/local/tmp/magisk-up.log
n=0
while [ $n -lt 30 ]; do
    if pidof magiskd >/dev/null 2>&1 && [ -x "$M" ]; then break; fi
    sleep 1
    n=$((n+1))
done
log "magiskd: $(pidof magiskd)"
log "version: $("$M" -v 2>&1)"
log "su: $("$M" su -c id 2>&1 | head -1)"
start_vectord
schedule_stable
log "== magisk_chain done =="
