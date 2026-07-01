#!/usr/bin/env bash
set -euo pipefail

toolchain_root="${BB10_GCC9_ROOT:-/work/tgxbb10-gcc9/root/qnx800}"

if [[ ! -d "${toolchain_root}" ]]; then
  echo "Missing GCC9 QNX toolchain root: ${toolchain_root}" >&2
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

echo "== QNX GCC =="
for tool in arm-blackberry-qnx8eabi-gcc arm-blackberry-qnx8eabi-g++; do
  if command -v "${tool}" >/dev/null 2>&1; then
    path="$(command -v "${tool}")"
    echo "${tool}: ${path}"
    file "${path}" || true
    "${tool}" --version | head -n 1
  else
    echo "${tool}: missing"
  fi
done

echo "== QNX Clang candidates in PATH =="
for tool in arm-blackberry-qnx8eabi-clang arm-blackberry-qnx8eabi-clang++ clang clang++; do
  if command -v "${tool}" >/dev/null 2>&1; then
    path="$(command -v "${tool}")"
    echo "${tool}: ${path}"
    file "${path}" || true
    "${tool}" --version | head -n 3 || true
  else
    echo "${tool}: missing"
  fi
done

echo "== Toolchain clang-like files =="
find "${toolchain_root}" -maxdepth 5 -type f \
  \( -name '*clang*' -o -name 'qcc' -o -name 'q++' \) \
  | sort \
  | sed -n '1,120p'

echo "== Toolchain bin sample =="
find "${toolchain_root}/bin" -maxdepth 1 -type f \
  | sed 's#^.*/##' \
  | sort \
  | sed -n '1,160p'
