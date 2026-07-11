#!/usr/bin/env bash
# Build the real WPE 2.40.5 ARMv7 JIT in the existing named Docker volume.
#
# This is deliberately narrower than wpe-minimal-build-probe.sh: the latter
# contains compatibility work for other WebKit tracks, while this script only
# touches the known-good 2.40.5 source/build tree used by BB10Browser.
set -euo pipefail

toolchain_root="${BB10_GCC9_ROOT:-/work/tgxbb10-gcc9/root/qnx800}"
webkit_source="${WEBKIT_SOURCE:-/workspace/.bb10-build/wpewebkit/wpewebkit-2.40.5}"
build_dir="${WPE_BUILD_DIR:-/workspace/.bb10-build/wpe-gcc9/configure-wpe-2.40.5-minimal}"
icu_prefix="${WPE_ICU_PREFIX:-/workspace/.bb10-build/icu/qnx-arm-icu-66_1}"
deps_prefix="${WPE_DEPS_PREFIX:-/workspace/.bb10-build/wpe-deps/qnx-arm}"
bundle_root="${WPE_BUNDLE_ROOT:-/workspace/.bb10-build/wpe-runtime/qnx-arm-wpe-smoke}"
jobs="${WPE_JOBS:-8}"
script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
project_root="$(cd "${script_dir}/../.." && pwd)"

export QNX_HOST="${toolchain_root}/x86_64-linux"
export QNX_TARGET="${toolchain_root}/arm-blackberry-qnx8eabi"
export QNX_CONFIGURATION="/work/tgxbb10-gcc9/bbndk"
export QNX_PREBUILT="${QNX_HOST}/arm-blackberry-qnx8eabi"
export QNX_PREBUILT_GCCLIB="${QNX_HOST}/arm-blackberry-qnx8eabi/lib64/gcc/arm-blackberry-qnx8eabi/9.3.0"
export QNX_INC="${toolchain_root}/include"
export LD_LIBRARY_PATH="${QNX_HOST}/arm-blackberry-qnx8eabi/lib64:${LD_LIBRARY_PATH:-}"
export PATH="${toolchain_root}/bin:${PATH}"

[[ -f "${build_dir}/build.ninja" ]] || { echo "missing build graph: ${build_dir}" >&2; exit 20; }
[[ -d "${icu_prefix}/lib" ]] || { echo "missing ICU 66 prefix: ${icu_prefix}" >&2; exit 21; }
[[ -d "${deps_prefix}/lib" ]] || { echo "missing WPE dependency prefix: ${deps_prefix}" >&2; exit 22; }

apply_patch_script() {
    local name="$1"
    echo "Applying ${name}"
    WEBKIT_SOURCE="${webkit_source}" bash "${script_dir}/${name}"
}

# Reapply every load-bearing 2.40.5 runtime patch before the JIT relink. Most
# scripts are idempotent. In particular, cacheFlush must use QNX msync before
# any generated JIT code is allowed to run on the phone.
apply_patch_script wpe-webkit-qnx-memfootprint-patch.sh
apply_patch_script wpe-webkit-qnx-texturepool-patch.sh
apply_patch_script wpe-webkit-qnx-texbudget-patch.sh
apply_patch_script wpe-webkit-qnx-nounpack-patch.sh
apply_patch_script wpe-webkit-qnx-chunked-upload-patch.sh
apply_patch_script wpe-webkit-qnx-noroundclip-patch.sh
apply_patch_script wpe-webkit-qnx-audit-fixes-patch.sh
apply_patch_script wpe-webkit-qnx-tile-coalesce-patch.sh
apply_patch_script wpe-webkit-qnx-upload-budget-patch.sh
apply_patch_script wpe-webkit-qnx-alloc-budget-patch.sh
apply_patch_script wpe-webkit-qnx-cacheflush-patch.sh
apply_patch_script wpe-webkit-qnx-offlineasm-globaladdr-patch.sh
apply_patch_script wpe-webkit-qnx-inlineasm-elf-patch.sh
apply_patch_script wpe-webkit-qnx-childlog-shmem-patch.sh
apply_patch_script wpe-webkit-qnx-upload-band-knob-patch.sh
apply_patch_script wpe-webkit-qnx-runtime-tuning-patch.sh
apply_patch_script wpe-webkit-qnx-quiet-logging-patch.sh

# CMake regeneration intentionally happens after source patching. It enables
# baseline and DFG code, disables the C-loop, and regenerates build.ninja.
BB10_GCC9_ROOT="${toolchain_root}" WPE_BUILD_DIR="${build_dir}" \
    bash "${script_dir}/wpe-jit-reconfigure.sh"

