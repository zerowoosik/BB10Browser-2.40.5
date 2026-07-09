#!/usr/bin/env bash
# Disable GL_EXT_unpack_subimage on QNX/BB10.
#
# Evidence chain: kernel resets happen only with JS enabled, ~2-5s after
# commit (first JS-driven dirty-rect invalidations); a pre-death capture
# shows tile-aligned stride-garbage; the GPU texture-volume budget (b35)
# did not help. Partial-rect tile uploads are the one GL path that JS-on
# exercises heavily and JS-off barely touches: with GL_EXT_unpack_subimage
# advertised, BitmapTextureGL::updateContents uploads sub-rects via
# GL_UNPACK_ROW_LENGTH/SKIP_ROWS/SKIP_PIXELS — a classic broken path on
# 2012-era Adreno drivers. Forcing supportsUnpackSubimage=false makes
# WebKit take its existing contiguous-copy fallback for partial uploads.
#
# Also folds in the fflush for the b34 texGL instrumentation so the last
# pre-reset log lines survive (they were lost to 4KB block buffering).
set -euo pipefail

webkit_source="${WEBKIT_SOURCE:-/workspace/.bb10-build/wpewebkit/wpewebkit-2.40.5}"
ctx="${webkit_source}/Source/WebCore/platform/graphics/texmap/TextureMapperContextAttributes.cpp"
texgl="${webkit_source}/Source/WebCore/platform/graphics/texmap/BitmapTextureGL.cpp"

for f in "${ctx}" "${texgl}"; do
  [[ -f "${f}" ]] || { echo "missing source: ${f}" >&2; exit 1; }
done

if ! grep -q 'BB10BROWSER_QNX_NO_UNPACK_SUBIMAGE_V1' "${ctx}"; then
  python3 - "${ctx}" <<'PY'
import sys

path = sys.argv[1]
with open(path, 'r', encoding='utf-8') as f:
    text = f.read()

old = '        attributes.supportsUnpackSubimage = extensionsString.contains("GL_EXT_unpack_subimage"_s);\n'
new = """#if defined(__QNXNTO__)
        // BB10BROWSER_QNX_NO_UNPACK_SUBIMAGE_V1: the BB10 Adreno 225 driver
        // advertises GL_EXT_unpack_subimage but corrupts partial-row uploads
        // (tile-aligned stride garbage on screen followed by a kernel reset).
        // Force the contiguous-copy fallback for sub-rect texture uploads.
        attributes.supportsUnpackSubimage = false;
#else
        attributes.supportsUnpackSubimage = extensionsString.contains("GL_EXT_unpack_subimage"_s);
#endif
"""
if old not in text:
    raise SystemExit("supportsUnpackSubimage anchor not found")
text = text.replace(old, new, 1)
with open(path, 'w', encoding='utf-8') as f:
    f.write(text)
print("Disabled unpack-subimage on QNX.")
PY
else
  echo "Unpack-subimage patch already applied."
fi

# fflush for the texGL instrumentation (idempotent; instrumentation must exist).
# AUDIT_FIX6 gates the fflush to error paths and removes this step's anchor;
# skip when that fix is present.
if grep -q 'BB10BROWSER_TEXGL_INSTRUMENT_V1' "${texgl}" &&
    ! grep -q 'BB10BROWSER_AUDIT_FIX6' "${texgl}" &&
    ! grep -q 'fflush(stderr); // survive' "${texgl}"; then
  python3 - "${texgl}" <<'PY'
import sys

path = sys.argv[1]
with open(path, 'r', encoding='utf-8') as f:
    text = f.read()

anchor = "            bb10LiveTextureBytes.load() >> 20, glError);\n    }"
new = "            bb10LiveTextureBytes.load() >> 20, glError);\n        fflush(stderr); // survive the hard reset: child stderr is block-buffered\n    }"
if anchor not in text:
    raise SystemExit("texGL log anchor not found")
text = text.replace(anchor, new, 1)
with open(path, 'w', encoding='utf-8') as f:
    f.write(text)
print("Added fflush to texGL instrumentation.")
PY
else
  echo "texGL fflush already present or instrumentation missing."
fi

echo "NOUNPACK_PATCH_OK"
