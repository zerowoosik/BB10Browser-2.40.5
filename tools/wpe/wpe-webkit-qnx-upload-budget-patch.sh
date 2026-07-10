#!/usr/bin/env bash
# BB10BROWSER_UPLOAD_BUDGET_V1: cumulative upload drain budget.
#
# Evidence chain (2026-07-09): with the accidental DOM-probe brake removed,
# three consecutive sessions died at first paint (load+6-8s, zero GL errors,
# kernel/watchdog reset) at full AND half resolution. naver's first content
# commit uploads 6-10MB of tiles inside one compositor pass; the 2012 Adreno
# 225 driver queues it all and wedges (hang -> system watchdog reboots the
# phone). Per-band glGetError (AUDIT_FIX5B) round-trips but does not force
# completion, so staging accumulates across tiles.
#
# Chromium's Qualcomm workaround caps each CHROMIUM_copy_texture operation at
# 1,048,576 bytes and flushes scheduled copies to avoid cache growth; it does
# not prescribe glFinish after every generic texture upload. BB10's stronger
# behavior is device evidence-driven: count every uploaded band and each time
# the running total crosses the budget (default 1MB,
# BB10_WPE_UPLOAD_FINISH_BYTES, 0 disables), glFinish() so this 2012 QNX driver
# fully drains before more data is queued. No tile deferral or retry machinery.
set -euo pipefail

webkit_source="${WEBKIT_SOURCE:-/workspace/.bb10-build/wpewebkit/wpewebkit-2.40.5}"
texgl="${webkit_source}/Source/WebCore/platform/graphics/texmap/BitmapTextureGL.cpp"

[[ -f "${texgl}" ]] || { echo "missing source: ${texgl}" >&2; exit 1; }

if grep -q 'BB10BROWSER_UPLOAD_BUDGET_V1' "${texgl}"; then
  echo "Upload-budget patch already applied."
  echo "UPLOAD_BUDGET_PATCH_OK"
  exit 0
fi

python3 - "${texgl}" <<'PY'
import sys

path = sys.argv[1]
with open(path, 'r', encoding='utf-8') as f:
    text = f.read()

# 1) getenv include + budget helpers next to the existing instrumentation
#    statics.
anchor = "static unsigned bb10TextureAllocSeq;\n"
if anchor not in text:
    raise SystemExit("statics anchor not found")
addition = anchor + """
// BB10BROWSER_UPLOAD_BUDGET_V1: the 2012 Adreno driver wedges (hang, then
// system watchdog reset) when one compositor pass queues several MB of tile
// uploads. Bound the outstanding upload volume: after every budget's worth
// of band uploads, glFinish() drains the driver completely. Compositor
// thread only, so a plain counter is enough.
#include <cstdlib> // BB10BROWSER_UPLOAD_BUDGET_V1
static long long bb10UploadDrainBudget()
{
    static long long budget = -2;
    if (budget == -2) {
        const char* env = getenv("BB10_WPE_UPLOAD_FINISH_BYTES");
        budget = env ? atoll(env) : (1024 * 1024);
        if (budget < 0)
            budget = 1024 * 1024;
    }
    return budget;
}
static long long bb10UploadedSinceDrain;
"""
text = text.replace(anchor, addition, 1)

# 2) count each successful band and drain on budget, inside the chunked
#    upload loop right before the band advance.
anchor2 = """                chunkY += rows;
                rowsLeft -= rows;
            }
"""
if anchor2 not in text:
    raise SystemExit("band-advance anchor not found")
replacement2 = """                // BB10BROWSER_UPLOAD_BUDGET_V1: drain the driver every
                // budget's worth of uploaded bands so a first-paint burst can
                // never queue unbounded. Chromium caps its Qualcomm copy path
                // at 1MB; BB10 empirically needs the stronger glFinish drain.
                bb10UploadedSinceDrain += (long long)rows * targetRect.width() * bytesPerPixel;
                if (bb10UploadDrainBudget() > 0 && bb10UploadedSinceDrain >= bb10UploadDrainBudget()) {
                    glFinish();
                    fprintf(stderr, "[WEBKIT] bb10 texGL upload-drain kb=%lld live=%d liveMB=%lld\\n",
                        bb10UploadedSinceDrain >> 10, bb10LiveTextureCount.load(),
                        bb10LiveTextureBytes.load() >> 20); // BB10BROWSER_UPLOAD_BUDGET_V2: unconditional
                    bb10UploadedSinceDrain = 0;
                }
                chunkY += rows;
                rowsLeft -= rows;
            }
"""
text = text.replace(anchor2, replacement2, 1)

with open(path, 'w', encoding='utf-8') as f:
    f.write(text)
print("Applied cumulative upload drain budget.")
PY

echo "UPLOAD_BUDGET_PATCH_OK"
