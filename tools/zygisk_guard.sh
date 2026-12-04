#!/system/bin/sh
# zygisk_guard.sh — boot-crash guard for the Zygisk/LSPosed experiments on NOH.
#
# Why: the Zygisk monitor restarts zygote with injected libzygisk; on Huawei
# HarmonyOS this can trip zygote's file-descriptor sanity check and reboot the
# device. Without a guard the autoroot chain would re-arm zygisk on every boot
# and could bootloop. The guard keeps a persistent state file and disables the
# zygisksu module + sets settings.zygisk=0 after 2 consecutive "armed but never
# confirmed stable" boots.
#
# State file: /data/local/tmp/zg_guard/state  (3 lines: boot_id, streak, phase)
#   phase: init | armed | stable | disabled
#
# Commands: check | arm | stable | status | disable
#
# Integration:
#   magisk_chain.sh start : sh zygisk_guard.sh check   (exit 3 => module disabled)
#   stage B runner        : sh zygisk_guard.sh arm  (before the injecting setup)
#   delayed (120s) hook   : sh zygisk_guard.sh stable (only if boot healthy)

G=/data/local/tmp/zg_guard
M=/debug_ramdisk/magisk
MOD=/data/adb/modules/zygisksu
STATE=$G/state
LOG=$G/log
mkdir -p "$G"
[ -f "$STATE" ] || printf 'init\n0\ninit\n' > "$STATE"

cmd=${1:-status}
cur_boot=$(cat /proc/sys/kernel/random/boot_id 2>/dev/null)
prev_boot=$(sed -n 1p "$STATE" 2>/dev/null)
streak=$(sed -n 2p "$STATE" 2>/dev/null)
phase=$(sed -n 3p "$STATE" 2>/dev/null)
case "$streak" in ''|*[!0-9]*) streak=0 ;; esac

log() { echo "[$(date '+%H:%M:%S')] $*" | tee -a "$LOG" >&2; }

write_state() { # $1 boot $2 streak $3 phase
  printf '%s\n%s\n%s\n' "$1" "$2" "$3" > "$STATE"
}

mod_present() { [ -f "$MOD/module.prop" ]; }

disable_mod() {
  if mod_present; then
    mkdir -p "$MOD"
    touch "$MOD/disable"
  fi
  # Also disable the Vector (Xposed) module: a zygote crash while Vector is
  # mounted is just as dangerous, and both are part of the same experiment.
  if [ -f /data/adb/modules/zygisk_vector/module.prop ]; then
    touch /data/adb/modules/zygisk_vector/disable 2>/dev/null
    log "GUARD_DISABLED: zygisk_vector module marked disable too"
  fi
  "$M" --sqlite "INSERT OR REPLACE INTO settings(key,value) VALUES('zygisk',0)" >/dev/null 2>&1
  write_state "$cur_boot" 0 disabled
  log "GUARD_DISABLED: zygisksu module marked disable, settings.zygisk=0, streak reset"
}

case "$cmd" in
  check)
    if mod_present; then
      # A previous boot was armed (injection attempted) but never reached the
      # stable marker => that boot probably died from the injection. Count it.
      if [ "$phase" = "armed" ] && [ "$prev_boot" != "$cur_boot" ]; then
        streak=$((streak + 1))
        log "CHECK: previous armed boot ($prev_boot) never became stable -> streak=$streak"
      fi
      if [ "$streak" -ge 2 ]; then
        disable_mod
        exit 3
      fi
      write_state "$cur_boot" "$streak" "$phase"
      log "CHECK: boot=$cur_boot streak=$streak phase=$phase module=yes"
    else
      write_state "$cur_boot" 0 init
      log "CHECK: boot=$cur_boot module=no (guard idle)"
    fi
    exit 0
    ;;
  arm)
    if ! mod_present; then
      log "ARM: skipped (no zygisksu module)"
      exit 0
    fi
    write_state "$cur_boot" "$streak" armed
    log "ARMED: boot=$cur_boot streak=$streak"
    ;;
  stable)
    write_state "$cur_boot" 0 stable
    log "STABLE: boot=$cur_boot (streak reset)"
    ;;
  disable)
    disable_mod
    ;;
  status)
    if mod_present; then mp=yes; else mp=no; fi
    log "STATUS: boot=$cur_boot prev=$prev_boot streak=$streak phase=$phase module=$mp"
    echo "state: $prev_boot $streak $phase"
    ZP=$(pidof zygote64 2>/dev/null | awk '{print $1}')
    if [ -n "$ZP" ]; then
      log "STATUS: zygote64=$ZP zygisk_maps=$(grep -c zygisk /proc/$ZP/maps 2>/dev/null)"
    fi
    AM=$(cat /data/adb/zygisksu/.abort_msg 2>/dev/null)
    log "STATUS: zygiskd=$(pidof zygiskd 2>/dev/null) abort_msg=$AM"
    ;;
  *)
    echo "usage: zygisk_guard.sh check|arm|stable|status|disable" >&2
    exit 2
    ;;
esac
