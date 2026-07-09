#!/usr/bin/env bash
# Audit fixes (Opus 4.8 review, 2026-07-09): the texturepool 30s retention ×
# texbudget shed-on-acquire interaction was the driver-poison source — once
# live bytes crossed the 64MB budget, EVERY pool acquire deleted all idle
# textures and re-allocated fresh ones, hammering the fixed GPU carveout on
# every tile update (upload-fail storm 4->160+ within minutes, then kernel
# reset). This script surgically corrects the already-patched volume sources.
set -euo pipefail

webkit_source="${WEBKIT_SOURCE:-/workspace/.bb10-build/wpewebkit/wpewebkit-2.40.5}"
pool="${webkit_source}/Source/WebCore/platform/graphics/texmap/BitmapTexturePool.cpp"
texgl="${webkit_source}/Source/WebCore/platform/graphics/texmap/BitmapTextureGL.cpp"
footprint="${webkit_source}/Source/WTF/wtf/generic/MemoryFootprintGeneric.cpp"
tbs="${webkit_source}/Source/WebCore/platform/graphics/texmap/coordinated/TiledBackingStore.cpp"

for f in "${pool}" "${texgl}" "${footprint}" "${tbs}"; do
  [[ -f "$f" ]] || { echo "missing source: $f" >&2; exit 1; }
done

# --- Fix 1: remove the shed-on-acquire storm ---
if ! grep -q 'BB10BROWSER_AUDIT_FIX1' "${pool}"; then
python3 - "${pool}" <<'PY'
import sys
path = sys.argv[1]
with open(path, 'r', encoding='utf-8') as f:
    text = f.read()
old = """    // BB10BROWSER_TEXBUDGET_V1: under GPU budget pressure, drop idle pooled
    // textures right away instead of holding them for the retention window.
    if (bb10TextureBudgetExceeded()) {
        m_textures.removeAllMatching([](const Entry& entry) {
            return entry.m_texture->refCount() == 1;
        });
    }

"""
new = """    // BB10BROWSER_AUDIT_FIX1: the former shed-on-acquire block stood here.
    // Once over budget it deleted every idle pooled texture before the
    // same-size lookup ran, so each tile update became delete-all + fresh
    // glTexImage2D + upload against a full fixed carveout - the storm that
    // poisoned the driver. Reuse must win; the release timer handles decay.

"""
if old not in text:
    raise SystemExit("shed-on-acquire block not found")
text = text.replace(old, new, 1)
with open(path, 'w', encoding='utf-8') as f:
    f.write(text)
print("Fix1: shed-on-acquire removed.")
PY
else
  echo "Fix1 already applied."
fi

# --- Fix 2: pool retention back to 3s (upstream default) ---
if grep -q 'releaseUnusedSecondsTolerance { 30_s }' "${pool}"; then
python3 - "${pool}" <<'PY'
import sys
path = sys.argv[1]
with open(path, 'r', encoding='utf-8') as f:
    text = f.read()
old = """// BB10BROWSER_TEXPOOL_RETENTION_V1: keep unused textures much longer so
// animated pages reuse instead of hammering the GPU driver with
// create/delete cycles (fixed carveout pool on BB10 Adreno).
static const Seconds releaseUnusedSecondsTolerance { 30_s };"""
new = """// BB10BROWSER_AUDIT_FIX2: 30s retention inflated live GPU bytes past the
// budget and kept the shed storm armed; upstream 3s keeps steady-state
// carveout usage low. (was BB10BROWSER_TEXPOOL_RETENTION_V1)
static const Seconds releaseUnusedSecondsTolerance { 3_s };"""
if old not in text:
    raise SystemExit("retention block not found")
text = text.replace(old, new, 1)
with open(path, 'w', encoding='utf-8') as f:
    f.write(text)
print("Fix2: retention 30s -> 3s.")
PY
else
  echo "Fix2 already applied."
fi

