#!/usr/bin/env python3
"""Show how an SD card starts with the ROCKNIX ABL: what is on its boot
partition and what is inside its KERNEL file. To compare a card that works
(ROCKNIX, Armada) with one that does not.

    python3 inspect-boot.py /media/USER/BOOTPARTITION
"""
import os, struct, sys, zlib

def dtb_info(b):
    """model and first compatible of a flattened devicetree"""
    try:
        off_struct, off_strings = struct.unpack(">II", b[8:16])
        size_struct = struct.unpack(">I", b[36:40])[0]
        p, depth, out = off_struct, 0, {}
        while p < off_struct + size_struct:
            tok = struct.unpack(">I", b[p:p + 4])[0]; p += 4
            if tok == 1:                      # begin node
                e = b.index(b"\0", p); p = (e + 4) & ~3; depth += 1
            elif tok == 2: depth -= 1          # end node
            elif tok == 3:                     # property
                ln, no = struct.unpack(">II", b[p:p + 8]); p += 8
                name = b[off_strings + no:b.index(b"\0", off_strings + no)].decode()
                if depth == 1 and name in ("model", "compatible"):
                    out[name] = b[p:p + ln].split(b"\0")[0].decode(errors="replace")
                p = (p + ln + 3) & ~3
            elif tok == 9: break
        return "%s | %s" % (out.get("model", "?"), out.get("compatible", "?"))
    except Exception as e:
        return "unreadable (%s)" % e

def kernel_payload(k, where):
    if k[:2] == b"\x1f\x8b":
        d = zlib.decompressobj(31); img = d.decompress(k); rest = d.unused_data
        print("  %s: gzip, unpacked %d bytes, arm64 Image: %s" % (where, len(img), img[56:60] == b"ARM\x64"))
        return rest
    if k[:2] == b"MZ" and k[4:8] == b"zimg":
        print("  %s: EFI zboot (%s inside)" % (where, k[24:28].decode(errors="replace")))
        return b""
    if k[56:60] == b"ARM\x64":
        print("  %s: plain arm64 Image" % where)
        return b""
    print("  %s: unknown, starts with %s" % (where, k[:8].hex()))
    return b""

def dtbs_in(rest):
    i = n = 0
    while i + 8 <= len(rest) and rest[i:i + 4] == b"\xd0\x0d\xfe\xed":
        sz = struct.unpack(">I", rest[i + 4:i + 8])[0]
        n += 1; print("    dtb %2d: %s" % (n, dtb_info(rest[i:i + sz]))); i += sz
    if i < len(rest): print("    (%d more bytes after the devicetrees)" % (len(rest) - i))
    print("  %d devicetrees appended" % n)

def kernel_file(path):
    b = open(path, "rb").read()
    print("\n== %s (%d bytes)" % (path, len(b)))
    if b[:8] == b"ANDROID!":
        f = struct.unpack("<10I", b[8:48])
        ks, ka, rs, ra, ss, sa, ta, ps, hv, osv = f
        print("  Android boot image, header v%d, page %d" % (hv, ps))
        print("  kernel %d bytes @%#x, ramdisk %d bytes @%#x, tags @%#x" % (ks, ka, rs, ra, ta))
        print("  cmdline: %s" % b[64:64 + 512].split(b"\0")[0].decode(errors="replace"))
        dtbs_in(kernel_payload(b[ps:ps + ks], "kernel"))
        roff = ps + (ks + ps - 1) // ps * ps
        rd = b[roff:roff + rs]
        print("  ramdisk starts with %s" % rd[:6].hex())
    else:
        dtbs_in(kernel_payload(b, "file"))

root = sys.argv[1] if len(sys.argv) > 1 else "."
print("== files on %s" % root)
for d, dirs, files in os.walk(root):
    dirs.sort()
    rel = os.path.relpath(d, root)
    if rel.count(os.sep) >= 2: dirs[:] = []; continue
    for f in sorted(files):
        p = os.path.join(d, f)
        print("  %10d  %s" % (os.path.getsize(p), os.path.relpath(p, root)))
for d, dirs, files in os.walk(root):
    for f in files:
        if f.upper() in ("KERNEL",) or f.endswith(".conf") and "entries" in d:
            p = os.path.join(d, f)
            if f.upper() == "KERNEL": kernel_file(p)
            else: print("\n== %s\n%s" % (p, open(p, errors="replace").read()))
