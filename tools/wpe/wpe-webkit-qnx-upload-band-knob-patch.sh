#!/usr/bin/env bash
# BB10BROWSER_UPLOAD_BAND_KNOB_V1: make the 128KB upload band runtime-tunable.
#
# The b34-proven band split is a hard constant inside the chunked-upload
# patch. For the staged GL-relaxation experiments (user-directed), read the
# band size once from BB10_WPE_UPLOAD_BAND_KB (32..1024, default 128) so
# upload-band-kb.txt changes need no rebuild. 1024 on a 512px tile is
# effectively a whole-tile upload - the pattern that killed b34-era builds -
# so treat large values as experiments, never defaults.
set -euo pipefail

webkit_source="${WEBKIT_SOURCE:-/workspace/.bb10-build/wpewebkit/wpewebkit-2.40.5}"
texgl="${webkit_source}/Source/WebCore/platform/graphics/texmap/BitmapTextureGL.cpp"

[[ -f "${texgl}" ]] || { echo "missing source: ${texgl}" >&2; exit 1; }

if grep -q 'BB10BROWSER_UPLOAD_BAND_KNOB_V1' "${texgl}"; then
  echo "Upload-band knob already applied."
  echo "UPLOAD_BAND_KNOB_OK"
  exit 0
fi

python3 - "${texgl}" <<'PY'
import sys

path = sys.argv[1]
with open(path, 'r', encoding='utf-8') as f:
    text = f.read()

anchor = "            const int maxRowsPerChunk = std::max(1, (128 * 1024) / std::max(1, targetRect.width() * 4));"
if anchor not in text:
    raise SystemExit("band constant anchor not found")
replacement = """            // BB10BROWSER_UPLOAD_BAND_KNOB_V1: band size from env, read
            // once (default 128KB = the b34-proven split; clamped 32..1024).
            static const int bb10BandBytes = [] {
                const char* env = getenv("BB10_WPE_UPLOAD_BAND_KB");
                long kb = env ? atol(env) : 128;
                if (kb < 32)
                    kb = 32;
                if (kb > 1024)
                    kb = 1024;
                return (int)(kb * 1024);
            }();
            const int maxRowsPerChunk = std::max(1, bb10BandBytes / std::max(1, targetRect.width() * 4));"""
text = text.replace(anchor, replacement, 1)

with open(path, 'w', encoding='utf-8') as f:
    f.write(text)
print("Upload band knob installed.")
PY

echo "UPLOAD_BAND_KNOB_OK"
