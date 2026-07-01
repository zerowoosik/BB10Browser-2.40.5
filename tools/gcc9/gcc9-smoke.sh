#!/usr/bin/env bash
set -euo pipefail

toolchain_root="${BB10_GCC9_ROOT:-/work/tgxbb10-gcc9/root/qnx800}"

if [[ ! -d "${toolchain_root}" ]]; then
  echo "Missing GCC9 QNX toolchain root: ${toolchain_root}" >&2
  echo "Expected the previously verified bb10-gcc9-work volume layout." >&2
  echo "If the volume was reset, recreate/extract the toolchain before running this smoke." >&2
  exit 20
fi

export QNX_HOST="${toolchain_root}/x86_64-linux"
export QNX_TARGET="${toolchain_root}/arm-blackberry-qnx8eabi"
export QNX_CONFIGURATION="/work/tgxbb10-gcc9/bbndk"
export QNX_PREBUILT="${QNX_HOST}/arm-blackberry-qnx8eabi"
export QNX_PREBUILT_GCCLIB="${QNX_HOST}/arm-blackberry-qnx8eabi/lib64/gcc/arm-blackberry-qnx8eabi/9.3.0"
export QNX_INC="${toolchain_root}/include"
export LD_LIBRARY_PATH="${QNX_HOST}/arm-blackberry-qnx8eabi/lib64:${LD_LIBRARY_PATH:-}"
export PATH="${toolchain_root}/bin:${PATH}"

compiler="arm-blackberry-qnx8eabi-g++"
out_dir=".bb10-build/gcc9-smoke/out"
out="${out_dir}/jsc_gate_probe"

command -v "${compiler}"
"${compiler}" --version | head -n 1

mkdir -p "${out_dir}"

"${compiler}" \
  -std=gnu++17 \
  -O2 \
  -fPIC \
  -Wall \
  -Wextra \
  -o "${out}" \
  tools/gcc9/jsc_gate_probe.cpp \
  -lsocket

file "${out}" || true
if command -v arm-blackberry-qnx8eabi-readelf >/dev/null 2>&1; then
  arm-blackberry-qnx8eabi-readelf -d "${out}" | grep 'NEEDED' || true
fi

echo "GCC9 JSC gate smoke OK: ${out}"
