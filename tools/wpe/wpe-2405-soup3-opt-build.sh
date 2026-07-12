#!/usr/bin/env bash
set -euo pipefail

toolchain_root="${BB10_GCC9_ROOT:-/work/tgxbb10-gcc9/root/qnx800}"
webkit_source="${WEBKIT_SOURCE:-/workspace/.bb10-build/wpewebkit/wpewebkit-2.40.5}"
build_dir="${WPE_BUILD_DIR:-/workspace/.bb10-build/wpe-gcc9/configure-wpe-2.40.5-soup3-opt}"
icu_prefix="${WPE_ICU_PREFIX:-/workspace/.bb10-build/icu/qnx-arm-icu-66_1}"
deps_prefix="${WPE_DEPS_PREFIX:-/workspace/.bb10-build/wpe-deps-soup3-opt/qnx-arm}"
jobs="${WPE_JOBS:-8}"
resume="${WPE_RESUME:-0}"
script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
opt_flags="-O2 -march=armv7-a -mthumb -mtune=cortex-a15 -mfpu=neon -mfloat-abi=softfp -fomit-frame-pointer -Wno-ignored-attributes"

export QNX_HOST="${toolchain_root}/x86_64-linux"
export QNX_TARGET="${toolchain_root}/arm-blackberry-qnx8eabi"
export QNX_CONFIGURATION="/work/tgxbb10-gcc9/bbndk"
export QNX_PREBUILT="${QNX_HOST}/arm-blackberry-qnx8eabi"
export QNX_PREBUILT_GCCLIB="${QNX_HOST}/arm-blackberry-qnx8eabi/lib64/gcc/arm-blackberry-qnx8eabi/9.3.0"
export QNX_INC="${toolchain_root}/include"
export LD_LIBRARY_PATH="${QNX_HOST}/arm-blackberry-qnx8eabi/lib64:${LD_LIBRARY_PATH:-}"
export PATH="${toolchain_root}/bin:${PATH}"

[[ -f "${deps_prefix}/lib/pkgconfig/libsoup-3.0.pc" ]] || { echo "missing libsoup3 prefix: ${deps_prefix}" >&2; exit 20; }
[[ -f "${deps_prefix}/lib/libnghttp2.so" ]] || { echo "missing nghttp2: ${deps_prefix}" >&2; exit 21; }

if [[ "${resume}" != "1" ]]; then
  echo "Configuring WPE 2.40.5 API 2.0/Soup3 with verified ARMv7 Thumb-2 flags"
  BB10_GCC9_ROOT="${toolchain_root}" \
  WEBKIT_SOURCE="${webkit_source}" \
  WPE_BUILD_DIR="${build_dir}" \
  WPE_DEPS_PREFIX="${deps_prefix}" \
  WPE_ICU_PREFIX="${icu_prefix}" \
  WPE_USE_SOUP2=OFF \
  WPE_EXTRA_C_FLAGS="${opt_flags}" \
  WPE_EXTRA_CXX_FLAGS="${opt_flags}" \
    bash "${script_dir}/wpe-configure-probe.sh"
else
  [[ -f "${build_dir}/build.ninja" ]] || {
    echo "Resume requested but build.ninja is missing: ${build_dir}" >&2
    exit 22
  }
  echo "Resuming existing WPE Soup3 build without deleting named-volume objects"
fi

apply_patch_script() {
    local name="$1"
    echo "Applying ${name}"
    WEBKIT_SOURCE="${webkit_source}" bash "${script_dir}/${name}"
}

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

if [[ "${resume}" != "1" ]]; then
  BB10_GCC9_ROOT="${toolchain_root}" WPE_BUILD_DIR="${build_dir}" \
    bash "${script_dir}/wpe-jit-reconfigure.sh"
fi

echo "Patching QNX link closure and LLInt-only -O1"
WPE_DEPS_PREFIX_FOR_NINJA="${deps_prefix}" \
WPE_ICU_PREFIX_FOR_NINJA="${icu_prefix}" \
QNX_TARGET_FOR_NINJA="${QNX_TARGET}" \
python3 - "${build_dir}/build.ninja" <<'PY'
from pathlib import Path
import os
import re
import sys

path = Path(sys.argv[1])
deps = os.environ["WPE_DEPS_PREFIX_FOR_NINJA"]
icu = os.environ["WPE_ICU_PREFIX_FOR_NINJA"]
qnx_target = os.environ["QNX_TARGET_FOR_NINJA"]
target = "Source/JavaScriptCore/CMakeFiles/LowLevelInterpreterLib.dir/llint/LowLevelInterpreter.cpp.o"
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
in_llint = False
llint_seen = 0
for line in path.read_text().splitlines():
    if line.startswith("build "):
        in_llint = target in line
    if line.startswith("  LINK_FLAGS =") and f"-Wl,-rpath-link,{deps}/lib" not in line:
        line += extra_flags
    elif line.startswith("  LINK_LIBRARIES =") and "libpcre2-8.so" not in line:
        line += extra_libs
    elif in_llint and line.startswith("  FLAGS ="):
        llint_seen += 1
        updated = re.sub(r"(?<!\S)-O[023s](?!\S)", "-O1", line)
        if "-DRELEASE_WITHOUT_OPTIMIZATIONS" not in updated:
            updated += " -DRELEASE_WITHOUT_OPTIMIZATIONS"
        line = updated
    lines.append(line)

