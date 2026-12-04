#!/system/bin/sh
# guard_test.sh -- verify the write-protection guard refuses brick-prone ops.
. /data/local/tmp/guard.sh
echo "===== guard test $(date) ====="
echo "-- 1. guard_dd to raw block device (expect REFUSE rc=90) --"
guard_dd if=/dev/zero of=/dev/block/by-name/boot bs=1 count=1
echo "rc=$?"
echo "-- 2. guard_dd override, zero-length (expect ALLOW rc=0, no data written) --"
GUARD_ALLOW_BLOCK_WRITE=1 guard_dd if=/dev/zero of=/dev/block/by-name/boot bs=0 count=0
echo "rc=$?"
echo "-- 3. guard_mount -o rw remount (expect REFUSE rc=91) --"
guard_mount -o rw,remount /
echo "rc=$?"
echo "-- 4. guard_mount ro tmpfs (non-rw, allowed) --"
mkdir -p /data/local/tmp/gtest 2>/dev/null
guard_mount -t tmpfs -o ro tmpfs /data/local/tmp/gtest 2>&1; echo "rc=$?"
umount /data/local/tmp/gtest 2>/dev/null; rmdir /data/local/tmp/gtest 2>/dev/null
echo "-- 5. guard_backup_system --"
guard_backup_system
echo "backup_rc=$?"
echo "-- 6. guard_cleanup --"
guard_cleanup
echo "===== guard test done ====="