# WebKit's generated LLInt extractor link lines omit transitive GLib
# dependencies in this QNX cross build. The extractor binaries are not run on
# x86: OfflineASM reads their embedded tables as binary data. Reapply the
# already-proven QNX link closure after every CMake regeneration.
echo "Patching generated Ninja link closure for QNX LLInt extractors"
WPE_DEPS_PREFIX_FOR_NINJA="${deps_prefix}" \
WPE_ICU_PREFIX_FOR_NINJA="${icu_prefix}" \
QNX_TARGET_FOR_NINJA="${QNX_TARGET}" \
python3 - "${build_dir}/build.ninja" <<'PY'
from pathlib import Path
import os
import sys

path = Path(sys.argv[1])
deps = os.environ["WPE_DEPS_PREFIX_FOR_NINJA"]
icu = os.environ["WPE_ICU_PREFIX_FOR_NINJA"]
qnx_target = os.environ["QNX_TARGET_FOR_NINJA"]
extra_flags = (
    f" -L{deps}/lib -L{icu}/lib"
    f" -Wl,-rpath-link,{deps}/lib"
    f" -Wl,-rpath-link,{icu}/lib"
    f" -Wl,-rpath-link,{qnx_target}/usr/lib"
)
extra_libs = (
    f" {deps}/lib/libintl.so.8"
    f" {deps}/lib/libgmodule-2.0.so.0.7400.7"
    f" {deps}/lib/libffi.so.9"
    f" {deps}/lib/libpcre2-8.so"
)

lines = []
for line in path.read_text().splitlines():
    if line.startswith("  LINK_FLAGS =") and f"-Wl,-rpath-link,{deps}/lib" not in line:
        line += extra_flags
    elif line.startswith("  LINK_LIBRARIES =") and "libpcre2-8.so" not in line:
        line += extra_libs
    lines.append(line)

lines.append("# BB10BROWSER_WPE_JIT_LINK_DEPS_V1")
path.write_text("\n".join(lines) + "\n")
PY

grep -q 'BB10BROWSER_WPE_JIT_LINK_DEPS_V1' "${build_dir}/build.ninja"
grep -q 'libpcre2-8.so' "${build_dir}/build.ninja"
grep -q 'BB10BROWSER_QNX_CACHEFLUSH_V1' \
    "${webkit_source}/Source/JavaScriptCore/assembler/ARMv7Assembler.h"
grep -q 'BB10BROWSER_QNX_OFFLINEASM_GLOBALADDR_V1' \
    "${webkit_source}/Source/JavaScriptCore/offlineasm/arm.rb"
grep -q 'BB10BROWSER_QNX_INLINEASM_ELF_V1' \
    "${webkit_source}/Source/WTF/wtf/InlineASM.h"
grep -q 'BB10BROWSER_UPLOAD_BAND_KNOB_V1' \
    "${webkit_source}/Source/WebCore/platform/graphics/texmap/BitmapTextureGL.cpp"
grep -q 'BB10BROWSER_SOUP_RUNTIME_TUNING_V1' \
    "${webkit_source}/Source/WebCore/platform/network/soup/SoupNetworkSession.cpp"
grep -q 'BB10BROWSER_MEMORY_RESOURCE_CACHE_V1' \
    "${webkit_source}/Source/WebKit/WebProcess/WebProcess.cpp"
grep -q 'BB10BROWSER_IPC_TRACE_GATE_V1' \
    "${webkit_source}/Source/WebKit/Platform/IPC/unix/ConnectionUnix.cpp"
grep -q 'BB10BROWSER_QUIET_TRACE_GATE_V1' \
    "${webkit_source}/Source/WebKit/UIProcess/WebPageProxy.cpp"

echo "Building WPE 2.40.5 JIT with -j${jobs}"
cd "${build_dir}"
ninja -j "${jobs}" WTF
ninja -j "${jobs}" WebKit

lib="$(find "${build_dir}" -name 'libWPEWebKit-1.0.so.3.20.7' -type f -print -quit)"
[[ -n "${lib}" && -f "${lib}" ]] || { echo "relinked WebKit library not found" >&2; exit 30; }

python3 "${project_root}/tools/wpe/fix-libz-needed.py" "${lib}"
if readelf -d "${lib}" 2>/dev/null | grep NEEDED | grep -q '/workspace'; then
    echo "FATAL: relinked WebKit has absolute /workspace NEEDED entries" >&2
    readelf -d "${lib}" | grep NEEDED | grep '/workspace' >&2
    exit 31
