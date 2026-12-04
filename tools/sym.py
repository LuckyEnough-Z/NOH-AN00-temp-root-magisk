#!/usr/bin/env python3
"""Ground-truth kernel symbol lookup for NOH-AN00.

Source: NOH-Probe/dumps/kallsyms_full.txt - a runtime /proc/kallsyms dump taken
through the CVE-2026-43499 root channel with kptr_restrict forced to 0.
The dump was taken in boot whose _text runtime address is recorded in
kallsyms_meta.txt (LINE 1).  Offsets printed here are relative to _text, so
they are valid for any KASLR slide of the same kernel build.

Usage:
  python sym.py _text                 # exact symbol -> type/addr/off
  python sym.py 0x36e4940             # offset -> nearest symbol(s)
  python sym.py --grep ashmem         # substring search
  python sym.py --diff                # compare with firmware nm table
"""
import os, re, sys

HERE = os.path.dirname(os.path.abspath(__file__))
WS = os.path.dirname(HERE)
DUMP = os.path.join(WS, "NOH-Probe", "dumps", "kallsyms_full.txt")
NM = os.path.join(WS, "NOH-firmware", "Image.nm.txt")
META = os.path.join(WS, "NOH-Probe", "dumps", "kallsyms_meta.txt")

def load_base():
    if os.path.exists(META):
        for line in open(META, encoding="ascii", errors="replace"):
            m = re.match(r"\s*base\s*=\s*0x([0-9a-fA-F]+)", line)
            if m:
                return int(m.group(1), 16)
    m = re.search(r"_text", open(DUMP, encoding="ascii", errors="replace").read(4096))
    raise SystemExit("kallsyms_meta.txt missing: write  base = 0x<runtime _text>")

def load_dump():
    syms = []
    for line in open(DUMP, encoding="ascii", errors="replace"):
        p = line.split()
        if len(p) == 3:
            try:
                syms.append((p[2], p[1], int(p[0], 16)))
            except ValueError:
                pass
    return syms

def load_nm():
    """Return {name: offset_from_nm_text} for the firmware Image.nm.txt."""
    raw = {}
    if os.path.exists(NM):
        for line in open(NM, encoding="ascii", errors="replace"):
            m = re.match(r"^\s*([0-9a-f]+)\s+\S\s+(\S+)\s*$", line)
            if m:
                raw.setdefault(m.group(2), int(m.group(1), 16))
    nmtext = raw.get("_text")
    if nmtext is None:
        return {}
    return {n: a - nmtext for n, a in raw.items()}

def main():
    args = sys.argv[1:]
    if not args:
        print(__doc__)
        return
    base = load_base()
    if args[0] == "--grep":
        pat = re.compile(args[1])
        for name, typ, addr in load_dump():
            if pat.search(name):
                print(f"{addr:016x} {typ} {name} off={addr-base:#x}")
        return
    if args[0] == "--diff":
        nm = load_nm()
        bad = miss = 0
        dump = {n: a for n, t, a in load_dump()}
        for name, off in nm.items():
            if name in dump:
                if dump[name] - base != off:
                    bad += 1
                    if bad <= 10:
                        print(f"MISMATCH {name}: nm={off:#x} kallsyms={dump[name]-base:#x}")
            else:
                miss += 1
        print(f"compared={len(nm)} mismatch={bad} missing_in_kallsyms={miss}")
        return
    syms = load_dump()
    byname = {n: (t, a) for n, t, a in syms}
    arg = args[0]
    if arg in byname:
        t, a = byname[arg]
        print(f"{a:016x} {t} {arg} off={a-base:#x}")
        return
    if arg.lower().startswith("0x") or re.fullmatch(r"[0-9a-fA-F]+", arg):
        want = int(arg, 16) if arg.lower().startswith("0x") else int(arg, 16)
        if want < base and want < 0x100000000:
            want = base + want
        cands = sorted(syms, key=lambda s: s[2])
        best = None
        for name, typ, addr in cands:
            if addr <= want:
                best = (name, typ, addr)
            else:
                break
        if best:
            print(f"nearest-below: {best[2]:016x} {best[1]} {best[0]} (target off={want-base:#x}, delta={want-best[2]:#x})")
        print(f"target off from _text = {want-base:#x}")
        return
    print("symbol not found; try --grep")

if __name__ == "__main__":
    main()
