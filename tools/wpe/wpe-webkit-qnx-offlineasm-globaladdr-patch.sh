#!/usr/bin/env bash
# Teach the ARM OfflineASM backend that QNX uses the same ELF/GOT sequence as
# Linux for LLInt global symbol addresses. Without this, generated
# LLIntAssembly.h intentionally emits #error Missing globaladdr implementation.
set -euo pipefail

webkit_source="${WEBKIT_SOURCE:-/workspace/.bb10-build/wpewebkit/wpewebkit-2.40.5}"
arm_backend="${webkit_source}/Source/JavaScriptCore/offlineasm/arm.rb"

[[ -f "${arm_backend}" ]] || { echo "missing source: ${arm_backend}" >&2; exit 1; }

if grep -q 'BB10BROWSER_QNX_OFFLINEASM_GLOBALADDR_V1' "${arm_backend}"; then
    echo "QNX OfflineASM globaladdr patch already applied."
    echo "OFFLINEASM_GLOBALADDR_PATCH_OK"
    exit 0
fi

python3 - "${arm_backend}" <<'PY'
from pathlib import Path
import sys

path = Path(sys.argv[1])
text = path.read_text()
old = '$asm.putStr("#elif OS(LINUX)")'
matches = text.count(old)
if matches != 2:
    raise SystemExit(f"expected exactly two ARM globaladdr Linux branches, found {matches}")

new = '$asm.putStr("#elif OS(LINUX) || defined(__QNXNTO__) // BB10BROWSER_QNX_OFFLINEASM_GLOBALADDR_V1")'
path.write_text(text.replace(old, new))
print("QNX ARM OfflineASM globaladdr uses the ELF/GOT implementation.")
PY

echo "OFFLINEASM_GLOBALADDR_PATCH_OK"
