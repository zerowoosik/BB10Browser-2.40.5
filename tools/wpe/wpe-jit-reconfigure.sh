#!/usr/bin/env bash
# b83: in-place CMake reconfigure turning the real JIT on.
# GPT's audit: the shipped binary was ENABLE_JIT=OFF / ENABLE_C_LOOP=ON all
# along - every JIT knob was placebo. Flip to ENABLE_JIT=ON with DFG code
# compiled (runtime default stays baseline via jsc-jit.txt), FTL off (no
# ARMv7 support). In-place so deps/configure cache survive; the JIT flag
# flip regenerates cmakeconfig.h and ninja rebuilds what depends on it.
set -euo pipefail

toolchain_root="${BB10_GCC9_ROOT:-/work/tgxbb10-gcc9/root/qnx800}"
build_dir="${WPE_BUILD_DIR:-/workspace/.bb10-build/wpe-gcc9/configure-wpe-2.40.5-minimal}"

export QNX_HOST="${toolchain_root}/x86_64-linux"
export QNX_TARGET="${toolchain_root}/arm-blackberry-qnx8eabi"
export QNX_CONFIGURATION="/work/tgxbb10-gcc9/bbndk"
export QNX_PREBUILT="${QNX_HOST}/arm-blackberry-qnx8eabi"
export QNX_PREBUILT_GCCLIB="${QNX_HOST}/arm-blackberry-qnx8eabi/lib64/gcc/arm-blackberry-qnx8eabi/9.3.0"
export QNX_INC="${toolchain_root}/include"
export LD_LIBRARY_PATH="${QNX_HOST}/arm-blackberry-qnx8eabi/lib64:${LD_LIBRARY_PATH:-}"
export PATH="${toolchain_root}/bin:${PATH}"

[[ -f "${build_dir}/build.ninja" ]] || { echo "missing build dir" >&2; exit 20; }

cd "${build_dir}"
cmake . \
  -DENABLE_JIT=ON \
  -DENABLE_DFG_JIT=ON \
  -DENABLE_FTL_JIT=OFF \
  -DENABLE_C_LOOP=OFF

echo "=== cache verification ==="
grep -e 'ENABLE_JIT:BOOL' -e 'ENABLE_DFG_JIT' -e 'ENABLE_C_LOOP:BOOL' CMakeCache.txt

echo "JIT_RECONFIGURE_OK"
