#!/usr/bin/env bash
# Root-cause work on the GPU-side kernel resets.
#
# Evidence: deaths occur during JS-driven animation with system RAM healthy;
# one capture shows garbage tiles right before the reset. Code analysis of the
# 2.40.5 texture path shows why:
#   - BitmapTexturePool reuses textures only on EXACT size match, so pages with
#     varied layer sizes allocate constantly;
#   - unused textures are glDeleteTextures'd after only 3s, producing a
#     create/upload/delete storm against the Adreno driver's fixed pool;
#   - no GL error is ever checked, so a failed glTexImage2D (GL_OUT_OF_MEMORY)
#     silently yields storage-less textures (garbage tiles) and WebKit keeps
#     submitting commands against the broken state until the driver dies.
#
# This patch: (1) instrument allocations/uploads with glGetError + live
# texture count/byte counters logged to stderr, (2) extend pool retention to
# 30s to kill the churn. Idempotent via markers.
set -euo pipefail

webkit_source="${WEBKIT_SOURCE:-/workspace/.bb10-build/wpewebkit/wpewebkit-2.40.5}"
pool="${webkit_source}/Source/WebCore/platform/graphics/texmap/BitmapTexturePool.cpp"
texgl="${webkit_source}/Source/WebCore/platform/graphics/texmap/BitmapTextureGL.cpp"

for f in "${pool}" "${texgl}"; do
  if [[ ! -f "${f}" ]]; then
    echo "missing source: ${f}" >&2
    exit 1
  fi
done

# --- 1. Pool retention 3s -> 30s ---
if ! grep -q 'BB10BROWSER_TEXPOOL_RETENTION_V1' "${pool}"; then
  python3 - "${pool}" <<'PY'
import sys

path = sys.argv[1]
with open(path, 'r', encoding='utf-8') as f:
    text = f.read()

old = "static const Seconds releaseUnusedSecondsTolerance { 3_s };"
new = ("// BB10BROWSER_TEXPOOL_RETENTION_V1: keep unused textures much longer so\n"
       "// animated pages reuse instead of hammering the GPU driver with\n"
       "// create/delete cycles (fixed carveout pool on BB10 Adreno).\n"
       "static const Seconds releaseUnusedSecondsTolerance { 30_s };")
if old not in text:
    raise SystemExit("retention anchor not found")
text = text.replace(old, new, 1)
with open(path, 'w', encoding='utf-8') as f:
    f.write(text)
print("Pool retention 3s -> 30s.")
PY
else
  echo "Pool retention patch already applied."
fi

# --- 2. GL error + live-texture instrumentation ---
if ! grep -q 'BB10BROWSER_TEXGL_INSTRUMENT_V1' "${texgl}"; then
  python3 - "${texgl}" <<'PY'
import sys

path = sys.argv[1]
with open(path, 'r', encoding='utf-8') as f:
    text = f.read()

inc_anchor = '#include "BitmapTextureGL.h"\n'
if inc_anchor not in text:
    raise SystemExit("include anchor not found")
text = text.replace(inc_anchor, inc_anchor + '#include <cstdio> // BB10BROWSER_TEXGL_INSTRUMENT_V1\n', 1)

ns_anchor = "namespace WebCore {\n"
helpers = ns_anchor + """
// BB10BROWSER_TEXGL_INSTRUMENT_V1: the BB10 GPU driver dies (kernel reset)
// instead of failing gracefully when its pool is exhausted; surface every
// texture allocation result so the exhaustion is visible in logs first.
static int bb10LiveTextureCount;
static long long bb10LiveTextureBytes;
static unsigned bb10TextureAllocSeq;

static void bb10LogTextureEvent(const char* what, int width, int height, unsigned glError)
{
    if (glError != 0 || (bb10TextureAllocSeq % 32) == 0) {
        fprintf(stderr, "[WEBKIT] bb10 texGL %s seq=%u size=%dx%d live=%d liveMB=%lld err=0x%x\\n",
            what, bb10TextureAllocSeq, width, height, bb10LiveTextureCount,
            bb10LiveTextureBytes >> 20, glError);
        fflush(stderr); // survive the hard reset: child stderr is block-buffered
    }
}
"""
if ns_anchor not in text:
    raise SystemExit("namespace anchor not found")
text = text.replace(ns_anchor, helpers, 1)

alloc_anchor = "    glTexImage2D(GL_TEXTURE_2D, 0, m_internalFormat, m_textureSize.width(), m_textureSize.height(), 0, m_format, m_type, 0);\n}"
alloc_new = """    glTexImage2D(GL_TEXTURE_2D, 0, m_internalFormat, m_textureSize.width(), m_textureSize.height(), 0, m_format, m_type, 0);
    {
        unsigned glError = glGetError();
        bb10TextureAllocSeq++;
        bb10LiveTextureCount++;
        bb10LiveTextureBytes += 4ll * m_textureSize.width() * m_textureSize.height();
        m_bb10AccountedBytes = 4ll * m_textureSize.width() * m_textureSize.height();
        bb10LogTextureEvent("alloc", m_textureSize.width(), m_textureSize.height(), glError);
    }
}"""
if alloc_anchor not in text:
    raise SystemExit("glTexImage2D anchor not found")
text = text.replace(alloc_anchor, alloc_new, 1)

upload_anchor = """    glTexSubImage2D(GL_TEXTURE_2D, 0, targetRect.x(), targetRect.y(), targetRect.width(), targetRect.height(), m_format, m_type, data);
"""
upload_new = """    glTexSubImage2D(GL_TEXTURE_2D, 0, targetRect.x(), targetRect.y(), targetRect.width(), targetRect.height(), m_format, m_type, data);
    {
        unsigned glError = glGetError();
        if (glError != 0)
            bb10LogTextureEvent("upload-fail", targetRect.width(), targetRect.height(), glError);
    }
"""
if upload_anchor not in text:
    raise SystemExit("glTexSubImage2D anchor not found")
text = text.replace(upload_anchor, upload_new, 1)

dtor_anchor = """BitmapTextureGL::~BitmapTextureGL()
{
    if (m_id)
        glDeleteTextures(1, &m_id);
"""
dtor_new = """BitmapTextureGL::~BitmapTextureGL()
{
    if (m_id) {
        glDeleteTextures(1, &m_id);
        bb10LiveTextureCount--;
        bb10LiveTextureBytes -= m_bb10AccountedBytes;
    }
"""
if dtor_anchor not in text:
    raise SystemExit("destructor anchor not found")
text = text.replace(dtor_anchor, dtor_new, 1)

with open(path, 'w', encoding='utf-8') as f:
    f.write(text)
print("Instrumented BitmapTextureGL.")
PY

  header="${webkit_source}/Source/WebCore/platform/graphics/texmap/BitmapTextureGL.h"
  python3 - "${header}" <<'PY'
import sys

path = sys.argv[1]
with open(path, 'r', encoding='utf-8') as f:
    text = f.read()

if 'm_bb10AccountedBytes' in text:
    print("Header member already present.")
    raise SystemExit(0)

anchor = "    ClipStack m_clipStack;\n"
if anchor not in text:
    raise SystemExit("header member anchor not found")
text = text.replace(anchor, anchor + "    long long m_bb10AccountedBytes { 0 }; // BB10BROWSER_TEXGL_INSTRUMENT_V1\n", 1)
with open(path, 'w', encoding='utf-8') as f:
    f.write(text)
print("Added accounting member to BitmapTextureGL.h.")
PY
else
  echo "TexGL instrumentation already applied."
fi

echo "TEXTUREPOOL_PATCH_OK"