# --- Fix 3: budget accounting can't drift on in-place resize ---
if ! grep -q 'BB10BROWSER_AUDIT_FIX3' "${texgl}"; then
python3 - "${texgl}" <<'PY'
import sys
path = sys.argv[1]
with open(path, 'r', encoding='utf-8') as f:
    text = f.read()
old = """        unsigned glError = glGetError();
        bb10TextureAllocSeq++;
        bb10LiveTextureCount++;
        bb10LiveTextureBytes += 4ll * m_textureSize.width() * m_textureSize.height();
        m_bb10AccountedBytes = 4ll * m_textureSize.width() * m_textureSize.height();
        bb10LogTextureEvent("alloc", m_textureSize.width(), m_textureSize.height(), glError);
"""
new = """        unsigned glError = glGetError();
        bb10TextureAllocSeq++;
        // BB10BROWSER_AUDIT_FIX3: count once per object, delta on resize.
        if (!m_bb10AccountedBytes)
            bb10LiveTextureCount++;
        bb10LiveTextureBytes += 4ll * m_textureSize.width() * m_textureSize.height() - m_bb10AccountedBytes;
        m_bb10AccountedBytes = 4ll * m_textureSize.width() * m_textureSize.height();
        bb10LogTextureEvent("alloc", m_textureSize.width(), m_textureSize.height(), glError);
"""
if old not in text:
    raise SystemExit("alloc accounting block not found")
text = text.replace(old, new, 1)

old_dtor = """    if (m_id) {
        glDeleteTextures(1, &m_id);
        bb10LiveTextureCount--;
        bb10LiveTextureBytes -= m_bb10AccountedBytes;
    }
"""
new_dtor = """    if (m_id) {
        glDeleteTextures(1, &m_id);
        if (m_bb10AccountedBytes) {
            bb10LiveTextureCount--;
            bb10LiveTextureBytes -= m_bb10AccountedBytes;
        }
    }
"""
if old_dtor not in text:
    raise SystemExit("dtor accounting block not found")
text = text.replace(old_dtor, new_dtor, 1)
with open(path, 'w', encoding='utf-8') as f:
    f.write(text)
print("Fix3: accounting drift closed.")
PY
else
  echo "Fix3 already applied."
fi

# --- Fix 4: revert footprint V3 (shared GL memory must not drive pressure) ---
if grep -q 'BB10BROWSER_QNX_MEMORY_FOOTPRINT_V3' "${footprint}"; then
python3 - "${footprint}" <<'PY'
import sys
path = sys.argv[1]
with open(path, 'r', encoding='utf-8') as f:
    text = f.read()
old = """        // BB10BROWSER_QNX_MEMORY_FOOTPRINT_V3: shared anon segments are the
        // GL driver's texture/command memory living in this process; they are
        // real usage and must count toward pressure decisions.
        if (maps[i].flags & MAP_ANON)
            total += maps[i].size;
"""
new = """        // BB10BROWSER_AUDIT_FIX4: shared anon = GL driver memory WebKit can
        // never free; feeding it into MemoryPressureHandler pinned the
        // handler critical and re-upload-stormed the backing stores.
        if ((maps[i].flags & MAP_ANON) && !(maps[i].flags & MAP_SHARED))
            total += maps[i].size;
"""
if old not in text:
    raise SystemExit("V3 block not found")
text = text.replace(old, new, 1)
with open(path, 'w', encoding='utf-8') as f:
    f.write(text)
print("Fix4: footprint V3 reverted to private-anon.")
PY
else
  echo "Fix4 already applied (or V3 absent)."
fi

# --- Fix 5: single error check per upload + 100ms OOM backoff ---
if ! grep -q 'BB10BROWSER_AUDIT_FIX5' "${texgl}"; then
python3 - "${texgl}" <<'PY'
import sys
path = sys.argv[1]
with open(path, 'r', encoding='utf-8') as f:
    text = f.read()
