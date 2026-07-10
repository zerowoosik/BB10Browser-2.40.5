#!/usr/bin/env bash
set -euo pipefail

toolchain_root="${BB10_GCC9_ROOT:-/work/tgxbb10-gcc9/root/qnx800}"
deps_prefix="${WPE_DEPS_PREFIX:-/workspace/.bb10-build/wpe-deps/qnx-arm}"
bb10_ndk_target="${BB10_NDK_TARGET:-/bbndk_api/target_10_3_1_995/qnx6}"
source_file="${BB10_WPE_BACKEND_SOURCE:-/host-project/tools/wpe/wpe-bb10-backend-skeleton.c}"
out_dir="${BB10_WPE_BACKEND_OUT:-/host-project/.bb10-build/wpe-backend-bb10}"
out_lib="${out_dir}/libWPEBackend-bb10.so"

export QNX_HOST="${toolchain_root}/x86_64-linux"
export QNX_TARGET="${toolchain_root}/arm-blackberry-qnx8eabi"
export QNX_CONFIGURATION="/work/tgxbb10-gcc9/bbndk"
export QNX_PREBUILT="${QNX_HOST}/arm-blackberry-qnx8eabi"
export QNX_PREBUILT_GCCLIB="${QNX_HOST}/arm-blackberry-qnx8eabi/lib64/gcc/arm-blackberry-qnx8eabi/9.3.0"
export QNX_INC="${toolchain_root}/include"
export LD_LIBRARY_PATH="${QNX_HOST}/arm-blackberry-qnx8eabi/lib64:${LD_LIBRARY_PATH:-}"
export PATH="${toolchain_root}/bin:${PATH}"

cc="${toolchain_root}/bin/arm-blackberry-qnx8eabi-gcc"
readelf="${toolchain_root}/bin/arm-blackberry-qnx8eabi-readelf"
nm="${toolchain_root}/bin/arm-blackberry-qnx8eabi-nm"

for path in \
  "${cc}" \
  "${readelf}" \
  "${nm}" \
  "${source_file}" \
  "${deps_prefix}/include/wpe-1.0/wpe/wpe.h" \
  "${deps_prefix}/lib/libwpe-1.0.so" \
  "${bb10_ndk_target}/usr/include/screen/screen.h" \
  "${bb10_ndk_target}/armle-v7/usr/lib/libscreen.so" \
  "${bb10_ndk_target}/armle-v7/usr/lib/libEGL.so"; do
  if [[ ! -e "${path}" ]]; then
    echo "Missing BB10 WPE backend build input: ${path}" >&2
    exit 20
  fi
done

mkdir -p "${out_dir}"

"${cc}" -std=gnu11 -Wall -Wextra -Werror -fPIC -shared \
  -I"${deps_prefix}/include/wpe-1.0" \
  -I"${bb10_ndk_target}/usr/include" \
  -I"${bb10_ndk_target}/../target-override/usr/include" \
  -I"${bb10_ndk_target}/../target-override/armle-v7/usr/include" \
  "${source_file}" \
  -o "${out_lib}" \
  -L"${deps_prefix}/lib" \
  -L"${bb10_ndk_target}/armle-v7/usr/lib" \
  -L"${bb10_ndk_target}/../target-override/armle-v7/usr/lib" \
  -Wl,-rpath-link,"${deps_prefix}/lib" \
  -Wl,-rpath-link,"${bb10_ndk_target}/armle-v7/usr/lib" \
  -Wl,-rpath-link,"${bb10_ndk_target}/../target-override/armle-v7/usr/lib" \
  -lwpe-1.0 \
  -lscreen \
  -lEGL \
  -lsocket

if ! grep -aFq 'BB10_BACKEND_RAM_PACING_V1' "${out_lib}"; then
  echo "Missing b80 RAM pacing marker in backend: ${out_lib}" >&2
  exit 21
fi
for forbidden in \
  '/accounts/1000/shared/misc/BB10browser/min-frame-dynamic.txt' \
  '/accounts/1000/shared/misc/BB10browser/backend-trace.log'; do
  if grep -aFq "${forbidden}" "${out_lib}"; then
    echo "Forbidden flash runtime path remains in backend: ${forbidden}" >&2
    exit 22
  fi
done
if ! grep -aFq '/dev/shmem/bb10browser-pacing.txt' "${out_lib}"; then
  echo "Missing b80 /dev/shmem pacing fallback in backend: ${out_lib}" >&2
  exit 23
fi

file "${out_lib}"
"${readelf}" -h "${out_lib}" | grep -E 'Class|Machine|OS/ABI'
"${readelf}" -d "${out_lib}" | grep -E 'NEEDED|SONAME|RPATH|RUNPATH' || true
"${nm}" -D "${out_lib}" | grep -E '_wpe_loader_interface|wpe_renderer_backend_egl_target_dispatch_frame_complete'

echo "BB10_WPE_BACKEND_RAM_PACING_OK: ${out_lib}"
echo "BB10_WPE_BACKEND_SKELETON_OK: ${out_lib}"
