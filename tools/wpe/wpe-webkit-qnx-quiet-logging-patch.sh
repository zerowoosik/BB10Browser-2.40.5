#!/usr/bin/env bash
# Keep failure diagnostics, but make the historical BB10 bring-up traces
# opt-in and stderr-only. In particular, no WebKit source may open the shared
# flash debug.log directly; the app owns that one buffered black-box log.
set -euo pipefail

webkit_source="${WEBKIT_SOURCE:-/workspace/.bb10-build/wpewebkit/wpewebkit-2.40.5}"

python3 - "${webkit_source}" <<'PY'
from pathlib import Path
import sys

root = Path(sys.argv[1])
trace_functions = {
    "Source/WebKit/UIProcess/WebPageProxy.cpp": "bb10BrowserTrace",
    "Source/WebKit/UIProcess/API/wpe/WPEView.cpp": "bb10BrowserTrace",
    "Source/WebKit/UIProcess/API/glib/WebKitWebContext.cpp": "bb10BrowserTrace",
    "Source/WebKit/UIProcess/API/glib/WebKitWebsiteDataManager.cpp": "bb10BrowserTrace",
    "Source/WebKit/UIProcess/API/glib/WebKitWebView.cpp": "bb10BrowserTrace",
    "Source/WebKit/UIProcess/Launcher/ProcessLauncher.cpp": "bb10ProcessLauncherTrace",
    "Source/WebKit/UIProcess/Launcher/glib/ProcessLauncherGLib.cpp": "bb10ProcessLauncherGLibTrace",
    "Source/WebKit/UIProcess/WebProcessPool.cpp": "bb10BrowserTrace",
    "Source/WebKit/UIProcess/AuxiliaryProcessProxy.cpp": "bb10AuxiliaryTrace",
}

marker = "BB10BROWSER_QUIET_TRACE_GATE_V1"

def replace_function(path: Path, name: str) -> None:
    text = path.read_text(encoding="utf-8")
    if "#include <stdlib.h>" not in text and "#include <cstdlib>" not in text:
        include_anchor = "#include <stdio.h>\n"
        if include_anchor not in text:
            raise SystemExit(f"stdio include anchor missing: {path}")
        text = text.replace(include_anchor, include_anchor + "#include <stdlib.h>\n", 1)
    signature = f"static void {name}(const char* format, ...)"
    start = text.find(signature)
    if start < 0:
        raise SystemExit(f"trace function anchor missing: {path}: {name}")
    brace = text.find("{", start + len(signature))
    if brace < 0:
        raise SystemExit(f"trace function body missing: {path}: {name}")
    depth = 0
    end = -1
    for index in range(brace, len(text)):
        char = text[index]
        if char == "{":
            depth += 1
        elif char == "}":
            depth -= 1
            if depth == 0:
                end = index + 1
                break
    if end < 0:
        raise SystemExit(f"unbalanced trace function body: {path}: {name}")
    if marker in text[start:end]:
        return
    replacement = f'''static void {name}(const char* format, ...)
{{
    // {marker}: default-off, stderr-only diagnostic escape hatch. Never
    // reopen /accounts/.../debug.log from WebKit for normal milestones.
    static int enabled = -1;
    if (enabled < 0) {{
        const char* value = getenv("BB10_WPE_DIAGNOSTIC_TRACE");
        enabled = value && value[0] == '1';
    }}
    if (!enabled)
        return;

    fprintf(stderr, "[WEBKIT] {name} ");
    va_list args;
    va_start(args, format);
    vfprintf(stderr, format, args);
    va_end(args);
    fputc('\\n', stderr);
}}
'''
    path.write_text(text[:start] + replacement + text[end:], encoding="utf-8")

for relative, name in trace_functions.items():
    path = root / relative
    if not path.is_file():
        raise SystemExit(f"missing source: {path}")
    replace_function(path, name)

def replace_once(relative: str, old: str, new: str, label: str) -> None:
    path = root / relative
    text = path.read_text(encoding="utf-8")
    if label in text:
        return
    if old not in text:
        raise SystemExit(f"quiet logging anchor missing: {path}: {label}")
    path.write_text(text.replace(old, new, 1), encoding="utf-8")

