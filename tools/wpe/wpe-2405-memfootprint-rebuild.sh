#!/usr/bin/env bash
# Targeted incremental rebuild of WPE 2.40.5 in the working volume:
# apply the QNX memoryFootprint patch, recompile WTF, relink libWPEWebKit.
#
# Runs INSIDE the build container with:
#   bb10-gcc9-work volume mounted at /work
#   bb10browser-workspace volume mounted at /workspace  (2.40.5 tree ONLY)
#   C:\bb10dev\BB10Browser mounted at /host-project
#
# Deliberately does NOT run the general build probe: that script now carries
# 2.42.x-era patch steps that must not touch the known-good 2.40.5 tree.
set -euo pipefail

toolchain_root="${BB10_GCC9_ROOT:-/work/tgxbb10-gcc9/root/qnx800}"
webkit_source="/workspace/.bb10-build/wpewebkit/wpewebkit-2.40.5"
build_dir="/workspace/.bb10-build/wpe-gcc9/configure-wpe-2.40.5-minimal"
jobs="${WPE_JOBS:-6}"

export QNX_HOST="${toolchain_root}/x86_64-linux"
export QNX_TARGET="${toolchain_root}/arm-blackberry-qnx8eabi"
export QNX_CONFIGURATION="/work/tgxbb10-gcc9/bbndk"
export QNX_PREBUILT="${QNX_HOST}/arm-blackberry-qnx8eabi"
export QNX_PREBUILT_GCCLIB="${QNX_HOST}/arm-blackberry-qnx8eabi/lib64/gcc/arm-blackberry-qnx8eabi/9.3.0"
export QNX_INC="${toolchain_root}/include"
export LD_LIBRARY_PATH="${QNX_HOST}/arm-blackberry-qnx8eabi/lib64:${LD_LIBRARY_PATH:-}"
export PATH="${toolchain_root}/bin:${PATH}"

if [[ ! -f "${build_dir}/build.ninja" ]]; then
  echo "Missing 2.40.5 build.ninja: ${build_dir}" >&2
  exit 20
fi

echo "Applying QNX memory footprint patch..."
WEBKIT_SOURCE="${webkit_source}" bash /host-project/tools/wpe/wpe-webkit-qnx-memfootprint-patch.sh

echo "Applying GPU texture pool patch..."
WEBKIT_SOURCE="${webkit_source}" bash /host-project/tools/wpe/wpe-webkit-qnx-texturepool-patch.sh

echo "Applying GPU texture budget backpressure patch..."
WEBKIT_SOURCE="${webkit_source}" bash /host-project/tools/wpe/wpe-webkit-qnx-texbudget-patch.sh

echo "Applying no-unpack-subimage patch..."
WEBKIT_SOURCE="${webkit_source}" bash /host-project/tools/wpe/wpe-webkit-qnx-nounpack-patch.sh

echo "Applying chunked-upload patch..."
WEBKIT_SOURCE="${webkit_source}" bash /host-project/tools/wpe/wpe-webkit-qnx-chunked-upload-patch.sh

echo "Applying no-rounded-clip patch..."
WEBKIT_SOURCE="${webkit_source}" bash /host-project/tools/wpe/wpe-webkit-qnx-noroundclip-patch.sh

echo "Applying audit fixes (shed-storm removal etc.)..."
WEBKIT_SOURCE="${webkit_source}" bash /host-project/tools/wpe/wpe-webkit-qnx-audit-fixes-patch.sh

echo "Applying superseded tile-update coalescing patch..."
WEBKIT_SOURCE="${webkit_source}" bash /host-project/tools/wpe/wpe-webkit-qnx-tile-coalesce-patch.sh

echo "Applying upload drain budget (1MB-per-finish)..."
WEBKIT_SOURCE="${webkit_source}" bash /host-project/tools/wpe/wpe-webkit-qnx-upload-budget-patch.sh

echo "Applying alloc drain budget (V3)..."
WEBKIT_SOURCE="${webkit_source}" bash /host-project/tools/wpe/wpe-webkit-qnx-alloc-budget-patch.sh

echo "Applying QNX cacheFlush (JIT kernel-trap fix)..."
WEBKIT_SOURCE="${webkit_source}" bash /host-project/tools/wpe/wpe-webkit-qnx-cacheflush-patch.sh

echo "Applying child-log shmem routing (vm_pageio mitigation)..."
WEBKIT_SOURCE="${webkit_source}" bash /host-project/tools/wpe/wpe-webkit-qnx-childlog-shmem-patch.sh

echo "Applying upload band knob..."
WEBKIT_SOURCE="${webkit_source}" bash /host-project/tools/wpe/wpe-webkit-qnx-upload-band-knob-patch.sh
grep -q 'BB10BROWSER_QNX_MEMORY_FOOTPRINT_V1' \
  "${webkit_source}/Source/WTF/wtf/generic/MemoryFootprintGeneric.cpp"

cd "${build_dir}"
echo "Incremental rebuild with -j${jobs}..."
# Explicit targets only: plain `ninja` (all) pulls in WebCoreTestSupport,
# which was never part of this tree's working build and fails to compile.
ninja -j "${jobs}" WTF
ninja -j "${jobs}" WebKit

lib="$(find "${build_dir}" -name 'libWPEWebKit-1.0.so.3.20.7' | head -1)"
echo "Relinked: $(ls -l "${lib}")"
if grep -ac 'BB10BROWSER_QNX_MEMORY_FOOTPRINT_V1' "${lib}" >/dev/null 2>&1; then
  echo "Marker present in relinked library."
fi
# A dep without SONAME gets linked by absolute container path and the device
# dlopen then fails with a bare "Library cannot be found" (b43 libz). This
# recurs on EVERY relink; fix it in place, then verify.
python3 /host-project/tools/wpe/fix-libz-needed.py "${lib}"
if readelf -d "${lib}" 2>/dev/null | grep NEEDED | grep -q '/workspace'; then
  echo "FATAL: relinked lib carries absolute /workspace NEEDED entries:" >&2
  readelf -d "${lib}" | grep NEEDED | grep '/workspace' >&2
  echo "Fix the dep's SONAME or patchelf --replace-needed before bundling." >&2
  exit 21
fi
echo "MEMFOOTPRINT_BUILD_OK"