if llint_seen != 1:
    raise SystemExit(f"expected one LLInt flags line, found {llint_seen}")
if "# BB10BROWSER_SOUP3_OPT_LINK_AND_LLINT_O1_V1" not in lines:
    lines.append("# BB10BROWSER_SOUP3_OPT_LINK_AND_LLINT_O1_V1")
path.write_text("\n".join(lines) + "\n")
PY

grep -q 'BB10BROWSER_SOUP3_OPT_LINK_AND_LLINT_O1_V1' "${build_dir}/build.ninja"
grep -q '^ENABLE_JIT:BOOL=ON$' "${build_dir}/CMakeCache.txt"
grep -q '^ENABLE_DFG_JIT:BOOL=ON$' "${build_dir}/CMakeCache.txt"
grep -q '^ENABLE_FTL_JIT:BOOL=OFF$' "${build_dir}/CMakeCache.txt"
grep -q '^ENABLE_C_LOOP:BOOL=OFF$' "${build_dir}/CMakeCache.txt"
grep -q '^USE_SOUP2:BOOL=OFF$' "${build_dir}/CMakeCache.txt"

echo "Building WPE 2.40.5 Soup3/API 2.0 with -j${jobs}"
cd "${build_dir}"
ninja -j "${jobs}" WTF
ninja -j "${jobs}" WebKit
ninja -j "${jobs}" \
  bin/WPEWebProcess \
  bin/WPENetworkProcess \
  lib/libWPEInjectedBundle.so

lib="$(find "${build_dir}/lib" -maxdepth 1 -type f -name 'libWPEWebKit-2.0.so.*' -print | sort -V | tail -n 1)"
[[ -n "${lib}" && -f "${lib}" ]] || { echo "WPE API 2.0 DSO not found" >&2; exit 30; }
python3 /workspace/tools/wpe/fix-libz-needed.py "${lib}"
readelf -d "${lib}" | grep -q 'libsoup-3.0'
if readelf -d "${lib}" | grep NEEDED | grep -q 'libsoup-2.4'; then
    echo "FATAL: Soup2 dependency remains in API 2.0 DSO" >&2
    exit 31
fi
if readelf -d "${lib}" | grep NEEDED | grep -q '/workspace'; then
    echo "FATAL: absolute named-volume dependency remains" >&2
    exit 32
fi
grep -aFq 'BB10_WPE_UPLOAD_BAND_KB' "${lib}"
grep -aFq 'BB10_WPE_MAX_CONNECTIONS_PER_HOST' "${lib}"
grep -aFq 'BB10_WPE_MEMORY_RESOURCE_CACHE_MB' "${lib}"

echo "SOUP3_HTTP2_LINK_VERIFY"
readelf -d "${lib}" | grep -E 'SONAME|libsoup-3.0'
readelf -d "${deps_prefix}/lib/libsoup-3.0.so" | grep -E 'SONAME|libnghttp2'
echo "WPE_2405_SOUP3_OPT_BUILD_OK lib=${lib} size=$(stat -c %s "${lib}") sha256=$(sha256sum "${lib}" | awk '{print $1}')"

echo "Bundling WPE API 2.0/Soup3 runtime closure"
WPE_API_VERSION=2.0 \
WPE_BUILD_DIR="${build_dir}" \
WPE_DEPS_PREFIX="${deps_prefix}" \
WPE_ICU_PREFIX="${icu_prefix}" \
WPE_BUNDLE_ROOT=/workspace/.bb10-build/wpe-runtime/qnx-arm-wpe-soup3-opt \
  bash "${script_dir}/wpe-runtime-bundle.sh"

echo "Building optimized BB10 Screen/EGL backend"
BB10_GCC9_ROOT="${toolchain_root}" \
BB10_NDK_TARGET="${QNX_TARGET}" \
WPE_DEPS_PREFIX="${deps_prefix}" \
WPE_OPT_FLAGS="${opt_flags}" \
BB10_WPE_BACKEND_SOURCE="/workspace/tools/wpe/wpe-bb10-backend-skeleton.c" \
BB10_WPE_BACKEND_OUT="/workspace/.bb10-build/wpe-backend-bb10-soup3-opt" \
  bash "${script_dir}/wpe-bb10-backend-build-probe.sh"
