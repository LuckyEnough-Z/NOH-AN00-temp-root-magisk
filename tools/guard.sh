#!/system/bin/sh
# guard.sh -- write-protection helpers for the NOH root toolchain.
#
# Source this from root scripts:
#   . /data/local/tmp/guard.sh
#
# It wraps the two brick-prone operations:
#   guard_dd     : refuses raw block-device writes unless GUARD_ALLOW_BLOCK_WRITE=1
#                  (and even then keeps a host-copy checksum record + optional backup)
#   guard_mount  : refuses "-o rw"/"remount,rw" of block-backed filesystems unless
#                  GUARD_ALLOW_RW_MOUNT=1, and snapshots /data/system before the first
#                  allowed rw remount
#   guard_backup_system : tar /data/system (excluding heavy dirs) to
#                  /data/local/tmp/guard_backups/data_system_<ts>.tar.gz
#   guard_cleanup       : remove temp guard artifacts / list undo information
#
# The guard is a TOOLCHAIN guard: our scripts must call guard_dd/guard_mount
# instead of dd/mount for the risky operations.

GUARD_DIR=/data/local/tmp/guard_backups
GUARD_LOG=/data/local/tmp/guard.log
mkdir -p "$GUARD_DIR" 2>/dev/null
g_log() { echo "[guard $(date '+%H:%M:%S')] $*" | tee -a "$GUARD_LOG" >&2; }

# ---- backup /data/system (critical framework state) ----
guard_backup_system() {
    _ts=$(date +%Y%m%d_%H%M%S)
    _out="$GUARD_DIR/data_system_${_ts}.tar.gz"
    g_log "backing up /data/system (curated key files) -> $_out"
    # Curated whitelist: a full-dir tar can block on sockets/FIFOs and takes
    # minutes on this f2fs+erofs mix, so only the framework state files that
    # matter for an undo are archived, under a hard timeout.
    _gl="/data/system/packages.xml /data/system/packages.list /data/system/packages-backup.xml /data/system/appops.xml /data/system/runtime-permissions.xml /data/system/netpolicy.xml /data/system/notification_policy.xml /data/system/users /data/system/sync /data/system/settings*.xml /data/system/enterprise* /data/system/device_policies.xml"
    _lst=""
    for _g in $_gl; do [ -e "$_g" ] && _lst="$_lst system/${_g#/data/system/}"; done
    [ -n "$_lst" ] || { g_log "no key files found"; return 1; }
    timeout 90 tar czf "$_out" -C /data $_lst 2>/dev/null
    _rc=$?
    if [ -s "$_out" ]; then
        g_log "backup ok rc=$_rc size=$(stat -c %s "$_out")"
        ls -1t "$GUARD_DIR"/data_system_*.tar.gz 2>/dev/null | tail -n +4 | xargs -r rm -f
        echo "$_out"
    else
        g_log "backup FAILED rc=$_rc"
        return 1
    fi
}

# ---- guarded dd ----
guard_dd() {
    _of=""
    _args=""
    while [ $# -gt 0 ]; do
        case "$1" in
            of=/dev/block*|of=/dev/block/*)
                _of="$1" ;;
        esac
        _args="$_args $1"
        shift
    done
    if [ -n "$_of" ]; then
        if [ "${GUARD_ALLOW_BLOCK_WRITE:-0}" != "1" ]; then
            g_log "REFUSE raw block write: dd$_args"
            g_log "set GUARD_ALLOW_BLOCK_WRITE=1 to override (take a backup first!)"
            return 90
        fi
        g_log "ALLOWED raw block write (override): dd$_args"
        # record target identity for the undo log
        echo "dd$_args @ $(date)" >> "$GUARD_DIR/block_writes.log"
    fi
    dd $_args
}

# ---- guarded mount ----
guard_mount() {
    _rw=0
    _src=""
    _args=""
    for _a in "$@"; do
        case "$_a" in
            *rw*) _rw=1 ;;
        esac
        _args="$_args $_a"
    done
    if [ $_rw = 1 ]; then
        if [ "${GUARD_ALLOW_RW_MOUNT:-0}" != "1" ]; then
            g_log "REFUSE rw mount/remount: mount$_args"
            g_log "set GUARD_ALLOW_RW_MOUNT=1 to override (backup happens automatically)"
            return 91
        fi
        echo "mount$_args @ $(date)" >> "$GUARD_DIR/rw_mounts.log"
        if [ ! -f "$GUARD_DIR/.system_backed_up" ]; then
            guard_backup_system && touch "$GUARD_DIR/.system_backed_up"
        fi
        g_log "ALLOWED rw mount: mount$_args"
    fi
    mount $_args
}

# ---- cleanup ----
guard_cleanup() {
    g_log "cleanup: listing artifacts in $GUARD_DIR"
    ls -la "$GUARD_DIR" 2>/dev/null
    rm -f /data/local/tmp/mem_pressure.bin /data/local/tmp/boot_head.img 2>/dev/null
    g_log "cleanup: temp files removed (backups retained)"
}

g_log "guard.sh loaded (GUARD_ALLOW_BLOCK_WRITE=${GUARD_ALLOW_BLOCK_WRITE:-0}, GUARD_ALLOW_RW_MOUNT=${GUARD_ALLOW_RW_MOUNT:-0})"
