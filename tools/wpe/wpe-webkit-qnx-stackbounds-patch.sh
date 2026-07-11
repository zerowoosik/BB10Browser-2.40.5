#!/usr/bin/env bash
# Replace the temporary QNX StackBounds approximation with measured stack
# bounds from procfs. This is needed before running JS-heavy pages: the
# frame +/- 1MB approximation can miss BB10's large WebProcess stack and turn
# JS recursion into a WebProcess SIGSEGV.
set -euo pipefail

webkit_source="${WEBKIT_SOURCE:?WEBKIT_SOURCE is required}"
stack_bounds="${webkit_source}/Source/WTF/wtf/StackBounds.cpp"
marker="BB10BROWSER_QNX_REAL_STACK_BOUNDS_V2"

if [[ ! -f "${stack_bounds}" ]]; then
  echo "StackBounds.cpp not found: ${stack_bounds}" >&2
  exit 20
fi

# The long-lived 2.40.5 source tree already carries the original inline
# procfs implementation. It is a real DCMD_PROC_TIDSTATUS measurement (not
# the old +/-1MB approximation), so preserve it instead of trying to migrate
# it through the helper-layout-only V2 transformer.
if grep -q 'BB10BROWSER_QNX_REAL_STACK_BOUNDS_V1' "${stack_bounds}" &&
    grep -q 'DCMD_PROC_TIDSTATUS' "${stack_bounds}" &&
    ! grep -q 'QNX has no pthread_getattr_np(). This is a JSC gate approximation' "${stack_bounds}"; then
  echo "QNX inline procfs StackBounds patch already present: ${stack_bounds}"
  exit 0
fi

if grep -q "${marker}" "${stack_bounds}" &&
    ! grep -Eq 'BB10BROWSER_QNX_REAL_STACK_BOUNDS_V1|static StackBounds qnxStackBoundsFromProcfs|return qnxStackBoundsFromProcfs\(thread\);' "${stack_bounds}"; then
  echo "QNX real StackBounds patch already present: ${stack_bounds}"
  exit 0
fi

echo "Patching StackBounds.cpp with real QNX stack bounds via DCMD_PROC_TIDSTATUS."
STACK_MARKER="${marker}" python3 - "${stack_bounds}" <<'PY'
from pathlib import Path
import os
import sys

path = Path(sys.argv[1])
marker = os.environ["STACK_MARKER"]
text = path.read_text()

legacy_helper_start = 'static StackBounds qnxStackBoundsFromProcfs(PlatformThreadHandle thread)'
legacy_marker = '// BB10BROWSER_QNX_REAL_STACK_BOUNDS_V1'
while legacy_helper_start in text:
    helper_start = text.index(legacy_helper_start)
    marker_index = text.find(legacy_marker, helper_start)
    if marker_index == -1:
        break

    start = text.rfind('#if defined(__QNXNTO__)', 0, helper_start)
    if start == -1:
        start = helper_start

    endif_index = text.find('#endif', marker_index)
    if endif_index == -1:
        raise SystemExit(f"BACKPORT ANCHOR FAILURE: legacy QNX helper endif not found in {path}")

    end = text.find('\n', endif_index)
    end = len(text) if end == -1 else end + 1
    if end < len(text) and text[end:end + 1] == '\n':
        end += 1

    text = text[:start] + text[end:]

include_anchors = [
    '#include "StackBounds.h"\n',
    '#include <wtf/StackBounds.h>\n',
]
include_block = '''#if defined(__QNXNTO__)
#include <devctl.h>
#include <errno.h>
#include <fcntl.h>
#include <stdint.h>
#include <string.h>
#include <sys/dcmd_proc.h>
#include <sys/procfs.h>
#include <unistd.h>
#endif
'''

if include_block not in text:
    for include_anchor in include_anchors:
        if include_anchor in text:
            text = text.replace(include_anchor, include_anchor + include_block, 1)
            break
    else:
        raise SystemExit(
            f"BACKPORT ANCHOR FAILURE: StackBounds include anchor not found in {path}")

