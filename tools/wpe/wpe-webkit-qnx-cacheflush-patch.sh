#!/usr/bin/env bash
# BB10BROWSER_QNX_CACHEFLUSH_V1: give JSC's ARMv7 JIT a real QNX icache flush.
#
# Root cause of the b67/b68 phone deaths (the first sessions where JIT ever
# actually ran in the web process - the launcher wrapper had force-disabled
# it since b56): this port compiles with the OS(LINUX) branch of
# ARMv7Assembler::cacheFlush, whose linuxPageFlush fires the LINUX-only
# __ARM_NR_cacheflush syscall (svc 0x0 with r7=0xf0002) straight into the
# QNX kernel. That is an undefined kernel trap on QNX; the 2012 kernel
# wedges and the system watchdog hard-resets the phone. It detonates the
# moment JIT code patching happens (hydration), which matches both deaths.
#
# Fix: the canonical QNX primitive used by BlackBerry's own WebKit port -
# msync(addr, size, MS_SYNC | MS_INVALIDATE_ICACHE) - inserted as a
# __QNXNTO__ branch ahead of the Linux one.
set -euo pipefail

webkit_source="${WEBKIT_SOURCE:-/workspace/.bb10-build/wpewebkit/wpewebkit-2.40.5}"
asm="${webkit_source}/Source/JavaScriptCore/assembler/ARMv7Assembler.h"

[[ -f "${asm}" ]] || { echo "missing source: ${asm}" >&2; exit 1; }

if grep -q 'BB10BROWSER_QNX_CACHEFLUSH_V1' "${asm}"; then
  echo "QNX cacheFlush patch already applied."
  echo "CACHEFLUSH_PATCH_OK"
  exit 0
fi

python3 - "${asm}" <<'PY'
import sys

path = sys.argv[1]
with open(path, 'r', encoding='utf-8') as f:
    text = f.read()

# include for msync
inc_anchor = '#include "AssemblerBuffer.h"\n'
if inc_anchor not in text:
    raise SystemExit("include anchor not found")
text = text.replace(inc_anchor, inc_anchor +
    '#if defined(__QNXNTO__)\n'
    '#include <sys/mman.h> // BB10BROWSER_QNX_CACHEFLUSH_V1\n'
    '#endif\n', 1)

anchor = '''    static void cacheFlush(void* code, size_t size)
    {
#if OS(DARWIN)
        sys_cache_control(kCacheFunctionPrepareForExecution, code, size);
#elif OS(LINUX)'''
if anchor not in text:
    raise SystemExit("cacheFlush anchor not found")
replacement = '''    static void cacheFlush(void* code, size_t size)
    {
#if OS(DARWIN)
        sys_cache_control(kCacheFunctionPrepareForExecution, code, size);
#elif defined(__QNXNTO__)
        // BB10BROWSER_QNX_CACHEFLUSH_V1: the OS(LINUX) branch below fires
        // the Linux-only __ARM_NR_cacheflush syscall (svc 0 with
        // r7=0xf0002) into the QNX kernel - an undefined kernel trap that
        // wedges the 2012 kernel and watchdog-resets the phone as soon as
        // real JIT code patching runs. Use QNX's icache-invalidating msync
        // exactly the way BlackBerry's own WebKit port did: page-aligned
        // start (msync requires it), MS_INVALIDATE_ICACHE only.
        uintptr_t bb10FlushStart = reinterpret_cast<uintptr_t>(code);
        uintptr_t bb10FlushEnd = bb10FlushStart + size;
        bb10FlushStart &= ~(static_cast<uintptr_t>(pageSize()) - 1);
        msync(reinterpret_cast<void*>(bb10FlushStart),
            bb10FlushEnd - bb10FlushStart, MS_INVALIDATE_ICACHE);
#elif OS(LINUX)'''
text = text.replace(anchor, replacement, 1)

with open(path, 'w', encoding='utf-8') as f:
    f.write(text)
print("QNX cacheFlush installed.")
PY

echo "CACHEFLUSH_PATCH_OK"
