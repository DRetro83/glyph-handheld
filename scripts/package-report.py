#!/usr/bin/env python3
"""Which packages are in the image, how big, and why (run inside the image).

  python3 package-report.py > packages.txt

Per package: size in KB, name, and how it got in:
  asked     installed on purpose (the image's list, Glyph, the kernel)
  needed    a Depends/Pre-Depends of something that stays
  extra     only there because something *recommends* it: a candidate to drop
Sorted by size, the extras first. Reads /var/lib/dpkg/status, nothing else.
"""
import re
import subprocess

status = open("/var/lib/dpkg/status").read().split("\n\n")
pk = {}
provides = {}
for block in status:
    f = {}
    key = None
    for line in block.splitlines():
        if line.startswith((" ", "\t")) and key:
            f[key] += " " + line.strip()
        elif ":" in line:
            key, v = line.split(":", 1)
            f[key] = v.strip()
    if "installed" not in f.get("Status", "") or "Package" not in f:
        continue
    name = f["Package"]
    pk[name] = f
    for p in re.split(r",\s*", f.get("Provides", "")):
        if p:
            provides.setdefault(p.split()[0].split(":")[0], []).append(name)


def targets(field):
    """Names a Depends-like field points at (first installed alternative)."""
    out = []
    for group in re.split(r",\s*", field or ""):
        if not group.strip():
            continue
        for alt in group.split("|"):
            n = alt.strip().split()[0].split(":")[0] if alt.strip() else ""
            if n in pk:
                out.append(n)
                break
            if n in provides:
                out.append(provides[n][0])
                break
    return out


auto = set(subprocess.run(["apt-mark", "showauto"], capture_output=True, text=True).stdout.split())
manual = [n for n in pk if n not in auto]

# hard closure from the manual packages: what Depends alone keeps
hard = set()
todo = list(manual)
while todo:
    n = todo.pop()
    if n in hard:
        continue
    hard.add(n)
    f = pk[n]
    todo += targets(f.get("Depends")) + targets(f.get("Pre-Depends"))

rows = []
for n, f in pk.items():
    size = int(f.get("Installed-Size", "0") or 0)
    why = "asked" if n not in auto else "needed" if n in hard else "extra"
    rows.append((why != "extra", -size, n, why, f.get("Section", "")))
rows.sort()
total = sum(-r[1] for r in rows)
extra = sum(-r[1] for r in rows if r[3] == "extra")
print(f"# {len(rows)} packages, {total // 1024} MB; only recommended (extra): "
      f"{sum(1 for r in rows if r[3] == 'extra')} packages, {extra // 1024} MB")
print("# KB\tpackage\twhy\tsection")
for _ok, size, n, why, sec in rows:
    print(f"{-size}\t{n}\t{why}\t{sec}")
