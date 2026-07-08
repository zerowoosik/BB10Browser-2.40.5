#!/usr/bin/env bash
# Disable the rounded-rect clip fragment shader on QNX/BB10.
#
# Audit candidate #2: the shader variant used for border-radius clipping
# runs a loop that dynamically indexes large uniform arrays (30 vec4 +
# 10 mat4) — a known weak spot of the 2012 Adreno GLES2 shader compiler,
# and it is compiled at first paint of pages like naver (rounded search
# box). Returning false from beginRoundedRectClip makes WebKit fall back
# to the scissor/stencil clip paths and the risky shader variant is
# never built.
set -euo pipefail

webkit_source="${WEBKIT_SOURCE:-/workspace/.bb10-build/wpewebkit/wpewebkit-2.40.5}"
tmgl="${webkit_source}/Source/WebCore/platform/graphics/texmap/TextureMapperGL.cpp"

[[ -f "${tmgl}" ]] || { echo "missing source: ${tmgl}" >&2; exit 1; }

if grep -q 'BB10BROWSER_QNX_NO_ROUNDCLIP_V1' "${tmgl}"; then
  echo "Rounded-clip patch already applied."
  echo "NOROUNDCLIP_PATCH_OK"
  exit 0
fi

python3 - "${tmgl}" <<'PY'
import sys

path = sys.argv[1]
with open(path, 'r', encoding='utf-8') as f:
    text = f.read()

anchor = """bool TextureMapperGL::beginRoundedRectClip(const TransformationMatrix& modelViewMatrix, const FloatRoundedRect& targetRect)
{
"""
new = """bool TextureMapperGL::beginRoundedRectClip(const TransformationMatrix& modelViewMatrix, const FloatRoundedRect& targetRect)
{
#if defined(__QNXNTO__)
    // BB10BROWSER_QNX_NO_ROUNDCLIP_V1: the rounded-rect clip shader loops
    // over dynamically indexed uniform arrays, which the BB10 Adreno GLES2
    // shader compiler handles poorly. Fall back to scissor/stencil clips.
    UNUSED_PARAM(modelViewMatrix);
    UNUSED_PARAM(targetRect);
    return false;
#endif
"""
if anchor not in text:
    raise SystemExit("beginRoundedRectClip anchor not found")
text = text.replace(anchor, new, 1)
with open(path, 'w', encoding='utf-8') as f:
    f.write(text)
print("Disabled rounded-rect clip shader on QNX.")
PY

echo "NOROUNDCLIP_PATCH_OK"
