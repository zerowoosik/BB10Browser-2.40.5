#!/usr/bin/env bash
# BB10BROWSER_UPLOAD_BUDGET_V3 REVERT.
#
# V3 added a glFinish drain right after glTexImage2D allocation (didReset).
# Field result: BOTH b68 sessions (real JIT and interpreter) died a watchdog
# reset ~7s after LOAD_URL, right at the first content tiles, with the exact
# same final trace (alloc-drain, two upload-drains, footprint 12MB, dead).
# The V2 lib survived first paint across many b66/b67 sessions - including
# with real JIT - so the alloc-burst hole V3 guarded against was not real,
# and a glFinish in the middle of texture setup is evidently another mine in
# this 2012 driver. Remove the block if present.
set -euo pipefail

webkit_source="${WEBKIT_SOURCE:-/workspace/.bb10-build/wpewebkit/wpewebkit-2.40.5}"
texgl="${webkit_source}/Source/WebCore/platform/graphics/texmap/BitmapTextureGL.cpp"

[[ -f "${texgl}" ]] || { echo "missing source: ${texgl}" >&2; exit 1; }

if ! grep -q 'BB10BROWSER_UPLOAD_BUDGET_V3' "${texgl}"; then
  echo "V3 not present; nothing to revert."
  echo "ALLOC_BUDGET_PATCH_OK"
  exit 0
fi

python3 - "${texgl}" <<'PY'
import re, sys

path = sys.argv[1]
with open(path, 'r', encoding='utf-8') as f:
    text = f.read()

pattern = re.compile(
    r"        // BB10BROWSER_UPLOAD_BUDGET_V3.*?bb10UploadedSinceDrain = 0;\n        \}\n",
    re.S)
text, n = pattern.subn("", text)
if n != 1:
    raise SystemExit("V3 block not found or matched %d times" % n)
with open(path, 'w', encoding='utf-8') as f:
    f.write(text)
print("V3 alloc drain removed.")
PY

echo "ALLOC_BUDGET_PATCH_OK"
