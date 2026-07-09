#!/usr/bin/env python3
"""Make the upload-drain event log unconditionally (V2).

bb10LogTextureEvent samples non-error events (seq % 32), which swallowed the
drain lines and made the b64 valve unverifiable from logs. Drains are rare
(tens per page) so print them directly; no fflush (FIX6: sync I/O only on
errors)."""
import sys

path = sys.argv[1] if len(sys.argv) > 1 else (
    "/workspace/.bb10-build/wpewebkit/wpewebkit-2.40.5/Source/WebCore/"
    "platform/graphics/texmap/BitmapTextureGL.cpp")
with open(path, encoding="utf-8") as f:
    text = f.read()

old = '                    bb10LogTextureEvent("upload-drain", (int)(bb10UploadedSinceDrain >> 10), 0, 0);\n'
new = ('                    fprintf(stderr, "[WEBKIT] bb10 texGL upload-drain kb=%lld live=%d liveMB=%lld\\n",\n'
       '                        bb10UploadedSinceDrain >> 10, bb10LiveTextureCount.load(),\n'
       '                        bb10LiveTextureBytes.load() >> 20); // BB10BROWSER_UPLOAD_BUDGET_V2: unconditional\n')

if "BB10BROWSER_UPLOAD_BUDGET_V2" in text:
    print("drain log already V2")
elif old not in text:
    raise SystemExit("drain log anchor not found")
else:
    with open(path, "w", encoding="utf-8") as f:
        f.write(text.replace(old, new, 1))
    print("drain log now unconditional (V2)")