replace_once(
    "Source/WTF/wtf/generic/MemoryFootprintGeneric.cpp",
    '''        if (callCount < 5 || (callCount % 12) == 0)
            fprintf(stderr, "[WEBKIT] bb10 memoryFootprint=%lluMB maps=%d\\n",
                (unsigned long long)(total >> 20), filled);
''',
    '''        const char* bb10Diagnostic = getenv("BB10_WPE_DIAGNOSTIC_TRACE"); // BB10BROWSER_QUIET_FOOTPRINT_V1
        if (bb10Diagnostic && bb10Diagnostic[0] == '1' &&
            (callCount < 5 || (callCount % 12) == 0))
            fprintf(stderr, "[WEBKIT] bb10 memoryFootprint=%lluMB maps=%d\\n",
                (unsigned long long)(total >> 20), filled);
''',
    "BB10BROWSER_QUIET_FOOTPRINT_V1")

replace_once(
    "Source/WebCore/platform/graphics/texmap/BitmapTextureGL.cpp",
    '''    if (glError != 0 || (bb10TextureAllocSeq % 32) == 0) {
''',
    '''    const char* bb10Diagnostic = getenv("BB10_WPE_DIAGNOSTIC_TRACE"); // BB10BROWSER_QUIET_TEXGL_V1
    if (glError != 0 || (bb10Diagnostic && bb10Diagnostic[0] == '1' &&
        (bb10TextureAllocSeq % 32) == 0)) {
''',
    "BB10BROWSER_QUIET_TEXGL_V1")

replace_once(
    "Source/WebCore/platform/graphics/texmap/BitmapTextureGL.cpp",
    '''                    fprintf(stderr, "[WEBKIT] bb10 texGL upload-drain kb=%lld live=%d liveMB=%lld\\n",
                        bb10UploadedSinceDrain >> 10, bb10LiveTextureCount.load(),
                        bb10LiveTextureBytes.load() >> 20); // BB10BROWSER_UPLOAD_BUDGET_V2: unconditional
''',
    '''                    const char* bb10Diagnostic = getenv("BB10_WPE_DIAGNOSTIC_TRACE"); // BB10BROWSER_QUIET_UPLOAD_DRAIN_V1
                    if (bb10Diagnostic && bb10Diagnostic[0] == '1')
                        fprintf(stderr, "[WEBKIT] bb10 texGL upload-drain kb=%lld live=%d liveMB=%lld\\n",
                            bb10UploadedSinceDrain >> 10, bb10LiveTextureCount.load(),
                            bb10LiveTextureBytes.load() >> 20);
''',
    "BB10BROWSER_QUIET_UPLOAD_DRAIN_V1")

replace_once(
    "Source/WebCore/platform/graphics/texmap/BitmapTextureGL.cpp",
    '''        fprintf(stderr, "[WEBKIT] bb10 texture budget = %lldMB\\n", budget >> 20);
''',
    '''        const char* bb10Diagnostic = getenv("BB10_WPE_DIAGNOSTIC_TRACE"); // BB10BROWSER_QUIET_TEXTURE_BUDGET_V1
        if (bb10Diagnostic && bb10Diagnostic[0] == '1')
            fprintf(stderr, "[WEBKIT] bb10 texture budget = %lldMB\\n", budget >> 20);
''',
    "BB10BROWSER_QUIET_TEXTURE_BUDGET_V1")

replace_once(
    "Source/WebCore/platform/graphics/texmap/coordinated/CoordinatedBackingStoreTile.cpp",
    '''        fprintf(stderr, "[WEBKIT] bb10 tile-coalesce enabled=%d\\n", enabled);
''',
    '''        const char* bb10Diagnostic = getenv("BB10_WPE_DIAGNOSTIC_TRACE"); // BB10BROWSER_QUIET_TILE_CONFIG_V1
        if (bb10Diagnostic && bb10Diagnostic[0] == '1')
            fprintf(stderr, "[WEBKIT] bb10 tile-coalesce enabled=%d\\n", enabled);
''',
    "BB10BROWSER_QUIET_TILE_CONFIG_V1")

