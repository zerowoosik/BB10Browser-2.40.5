#!/usr/bin/env bash
# Chunk large texture uploads on QNX/BB10.
#
# Hard evidence from the instrumented b36 lib: the driver returns
# GL_OUT_OF_MEMORY (0x505) on a single full-tile 512x512 glTexSubImage2D
# with only 4 textures / 1MB live — its upload/staging path cannot handle
# ~1MB single transfers. Failed uploads render as garbage tiles (the
# corrupted white screen); under a first-paint burst the same path wedges
# the driver and hard-resets the kernel. Meanwhile the isolated in-app
# repro proved 20,000 small partial uploads are safe.
#
# Workaround: split every upload into row bands so no single
# glTexSubImage2D transfer exceeds ~128KB (64 rows at 512px RGBA).
set -euo pipefail

webkit_source="${WEBKIT_SOURCE:-/workspace/.bb10-build/wpewebkit/wpewebkit-2.40.5}"
texgl="${webkit_source}/Source/WebCore/platform/graphics/texmap/BitmapTextureGL.cpp"

[[ -f "${texgl}" ]] || { echo "missing source: ${texgl}" >&2; exit 1; }

if grep -q 'BB10BROWSER_QNX_CHUNKED_UPLOAD_V1' "${texgl}"; then
  echo "Chunked upload patch already applied."
  echo "CHUNKED_UPLOAD_PATCH_OK"
  exit 0
fi

python3 - "${texgl}" <<'PY'
import sys

path = sys.argv[1]
with open(path, 'r', encoding='utf-8') as f:
    text = f.read()

anchor = """    glTexSubImage2D(GL_TEXTURE_2D, 0, targetRect.x(), targetRect.y(), targetRect.width(), targetRect.height(), m_format, m_type, data);
    {
        unsigned glError = glGetError();
        if (glError != 0)
            bb10LogTextureEvent("upload-fail", targetRect.width(), targetRect.height(), glError);
    }
"""
replacement = """    // BB10BROWSER_QNX_CHUNKED_UPLOAD_V1: the BB10 Adreno driver fails single
    // large transfers (GL_OUT_OF_MEMORY on a full 512x512 tile with an almost
    // empty context) and can wedge the kernel under a burst of them. Split
    // every upload into row bands so one call never moves more than ~128KB.
    {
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
if anchor not in text:
    raise SystemExit("chunk anchor not found (instrumented upload block)")
text = text.replace(anchor, replacement, 1)

# std::max/std::min need <algorithm>; add after the instrument includes.
inc_anchor = '#include <cstdio> // BB10BROWSER_TEXGL_INSTRUMENT_V1\n'
if inc_anchor in text and '#include <algorithm>' not in text:
    text = text.replace(inc_anchor, inc_anchor + '#include <algorithm> // BB10BROWSER_QNX_CHUNKED_UPLOAD_V1\n', 1)

with open(path, 'w', encoding='utf-8') as f:
    f.write(text)
print("Chunked large uploads into row bands.")
PY

echo "CHUNKED_UPLOAD_PATCH_OK"