fi

grep -q '^ENABLE_JIT:BOOL=ON$' "${build_dir}/CMakeCache.txt"
grep -q '^ENABLE_DFG_JIT:BOOL=ON$' "${build_dir}/CMakeCache.txt"
grep -q '^ENABLE_C_LOOP:BOOL=OFF$' "${build_dir}/CMakeCache.txt"
grep -aFq 'BB10_WPE_UPLOAD_BAND_KB' "${lib}"
grep -aFq 'BB10_WPE_MAX_CONNECTIONS_PER_HOST' "${lib}"
grep -aFq 'BB10_WPE_MEMORY_RESOURCE_CACHE_MB' "${lib}"
grep -aFq 'BB10_WPE_NETWORK_TRACE' "${lib}"
grep -aFq 'BB10_WPE_DIAGNOSTIC_TRACE' "${lib}"
if grep -aFq '/accounts/1000/shared/misc/BB10browser/debug.log' "${lib}"; then
    echo "FATAL: WebKit DSO still writes directly to the shared flash debug.log" >&2
    exit 33
fi

jit_strings="$(grep -aoE 'ARMv7Assembler|ExecutableAllocator|JITCode' "${lib}" | wc -l || true)"
cloop_strings="$(grep -ao 'cloop' "${lib}" | wc -l || true)"
if [[ "${jit_strings}" -eq 0 ]]; then
    echo "FATAL: no JIT marker strings found in ${lib}" >&2
    exit 32
fi

echo "JIT_BINARY_VERIFY jit_strings=${jit_strings} cloop_strings=${cloop_strings}"
echo "UPLOAD_BAND_BINARY_VERIFY env=BB10_WPE_UPLOAD_BAND_KB"
echo "RUNTIME_TUNING_BINARY_VERIFY connections=present memory_cache=present network_trace=present ipc_trace=present quiet_trace=present flash_path=absent"
echo "CACHEFLUSH_SOURCE_VERIFY qnx_msync=present"
echo "WEBKIT_LIBRARY size=$(stat -c %s "${lib}") sha256=$(sha256sum "${lib}" | awk '{print $1}')"

# Stage the freshly linked runtime inside the same named workspace volume.
BB10_GCC9_ROOT="${toolchain_root}" \
WPE_BUILD_DIR="${build_dir}" \
WPE_DEPS_PREFIX="${deps_prefix}" \
WPE_ICU_PREFIX="${icu_prefix}" \
WPE_BUNDLE_ROOT="${bundle_root}" \
    bash "${script_dir}/wpe-runtime-bundle.sh"

bundle_lib="${bundle_root}/lib/libWPEWebKit-1.0.so.3"
[[ -f "${bundle_lib}" ]] || { echo "bundled WebKit library missing" >&2; exit 40; }
grep -aFq 'BB10_WPE_UPLOAD_BAND_KB' "${bundle_lib}"
grep -aFq 'BB10_WPE_MAX_CONNECTIONS_PER_HOST' "${bundle_lib}"
grep -aFq 'BB10_WPE_MEMORY_RESOURCE_CACHE_MB' "${bundle_lib}"
echo "BUNDLE_LIBRARY size=$(stat -c %s "${bundle_lib}") sha256=$(sha256sum "${bundle_lib}" | awk '{print $1}')"

# Rebuild the BB10 Screen backend from the same named volumes. This keeps the
# quiet normal-path logging change synchronized with the WebKit runtime and
# avoids the prohibitively slow host source bind mount.
BB10_GCC9_ROOT="${toolchain_root}" \
BB10_NDK_TARGET="${QNX_TARGET}" \
WPE_DEPS_PREFIX="${deps_prefix}" \
BB10_WPE_BACKEND_SOURCE="${project_root}/tools/wpe/wpe-bb10-backend-skeleton.c" \
BB10_WPE_BACKEND_OUT="${project_root}/.bb10-build/wpe-backend-bb10" \
    bash "${script_dir}/wpe-bb10-backend-build-probe.sh"
grep -aFq 'BB10_WPE_DIAGNOSTIC_TRACE' \
    "${project_root}/.bb10-build/wpe-backend-bb10/libWPEBackend-bb10.so"
echo "WPE_BACKEND_QUIET_LOGGING_VERIFY trace_gate=present"
echo "WPE_2405_JIT_BUILD_OK"
