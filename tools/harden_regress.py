#!/usr/bin/env python3
"""Intersect: lines our working tree deleted vs HEAD  x  lines added by hardening commits.
Any intersection = our NOH edits removed a hardening line -> potential regression.
"""
import os, re, subprocess, sys

REPO = r"<WORKSPACE>\IonStack-HW"
D = r"<WORKSPACE>\NOH-Probe\ionstack-hw"

def git(*args):
    return subprocess.run(["git", "-C", REPO] + list(args),
                          capture_output=True, text=True, errors="replace").stdout

def commit_added(path):
    out = set()
    cur = ""
    for line in open(path, encoding="utf-8", errors="replace"):
        if line.startswith("diff --git"):
            cur = line.strip()
            continue
        if line.startswith("+") and not line.startswith("+++"):
            s = line[1:].strip()
            if len(s) >= 12 and not s.startswith(("/*", "*", "//")):
                out.add(s)
    return out

# Deletions introduced by our working tree relative to HEAD (code files only)
local_del = set()
diff = git("diff", "--unified=0", "--", "src")
for line in diff.splitlines():
    if line.startswith("-") and not line.startswith("---"):
        s = line[1:].strip()
        if len(s) >= 12:
            local_del.add(s)

print(f"our working-tree deletions (code): {len(local_del)}")
hits = []
for c in ("44a4247", "c3c3394", "3521574"):
    added = commit_added(os.path.join(D, c + ".diff"))
    inter = added & local_del
    # ignore doc/opt lines and pure WLZ constants
    inter = {s for s in inter if not re.search(r"0x[0-9a-fA-F]{6,}", s)}
    print(f"{c}: added={len(added)}  intersect_with_our_deletions={len(inter)}")
    for s in sorted(inter)[:12]:
        print("   !", s[:150])
        hits.append((c, s))

print(f"\nTOTAL potential regressions: {len(hits)}")