old = """    {
        const int maxRowsPerChunk = std::max(1, (128 * 1024) / std::max(1, targetRect.width() * 4));
        int rowsLeft = targetRect.height();
        int chunkY = 0;
        while (rowsLeft > 0) {
            int rows = std::min(rowsLeft, maxRowsPerChunk);
            const uint8_t* chunkData = data + static_cast<size_t>(chunkY) * bytesPerLine;
            if (m_contextAttributes.supportsUnpackSubimage)
                glPixelStorei(GL_UNPACK_SKIP_ROWS, adjustedSourceOffset.y() + chunkY);
            glTexSubImage2D(GL_TEXTURE_2D, 0, targetRect.x(), targetRect.y() + chunkY,
                targetRect.width(), rows, m_format, m_type,
                m_contextAttributes.supportsUnpackSubimage ? data : chunkData);
            unsigned glError = glGetError();
            if (glError != 0)
                bb10LogTextureEvent("upload-fail", targetRect.width(), rows, glError);
            chunkY += rows;
            rowsLeft -= rows;
        }
    }
"""
new = """    {
        // BB10BROWSER_AUDIT_FIX5: one glGetError per upload (a per-band check
        // stalls the 2012 driver's pipeline), and a 100ms backoff after an
        // OOM so a poisoned driver is not hammered mid-storm.
        static long long bb10LastOomMs;
        struct timespec bb10Now;
        clock_gettime(CLOCK_MONOTONIC, &bb10Now);
        long long bb10NowMs = (long long)bb10Now.tv_sec * 1000 + bb10Now.tv_nsec / 1000000;
        if (!bb10LastOomMs || bb10NowMs - bb10LastOomMs >= 100) {
            const int maxRowsPerChunk = std::max(1, (128 * 1024) / std::max(1, targetRect.width() * 4));
            int rowsLeft = targetRect.height();
            int chunkY = 0;
            while (rowsLeft > 0) {
                int rows = std::min(rowsLeft, maxRowsPerChunk);
                const uint8_t* chunkData = data + static_cast<size_t>(chunkY) * bytesPerLine;
                if (m_contextAttributes.supportsUnpackSubimage)
                    glPixelStorei(GL_UNPACK_SKIP_ROWS, adjustedSourceOffset.y() + chunkY);
                glTexSubImage2D(GL_TEXTURE_2D, 0, targetRect.x(), targetRect.y() + chunkY,
                    targetRect.width(), rows, m_format, m_type,
                    m_contextAttributes.supportsUnpackSubimage ? data : chunkData);
                chunkY += rows;
                rowsLeft -= rows;
            }
            unsigned glError = glGetError();
            if (glError != 0) {
                bb10LastOomMs = bb10NowMs;
                bb10LogTextureEvent("upload-fail", targetRect.width(), targetRect.height(), glError);
            }
        }
    }
"""
if old not in text:
    raise SystemExit("chunk upload block not found")
text = text.replace(old, new, 1)

inc_anchor = '#include <algorithm> // BB10BROWSER_QNX_CHUNKED_UPLOAD_V1\n'
if inc_anchor in text and '#include <time.h>' not in text:
    text = text.replace(inc_anchor, inc_anchor + '#include <time.h> // BB10BROWSER_AUDIT_FIX5\n', 1)
with open(path, 'w', encoding='utf-8') as f:
    f.write(text)
print("Fix5: single error check + OOM backoff.")
PY
else
  echo "Fix5 already applied."
fi

# --- Fix 6: fflush only on errors (sync I/O off the hot path) ---
if ! grep -q 'BB10BROWSER_AUDIT_FIX6' "${texgl}"; then
python3 - "${texgl}" <<'PY'
import sys
path = sys.argv[1]
with open(path, 'r', encoding='utf-8') as f:
    text = f.read()
old = """        fflush(stderr); // survive the hard reset: child stderr is block-buffered
"""
new = """        if (glError != 0) // BB10BROWSER_AUDIT_FIX6: sync I/O only on errors
            fflush(stderr);
"""
if old not in text:
    raise SystemExit("fflush line not found")
