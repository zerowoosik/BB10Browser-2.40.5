#!/usr/bin/env bash
# QNX ARM uses ELF and GNU-as-compatible local labels, but WebKit 2.40.5's
# InlineASM.h does not list QNX in either platform family. Add it so generated
# LLInt assembly gets .L local labels and hidden-symbol directives.
set -euo pipefail

webkit_source="${WEBKIT_SOURCE:-/workspace/.bb10-build/wpewebkit/wpewebkit-2.40.5}"
inline_asm="${webkit_source}/Source/WTF/wtf/InlineASM.h"

[[ -f "${inline_asm}" ]] || { echo "missing source: ${inline_asm}" >&2; exit 1; }

if grep -q 'BB10BROWSER_QNX_INLINEASM_ELF_V1' "${inline_asm}"; then
    echo "QNX InlineASM ELF patch already applied."
    echo "INLINEASM_ELF_PATCH_OK"
    exit 0
fi

python3 - "${inline_asm}" <<'PY'
from pathlib import Path
import sys

path = Path(sys.argv[1])
text = path.read_text()
anchor = "    || OS(NETBSD)"
matches = text.count(anchor)
if matches != 2:
    raise SystemExit(f"expected two InlineASM ELF platform lists, found {matches}")

replacement = (
    "    || defined(__QNXNTO__) /* BB10BROWSER_QNX_INLINEASM_ELF_V1 */ "
    + chr(92) + "\n" + anchor
)
path.write_text(text.replace(anchor, replacement))
print("QNX added to InlineASM ELF and GNU-as label platform lists.")
PY

echo "INLINEASM_ELF_PATCH_OK"
