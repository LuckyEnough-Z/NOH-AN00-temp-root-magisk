#!/usr/bin/env python3
"""Parse NOH autoroot.txt into per-boot success/timing statistics."""
import re, sys, os
from datetime import datetime

WS = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
LOG = os.path.join(WS, "NOH-Probe", "logs", "autoroot.txt")

TS = re.compile(r"^\[(\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2})\]\s*(.*)$")

def ts(s):
    return datetime.strptime(s, "%Y-%m-%d %H:%M:%S")

def main():
    path = sys.argv[1] if len(sys.argv) > 1 else LOG
    boots = []
    cur = None
    for line in open(path, encoding="utf-8", errors="replace"):
        m = TS.match(line.strip())
        if not m:
            continue
        t, msg = ts(m.group(1)), m.group(2)
        if msg.startswith("new boot detected") or msg.startswith("boot detected: boot_id="):
            if cur:
                boots.append(cur)
            cur = {"start": t, "boot": msg, "root": None, "magisk": None, "fail": None}
            continue
        if cur is None:
            continue
        if msg.startswith("exploit: ROOT CONFIRMED"):
            cur["root"] = t
        elif msg.startswith("boot: ROOT + MAGISK ready"):
            cur["magisk"] = t
        elif msg.startswith("boot: FAILED to obtain root"):
            cur["fail"] = t
    if cur:
        boots.append(cur)

    print(f"{'#':>3} {'start':>19} {'root(s)':>8} {'magisk(s)':>9}  result")
    ok = fail = unresolved = 0
    root_times, total_times = [], []
    for i, b in enumerate(boots, 1):
        if b["magisk"]:
            rt = (b["root"] - b["start"]).total_seconds() if b["root"] else -1
            mt = (b["magisk"] - b["start"]).total_seconds()
            root_times.append(rt); total_times.append(mt)
            ok += 1
            print(f"{i:>3} {b['start']:%Y-%m-%d %H:%M:%S} {rt:>8.0f} {mt:>9.0f}  OK")
        elif b["fail"]:
            fail += 1
            print(f"{i:>3} {b['start']:%Y-%m-%d %H:%M:%S} {'-':>8} {'-':>9}  FAIL")
        else:
            unresolved += 1
            print(f"{i:>3} {b['start']:%Y-%m-%d %H:%M:%S} {'-':>8} {'-':>9}  (no result/old-format)")

    print()
    total = ok + fail
    print(f"boots={len(boots)} resolved={total} ok={ok} fail={fail} unresolved={unresolved}")
    if total:
        print(f"success_rate={ok/total*100:.0f}%")
    if root_times:
        import statistics
        print(f"root_time_s: min={min(root_times):.0f} median={statistics.median(root_times):.0f} max={max(root_times):.0f}")
        print(f"total_time_s: min={min(total_times):.0f} median={statistics.median(total_times):.0f} max={max(total_times):.0f}")

if __name__ == "__main__":
    main()