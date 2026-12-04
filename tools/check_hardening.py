#!/usr/bin/env python3
"""Check whether the device-independent logic added by given IonStack-HW
commits is still present anywhere in the current working tree.

Usage: python check_hardening.py <commit.diff> [<commit.diff> ...]
"""
import os, re, sys

WS = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SRC = os.path.join(WS, "IonStack-HW", "src")

def load_tree():
    texts = {}
    for root, dirs, files in os.walk(SRC):
        dirs[:] = [d for d in dirs if d not in (".git", "build")]
        for f in files:
            if not f.endswith((".c", ".h", ".S")):
                continue
            p = os.path.join(root, f)
            try:
                texts[p] = open(p, encoding="utf-8", errors="replace").read()
            except OSError:
                pass
    return texts

def is_interesting(line):
    s = line.strip()
    if len(s) < 18:
        return False
    if s.startswith(("/*", "*", "//", "#", "|", "---", "+++")):
        return False
    # skip pure WLZ offset/address constants and include lines
    if re.search(r"0x[0-9a-fA-F]{4,}", s) and "OFF" in s:
        return False
    return True

def main():
    tree = load_tree()
    total = 0
    missing = 0
    for diff_path in sys.argv[1:]:
        file = "" ; added = []
        for raw in open(diff_path, encoding="utf-8", errors="replace"):
            if raw.startswith("diff --git"):
                m = re.match(r"diff --git a/(\S+) b/(\S+)", raw)
                if m:
                    file = m.group(2)
                continue
            if raw.startswith("+++") or raw.startswith("---"):
                continue
            if raw.startswith("+"):
                line = raw[1:].strip()
                if is_interesting(line):
                    added.append(line)
        print(f"\n=== {os.path.basename(diff_path)}: {len(added)} interesting added lines ===")
        miss = []
        for line in added:
            text = line.strip()
            found = any(text in t for t in tree.values())
            total += 1
            if not found:
                missing += 1
                miss.append(text)
        if not miss:
            print("  all present in working tree")
        else:
            print(f"  MISSING {len(miss)}/{len(added)}:")
            for m in miss[:25]:
                print("   -", m[:150])
    print(f"\nTOTAL: {total} lines checked, {missing} not found")

if __name__ == "__main__":
    main()