replace_once(
    "Source/WebCore/platform/graphics/texmap/coordinated/CoordinatedBackingStoreTile.cpp",
    '''            fprintf(stderr, "[WEBKIT] bb10 tile-coalesce removed=%u savedPixels=%llu totalRemoved=%llu totalPixels=%llu queued=%zu\\n",
                removed, savedPixels, bb10TileCoalescedUpdates,
                bb10TileCoalescedPixels, m_updates.size());
''',
    '''            const char* bb10Diagnostic = getenv("BB10_WPE_DIAGNOSTIC_TRACE"); // BB10BROWSER_QUIET_TILE_STATS_V1
            if (bb10Diagnostic && bb10Diagnostic[0] == '1')
                fprintf(stderr, "[WEBKIT] bb10 tile-coalesce removed=%u savedPixels=%llu totalRemoved=%llu totalPixels=%llu queued=%zu\\n",
                    removed, savedPixels, bb10TileCoalescedUpdates,
                    bb10TileCoalescedPixels, m_updates.size());
''',
    "BB10BROWSER_QUIET_TILE_STATS_V1")

replace_once(
    "Source/WebCore/platform/network/soup/SoupNetworkSession.cpp",
    '''    g_printerr("[WEBKIT] bb10NetworkConfig max_total=%d max_per_host=%d trace=%d\\n",
        maxConnections, maxConnectionsPerHost, bb10Trace ? 1 : 0);
''',
    '''    const char* bb10Diagnostic = g_getenv("BB10_WPE_DIAGNOSTIC_TRACE"); // BB10BROWSER_QUIET_NETWORK_CONFIG_V1
    if (bb10Trace || (bb10Diagnostic && bb10Diagnostic[0] == '1'))
        g_printerr("[WEBKIT] bb10NetworkConfig max_total=%d max_per_host=%d trace=%d\\n",
            maxConnections, maxConnectionsPerHost, bb10Trace ? 1 : 0);
''',
    "BB10BROWSER_QUIET_NETWORK_CONFIG_V1")

replace_once(
    "Source/WebKit/WebProcess/WebProcess.cpp",
    '''    fprintf(stderr, "[WEBKIT] bb10MemoryResourceCache requested_mb=%ld mode=%s effective_mb=%u disk_cache=unchanged back_forward=%u\\n",
        bb10CacheMB, bb10CacheMB < 0 ? "auto" : "exact",
        cacheTotalCapacity >> 20, backForwardCacheSize);
''',
    '''    const char* bb10Diagnostic = getenv("BB10_WPE_DIAGNOSTIC_TRACE"); // BB10BROWSER_QUIET_MEMORY_CACHE_V1
    if (bb10Diagnostic && bb10Diagnostic[0] == '1')
        fprintf(stderr, "[WEBKIT] bb10MemoryResourceCache requested_mb=%ld mode=%s effective_mb=%u disk_cache=unchanged back_forward=%u\\n",
            bb10CacheMB, bb10CacheMB < 0 ? "auto" : "exact",
            cacheTotalCapacity >> 20, backForwardCacheSize);
''',
    "BB10BROWSER_QUIET_MEMORY_CACHE_V1")

print(f"Quieted {len(trace_functions)} direct UIProcess trace functions and normal child diagnostics.")
PY

if grep -RIl '/accounts/1000/shared/misc/BB10browser/debug.log' \
    "${webkit_source}/Source" | grep -q .; then
    echo "FATAL: WebKit source still contains a direct shared debug.log path" >&2
    grep -RIl '/accounts/1000/shared/misc/BB10browser/debug.log' \
        "${webkit_source}/Source" >&2
    exit 2
fi

count="$(grep -Rhl 'BB10BROWSER_QUIET_TRACE_GATE_V1' \
    "${webkit_source}/Source/WebKit/UIProcess" | wc -l)"
[[ "${count}" -eq 9 ]] || {
    echo "FATAL: expected 9 quiet UIProcess trace gates, found ${count}" >&2
    exit 3
}

echo "WPE_QUIET_LOGGING_PATCH_OK direct_trace_gates=${count} flash_paths=0"
