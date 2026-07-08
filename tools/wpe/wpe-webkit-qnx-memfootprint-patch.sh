#!/usr/bin/env bash
# Give WTF::memoryFootprint() a real QNX implementation.
#
# The 2.40.5 QNX build compiles wtf/generic/MemoryFootprintGeneric.cpp, which
# returns 0 on anything that is not Linux/FreeBSD bmalloc. MemoryPressureHandler
# therefore believes the WebProcess uses zero memory and never releases caches
# or runs pressure GC, even though the app configures a 384MB pressure budget.
# Sum the process's private anonymous mappings via /proc/self/as
# DCMD_PROC_MAPINFO (same procfs technique as the StackBounds patch).
set -euo pipefail

webkit_source="${WEBKIT_SOURCE:-/workspace/.bb10-build/wpewebkit/wpewebkit-2.40.5}"
footprint="${webkit_source}/Source/WTF/wtf/generic/MemoryFootprintGeneric.cpp"

if [[ ! -f "${footprint}" ]]; then
  echo "MemoryFootprintGeneric.cpp not found: ${footprint}" >&2
  exit 1
fi

if grep -q 'BB10BROWSER_QNX_MEMORY_FOOTPRINT_V1' "${footprint}"; then
  echo "QNX memory footprint patch already applied."
else
python3 - "${footprint}" <<'PY'
import sys

path = sys.argv[1]
with open(path, 'r', encoding='utf-8') as f:
    text = f.read()

include_anchor = "#include <wtf/Platform.h>\n"
include_block = include_anchor + """
#if defined(__QNXNTO__)
// BB10BROWSER_QNX_MEMORY_FOOTPRINT_V1 support headers.
#include <devctl.h>
#include <fcntl.h>
#include <stdlib.h>
#include <sys/mman.h>
#include <sys/procfs.h>
#include <unistd.h>
#endif
"""
if include_anchor not in text:
    raise SystemExit("Platform.h include anchor not found")
text = text.replace(include_anchor, include_block, 1)

old_body = """size_t memoryFootprint()
{
#if !USE(SYSTEM_MALLOC) && (OS(LINUX) || OS(FREEBSD))
    return bmalloc::api::memoryFootprint();
#else
    return 0;
#endif
}
"""
new_body = """size_t memoryFootprint()
{
#if !USE(SYSTEM_MALLOC) && (OS(LINUX) || OS(FREEBSD))
    return bmalloc::api::memoryFootprint();
#elif defined(__QNXNTO__)
    // BB10BROWSER_QNX_MEMORY_FOOTPRINT_V1
    // Sum this process's private anonymous mappings (malloc arenas, JS heap,
    // stacks). Without this MemoryPressureHandler reads 0 forever and never
    // frees memory, so usage grows until an external limit kills the process.
    int fd = open("/proc/self/as", O_RDONLY);
    if (fd < 0)
        return 0;

    int count = 0;
    if (devctl(fd, DCMD_PROC_MAPINFO, nullptr, 0, &count) != 0 || count <= 0) {
        close(fd);
        return 0;
    }

    count += 32; // headroom for mappings created after the count query
    procfs_mapinfo* maps = static_cast<procfs_mapinfo*>(
        calloc(static_cast<size_t>(count), sizeof(procfs_mapinfo)));
    if (!maps) {
        close(fd);
        return 0;
    }

    int filled = 0;
    int rc = devctl(fd, DCMD_PROC_MAPINFO, maps,
        static_cast<size_t>(count) * sizeof(procfs_mapinfo), &filled);
    close(fd);
    if (rc != 0 || filled <= 0) {
        free(maps);
        return 0;
    }
    if (filled > count)
        filled = count;

    uint64_t total = 0;
    for (int i = 0; i < filled; ++i) {
        if ((maps[i].flags & MAP_ANON) && !(maps[i].flags & MAP_SHARED))
            total += maps[i].size;
    }
    free(maps);
    return static_cast<size_t>(total);
#else
    return 0;
#endif
}
"""
if old_body not in text:
    raise SystemExit("memoryFootprint body anchor not found")
text = text.replace(old_body, new_body, 1)

with open(path, 'w', encoding='utf-8') as f:
    f.write(text)

print("Patched MemoryFootprintGeneric.cpp with QNX implementation.")
PY
fi

echo "QNX memory footprint patch done: ${footprint}"

# V3: count shared anonymous mappings too. The GL driver allocates texture
# and command memory as shared anon segments inside the WebProcess; excluding
# them hid roughly half of real usage (pidin data 136MB vs footprint 71MB),
# so MemoryPressureHandler stayed asleep while the runaway ran.
if ! grep -q 'BB10BROWSER_QNX_MEMORY_FOOTPRINT_V3' "${footprint}"; then
  python3 - "${footprint}" <<'PY'
import sys

path = sys.argv[1]
with open(path, 'r', encoding='utf-8') as f:
    text = f.read()

old = """        if ((maps[i].flags & MAP_ANON) && !(maps[i].flags & MAP_SHARED))
            total += maps[i].size;
"""
new = """        // BB10BROWSER_QNX_MEMORY_FOOTPRINT_V3: shared anon segments are the
        // GL driver's texture/command memory living in this process; they are
        // real usage and must count toward pressure decisions.
        if (maps[i].flags & MAP_ANON)
            total += maps[i].size;
"""
if old not in text:
    raise SystemExit("V3 anchor not found in MemoryFootprintGeneric.cpp")
text = text.replace(old, new, 1)
with open(path, 'w', encoding='utf-8') as f:
    f.write(text)
print("Footprint now counts shared anon (GL) mappings (V3).")
PY
else
  echo "Footprint V3 already applied."
fi

# V2: log measured footprint to stderr so device child logs show real numbers.
if ! grep -q 'BB10BROWSER_QNX_MEMORY_FOOTPRINT_LOG_V2' "${footprint}"; then
  python3 - "${footprint}" <<'PY'
import sys

path = sys.argv[1]
with open(path, 'r', encoding='utf-8') as f:
    text = f.read()

anchor = """    free(maps);
    return static_cast<size_t>(total);
"""
replacement = """    free(maps);
    // BB10BROWSER_QNX_MEMORY_FOOTPRINT_LOG_V2
    {
        static unsigned callCount = 0;
        if (callCount < 5 || (callCount % 12) == 0)
            fprintf(stderr, "[WEBKIT] bb10 memoryFootprint=%lluMB maps=%d\\n",
                (unsigned long long)(total >> 20), filled);
        callCount++;
    }
    return static_cast<size_t>(total);
"""
if anchor not in text:
    raise SystemExit("V2 anchor not found in MemoryFootprintGeneric.cpp")
text = text.replace(anchor, replacement, 1)

include_anchor = "#include <stdlib.h>\n"
if "#include <stdio.h>" not in text:
    text = text.replace(include_anchor, include_anchor + "#include <stdio.h>\n", 1)

with open(path, 'w', encoding='utf-8') as f:
    f.write(text)

print("Added footprint stderr logging (V2).")
PY
else
  echo "Footprint logging V2 already applied."
fi
