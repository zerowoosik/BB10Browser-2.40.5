#!/usr/bin/env bash
# Real backpressure for the BB10 GPU pool (root cause of the kernel resets).
#
# Numbers from the 2.40.5 tree: tiles are 512x512 RGBA (1MB each) and every
# tiled layer prefetches a cover area of 2x the viewport in both axes, so a
# JS-heavy page with dozens of composited layers holds 100MB+ of live GPU
# textures — beyond the Adreno 225 fixed carveout, whose driver dies (kernel
# reset) instead of failing an allocation. Nothing in the stack ever waits.
#
# This patch adds the missing wait:
#  - a global live-texture budget (default 64MB, env BB10_WPE_TEXTURE_BUDGET_MB)
#  - TiledBackingStore defers creating PREFETCH tiles while over budget
#    (visible tiles always render; the existing pending-tile retry loop
#    picks them up once memory frees)
#  - BitmapTexturePool drops idle pooled textures immediately when over budget
#  - cover-area multiplier clamped 2.0 -> 1.2
#
# Requires the b34 instrumentation patch (wpe-webkit-qnx-texturepool-patch.sh)
# to have been applied first (it introduces the counters this builds on).
set -euo pipefail

webkit_source="${WEBKIT_SOURCE:-/workspace/.bb10-build/wpewebkit/wpewebkit-2.40.5}"
texgl="${webkit_source}/Source/WebCore/platform/graphics/texmap/BitmapTextureGL.cpp"
pool="${webkit_source}/Source/WebCore/platform/graphics/texmap/BitmapTexturePool.cpp"
tbs="${webkit_source}/Source/WebCore/platform/graphics/texmap/coordinated/TiledBackingStore.cpp"

for f in "${texgl}" "${pool}" "${tbs}"; do
  [[ -f "${f}" ]] || { echo "missing source: ${f}" >&2; exit 1; }
done

grep -q 'BB10BROWSER_TEXGL_INSTRUMENT_V1' "${texgl}" || {
  echo "instrumentation patch must be applied first" >&2; exit 1; }

# --- 1. BitmapTextureGL: atomic counters + budget accessor ---
if ! grep -q 'BB10BROWSER_TEXBUDGET_V1' "${texgl}"; then
  python3 - "${texgl}" <<'PY'
import sys

path = sys.argv[1]
with open(path, 'r', encoding='utf-8') as f:
    text = f.read()

inc_anchor = '#include <cstdio> // BB10BROWSER_TEXGL_INSTRUMENT_V1\n'
if inc_anchor not in text:
    raise SystemExit("cstdio include anchor not found")
text = text.replace(inc_anchor,
    inc_anchor + '#include <atomic> // BB10BROWSER_TEXBUDGET_V1\n#include <cstdlib>\n', 1)

old_counters = """static int bb10LiveTextureCount;
static long long bb10LiveTextureBytes;
static unsigned bb10TextureAllocSeq;
"""
new_counters = """static std::atomic<int> bb10LiveTextureCount;
static std::atomic<long long> bb10LiveTextureBytes;
static unsigned bb10TextureAllocSeq;

// BB10BROWSER_TEXBUDGET_V1: global live-texture budget. Consumers (tile
// creation, texture pool) wait/shed instead of allocating past it, because
// the BB10 GPU driver hard-resets the kernel instead of failing allocations.
bool bb10TextureBudgetExceeded()
{
    static std::atomic<long long> budgetBytes { -1 };
    long long budget = budgetBytes.load(std::memory_order_relaxed);
    if (budget < 0) {
        budget = 64ll << 20;
        if (const char* env = getenv("BB10_WPE_TEXTURE_BUDGET_MB")) {
            long value = atol(env);
            if (value >= 8 && value <= 512)
                budget = static_cast<long long>(value) << 20;
        }
        budgetBytes.store(budget, std::memory_order_relaxed);
        fprintf(stderr, "[WEBKIT] bb10 texture budget = %lldMB\\n", budget >> 20);
    }
    return bb10LiveTextureBytes.load(std::memory_order_relaxed) >= budget;
}
"""
if old_counters not in text:
    raise SystemExit("counter block anchor not found")
text = text.replace(old_counters, new_counters, 1)

old_log = """            what, bb10TextureAllocSeq, width, height, bb10LiveTextureCount,
            bb10LiveTextureBytes >> 20, glError);"""
new_log = """            what, bb10TextureAllocSeq, width, height, bb10LiveTextureCount.load(),
            bb10LiveTextureBytes.load() >> 20, glError);"""
