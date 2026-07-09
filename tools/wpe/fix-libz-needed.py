#!/usr/bin/env python3
"""Rewrite the libz DT_NEEDED absolute path in place (patchelf substitute).

Every relink of libWPEWebKit picks up the SONAME-less deps libz by its
absolute container path (/workspace/...), which the device dlopen cannot
resolve (b43). patchelf is not available in the build container, so overwrite
the path string inside .dynstr with the plain soname: DT_NEEDED references
the string by offset, and a shorter NUL-terminated name at the same offset is
valid ELF. Idempotent: exits 0 quietly when the path is already clean.
"""
import sys

LIB = sys.argv[1] if len(sys.argv) > 1 else (
    "/workspace/.bb10-build/wpe-gcc9/configure-wpe-2.40.5-minimal/"
    "lib/libWPEWebKit-1.0.so.3.20.7")
OLD = b"/workspace/.bb10-build/wpe-deps/qnx-arm/lib/libz.so\x00"
NEW = b"libz.so.2\x00"

data = open(LIB, "rb").read()
count = data.count(OLD)
if count == 0:
    print("libz NEEDED already clean")
    sys.exit(0)
if count != 1:
    print("unexpected occurrence count: %d" % count)
    sys.exit(2)
patched = data.replace(OLD, NEW + b"\x00" * (len(OLD) - len(NEW)))
assert len(patched) == len(data)
open(LIB, "wb").write(patched)
print("libz NEEDED rewritten to libz.so.2")
