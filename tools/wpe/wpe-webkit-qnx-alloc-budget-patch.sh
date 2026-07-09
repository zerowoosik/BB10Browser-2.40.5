#!/usr/bin/env bash
# BB10BROWSER_UPLOAD_BUDGET_V3: count texture ALLOCATIONS into the drain
# budget, not just uploads.
#
# b67 (the first session where JIT actually ran in the web process — the
# launcher wrapper had force-disabled it since b56) died with a quiet kernel
# reset mid-hydration: zero GL errors, drain valve working, pacing normal.
# JIT-speed hydration commits allocate many tiles in one pass, and
# glTexImage2D allocations hit the same driver queue as uploads (b39 measured
# allocation bursts alone wedging it) — but only uploads were counted. Close
# the hole: allocations feed the same cumulative counter and trigger the same
# glFinish drain.
set -euo pipefail

webkit_source="${WEBKIT_SOURCE:-/workspace/.bb10-build/wpewebkit/wpewebkit-2.40.5}"
texgl="${webkit_source}/Source/WebCore/platform/graphics/texmap/BitmapTextureGL.cpp"

[[ -f "${texgl}" ]] || { echo "missing source: ${texgl}" >&2; exit 1; }

if grep -q 'BB10BROWSER_UPLOAD_BUDGET_V3' "${texgl}"; then
  echo "Alloc-budget patch already applied."
  echo "ALLOC_BUDGET_PATCH_OK"
  exit 0
fi

grep -q 'BB10BROWSER_UPLOAD_BUDGET_V1' "${texgl}" || {
  echo "upload-budget V1 must be applied first" >&2
  exit 1
}

python3 - "${texgl}" <<'PY'
import sys

path = sys.argv[1]
with open(path, 'r', encoding='utf-8') as f:
    text = f.read()

anchor = '''        bb10LogTextureEvent("alloc", m_textureSize.width(), m_textureSize.height(), glError);
'''
if anchor not in text:
    raise SystemExit("alloc log anchor not found")
replacement = anchor + '''        // BB10BROWSER_UPLOAD_BUDGET_V3: allocations queue driver work just
        // like uploads (b39: alloc bursts alone can wedge this driver) but
        // were not counted. A JIT-speed hydration commit allocates many
        // tiles in one pass; feed them into the same drain budget.
        bb10UploadedSinceDrain += 4ll * m_textureSize.width() * m_textureSize.height();
        if (bb10UploadDrainBudget() > 0 && bb10UploadedSinceDrain >= bb10UploadDrainBudget()) {
            glFinish();
            fprintf(stderr, "[WEBKIT] bb10 texGL alloc-drain kb=%lld live=%d liveMB=%lld\\n",
                bb10UploadedSinceDrain >> 10, bb10LiveTextureCount.load(),
                bb10LiveTextureBytes.load() >> 20);
            bb10UploadedSinceDrain = 0;
        }
'''
text = text.replace(anchor, replacement, 1)

with open(path, 'w', encoding='utf-8') as f:
    f.write(text)
print("Allocations now feed the drain budget.")
PY

echo "ALLOC_BUDGET_PATCH_OK"