if old_log not in text:
    raise SystemExit("log line anchor not found")
text = text.replace(old_log, new_log, 1)

with open(path, 'w', encoding='utf-8') as f:
    f.write(text)
print("BitmapTextureGL: atomic counters + budget accessor.")
PY
else
  echo "TexGL budget patch already applied."
fi

# --- 2. TiledBackingStore: defer prefetch tiles over budget, clamp coverage ---
if ! grep -q 'BB10BROWSER_TEXBUDGET_V1' "${tbs}"; then
  python3 - "${tbs}" <<'PY'
import sys

path = sys.argv[1]
with open(path, 'r', encoding='utf-8') as f:
    text = f.read()

ns_anchor = "namespace WebCore {\n"
if ns_anchor not in text:
    raise SystemExit("namespace anchor not found")
text = text.replace(ns_anchor,
    ns_anchor + "\nbool bb10TextureBudgetExceeded(); // BB10BROWSER_TEXBUDGET_V1\n", 1)

mult_anchor = "    m_coverAreaMultiplier = coverAreaMultiplier;\n"
if mult_anchor not in text:
    raise SystemExit("multiplier anchor not found")
text = text.replace(mult_anchor,
    "    // BB10BROWSER_TEXBUDGET_V1: 2.0 prefetches 4x the viewport per layer\n"
    "    // in 1MB tiles; clamp so dozens of layers stay inside the GPU pool.\n"
    "    m_coverAreaMultiplier = coverAreaMultiplier > 1.2f ? 1.2f : coverAreaMultiplier;\n", 1)

create_anchor = """    // Now construct the tile(s) within the shortest distance.
    unsigned tilesToCreateCount = tilesToCreate.size();
"""
create_new = """    // BB10BROWSER_TEXBUDGET_V1: over the GPU texture budget, defer creating
    // prefetch tiles (distance > 0 means the visible rect is already covered).
    // The pending-tile mechanism retries after memory has been freed, which is
    // the wait-until-available backpressure the BB10 driver cannot provide.
    if (shortestDistance > 0 && bb10TextureBudgetExceeded()) {
        m_pendingTileCreation = requiredTileCount;
        if (m_pendingTileCreation)
            m_client.tiledBackingStoreHasPendingTileCreation();
        return;
    }

    // Now construct the tile(s) within the shortest distance.
    unsigned tilesToCreateCount = tilesToCreate.size();
"""
if create_anchor not in text:
    raise SystemExit("tile construction anchor not found")
text = text.replace(create_anchor, create_new, 1)

with open(path, 'w', encoding='utf-8') as f:
    f.write(text)
print("TiledBackingStore: budget deferral + coverage clamp.")
PY
else
  echo "TiledBackingStore budget patch already applied."
fi

# --- 3. BitmapTexturePool: shed idle textures immediately when over budget ---
if ! grep -q 'BB10BROWSER_TEXBUDGET_V1' "${pool}"; then
  python3 - "${pool}" <<'PY'
import sys

path = sys.argv[1]
with open(path, 'r', encoding='utf-8') as f:
    text = f.read()

ns_anchor = "namespace WebCore {\n"
if ns_anchor not in text:
    raise SystemExit("namespace anchor not found")
text = text.replace(ns_anchor,
    ns_anchor + "\nbool bb10TextureBudgetExceeded(); // BB10BROWSER_TEXBUDGET_V1\n", 1)

acq_anchor = """RefPtr<BitmapTexture> BitmapTexturePool::acquireTexture(const IntSize& size, const BitmapTexture::Flags flags)
{
"""
acq_new = """RefPtr<BitmapTexture> BitmapTexturePool::acquireTexture(const IntSize& size, const BitmapTexture::Flags flags)
{
    // BB10BROWSER_TEXBUDGET_V1: under GPU budget pressure, drop idle pooled
    // textures right away instead of holding them for the retention window.
    if (bb10TextureBudgetExceeded()) {
        m_textures.removeAllMatching([](const Entry& entry) {
            return entry.m_texture->refCount() == 1;
        });
    }

"""
if acq_anchor not in text:
    raise SystemExit("acquireTexture anchor not found")
text = text.replace(acq_anchor, acq_new, 1)

with open(path, 'w', encoding='utf-8') as f:
    f.write(text)
print("BitmapTexturePool: budget shed on acquire.")
PY
else
  echo "Pool budget patch already applied."
fi

echo "TEXBUDGET_PATCH_OK"