text = text.replace(old, new, 1)
with open(path, 'w', encoding='utf-8') as f:
    f.write(text)
print("Fix6: fflush gated to errors.")
PY
else
  echo "Fix6 already applied."
fi

# --- Fix 7: coverage clamp at the source so didChange stays meaningful ---
if ! grep -q 'BB10BROWSER_AUDIT_FIX7' "${tbs}"; then
python3 - "${tbs}" <<'PY'
import sys
path = sys.argv[1]
with open(path, 'r', encoding='utf-8') as f:
    text = f.read()
old = """    // BB10BROWSER_TEXBUDGET_V1: 2.0 prefetches 4x the viewport per layer
    // in 1MB tiles; clamp so dozens of layers stay inside the GPU pool.
    m_coverAreaMultiplier = coverAreaMultiplier > 1.2f ? 1.2f : coverAreaMultiplier;
"""
new = """    m_coverAreaMultiplier = coverAreaMultiplier;
"""
if old not in text:
    raise SystemExit("member clamp block not found")
text = text.replace(old, new, 1)

anchor = "float coverAreaMultiplier = MemoryPressureHandler::singleton().isUnderMemoryPressure() ? 1.0f : 2.0f;"
new_anchor = """float coverAreaMultiplier = MemoryPressureHandler::singleton().isUnderMemoryPressure() ? 1.0f : 1.2f; // BB10BROWSER_AUDIT_FIX7: clamp at the source; the old member-level clamp made didChange always true (1.2 != 2.0) and re-ran createTiles every flush"""
if anchor not in text:
    raise SystemExit("coverAreaMultiplier source not found")
text = text.replace(anchor, new_anchor, 1)
with open(path, 'w', encoding='utf-8') as f:
    f.write(text)
print("Fix7: coverage clamped at source.")
PY
else
  echo "Fix7 already applied."
fi

# --- Fix 5b (b50): the per-band glGetError was load-bearing flow control.
# Removing it (Fix5) made first-paint tile bursts submit unsynchronized and
# the driver's command queue overran: b48/b49 watchdog-reset at load+5s at
# the exact moment b44/b45 (which had the per-band sync) survived. Restore a
# per-band check, now with early-exit on error.
if ! grep -q 'BB10BROWSER_AUDIT_FIX5B' "${texgl}"; then
python3 - "${texgl}" <<'PY'
import sys
path = sys.argv[1]
with open(path, 'r', encoding='utf-8') as f:
    text = f.read()
old = """                glTexSubImage2D(GL_TEXTURE_2D, 0, targetRect.x(), targetRect.y() + chunkY,
                    targetRect.width(), rows, m_format, m_type,
                    m_contextAttributes.supportsUnpackSubimage ? data : chunkData);
                chunkY += rows;
                rowsLeft -= rows;
"""
new = """                glTexSubImage2D(GL_TEXTURE_2D, 0, targetRect.x(), targetRect.y() + chunkY,
                    targetRect.width(), rows, m_format, m_type,
                    m_contextAttributes.supportsUnpackSubimage ? data : chunkData);
                {
                    // BB10BROWSER_AUDIT_FIX5B: this per-band sync is what keeps
                    // first-paint bursts from overrunning the 2012 driver's
                    // command queue (b48/b49 watchdog resets at load+5s).
                    unsigned bandError = glGetError();
                    if (bandError != 0) {
                        bb10LastOomMs = bb10NowMs;
                        bb10LogTextureEvent("upload-fail", targetRect.width(), rows, bandError);
                        break;
                    }
                }
                chunkY += rows;
                rowsLeft -= rows;
"""
if old not in text:
    raise SystemExit("Fix5 loop body not found for Fix5b")
text = text.replace(old, new, 1)
with open(path, 'w', encoding='utf-8') as f:
    f.write(text)
print("Fix5b: per-band sync restored with early exit.")
PY
else
  echo "Fix5b already applied."
fi

echo "AUDIT_FIXES_OK"