helper_anchor = 'namespace WTF {\n\n'
qnx_helper = f'''#if defined(__QNXNTO__)
struct QNXStackBoundsData {{
    void* origin;
    void* bound;
}};

static QNXStackBoundsData qnxStackBoundsFromProcfs(PlatformThreadHandle thread)
{{
    procfs_status status;
    memset(&status, 0, sizeof(status));
    status.tid = thread;

    int fd = open("/proc/self/as", O_RDONLY);
    if (fd != -1) {{
        int rc = devctl(fd, DCMD_PROC_TIDSTATUS, &status, sizeof(status), nullptr);
        close(fd);
        if (rc == EOK && status.stkbase && status.stksize) {{
            uintptr_t stackBase = static_cast<uintptr_t>(status.stkbase);
            uintptr_t stackSize = static_cast<uintptr_t>(status.stksize);
            uintptr_t stackPointer = static_cast<uintptr_t>(status.sp);
            uintptr_t lower = stackBase >= stackSize ? stackBase - stackSize : 0;
            uintptr_t upper = stackBase;

            if (stackPointer && (stackPointer < lower || stackPointer > upper)) {{
                uintptr_t alternateLower = stackBase;
                uintptr_t alternateUpper = stackBase + stackSize;
                if (stackPointer >= alternateLower && stackPointer <= alternateUpper) {{
                    lower = alternateLower;
                    upper = alternateUpper;
                }}
            }}

            if (upper > lower)
                return {{ reinterpret_cast<void*>(upper), reinterpret_cast<void*>(lower) }};
        }}
    }}

    void* stackPointer = __builtin_frame_address(0);
    return {{
        static_cast<char*>(stackPointer) + 1 * MB,
        static_cast<char*>(stackPointer) - 1 * MB
    }};
}}
// {marker}

#endif

'''
helper_block = f'''namespace WTF {{

{qnx_helper}'''

if marker not in text:
    old_helper_start = '#if defined(__QNXNTO__)\\nstatic StackBounds qnxStackBoundsFromProcfs'
    old_helper_end = '// BB10BROWSER_QNX_REAL_STACK_BOUNDS_V1\\n\\n#endif\\n\\n'
    if old_helper_start in text and old_helper_end in text:
        start = text.index(old_helper_start)
        end = text.index(old_helper_end, start) + len(old_helper_end)
        text = text[:start] + qnx_helper + text[end:]
    elif helper_anchor in text:
        text = text.replace(helper_anchor, helper_block, 1)
    else:
        raise SystemExit(f"BACKPORT ANCHOR FAILURE: namespace anchor not found in {path}")

old_approx = '''#if defined(__QNXNTO__)
    UNUSED_PARAM(thread);
    // QNX has no pthread_getattr_np(). This is a JSC gate approximation;
    // replace with exact QNX stack bounds before relying on runtime limits.
    void* stackPointer = __builtin_frame_address(0);
    void* origin = static_cast<char*>(stackPointer) + 1 * MB;
    void* bound = static_cast<char*>(stackPointer) - 1 * MB;
    return StackBounds { origin, bound };
#else
    void* bound = nullptr;'''

new_real = '''#if defined(__QNXNTO__)
    auto qnxBounds = qnxStackBoundsFromProcfs(thread);
    return StackBounds { qnxBounds.origin, qnxBounds.bound };
#else
    void* bound = nullptr;'''

old_pristine = '''StackBounds StackBounds::newThreadStackBounds(PlatformThreadHandle thread)
{
    void* bound = nullptr;'''

new_pristine = '''StackBounds StackBounds::newThreadStackBounds(PlatformThreadHandle thread)
{
#if defined(__QNXNTO__)
    auto qnxBounds = qnxStackBoundsFromProcfs(thread);
    return StackBounds { qnxBounds.origin, qnxBounds.bound };
#else
    void* bound = nullptr;'''

old_real_v1 = '''#if defined(__QNXNTO__)
    return qnxStackBoundsFromProcfs(thread);
#else
    void* bound = nullptr;'''

if old_approx in text:
    text = text.replace(old_approx, new_real, 1)
elif old_real_v1 in text:
    text = text.replace(old_real_v1, new_real, 1)
elif old_pristine in text:
    text = text.replace(old_pristine, new_pristine, 1)
    old_tail = '''    return StackBounds { origin, bound };
}

#endif // OS(OPENBSD)'''
    new_tail = '''    return StackBounds { origin, bound };
#endif
}

#endif // OS(OPENBSD)'''
    if old_tail not in text:
        raise SystemExit(f"BACKPORT ANCHOR FAILURE: StackBounds function tail not found in {path}")
    text = text.replace(old_tail, new_tail, 1)
elif 'auto qnxBounds = qnxStackBoundsFromProcfs(thread);' in text and 'return StackBounds { qnxBounds.origin, qnxBounds.bound };' in text:
    pass
else:
    raise SystemExit(f"BACKPORT ANCHOR FAILURE: StackBounds QNX/pristine function anchor not found in {path}")

path.write_text(text)
PY

if ! grep -q "${marker}" "${stack_bounds}"; then
  echo "QNX real StackBounds marker was not written: ${stack_bounds}" >&2
  exit 30
fi

echo "QNX real StackBounds patch OK: ${stack_bounds}"
