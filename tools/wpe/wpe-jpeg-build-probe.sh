#!/usr/bin/env bash
set -euo pipefail

toolchain_root="${BB10_GCC9_ROOT:-/work/tgxbb10-gcc9/root/qnx800}"
deps_root="${WPE_DEPS_ROOT:-/workspace/.bb10-build/wpe-deps}"
prefix="${WPE_DEPS_PREFIX:-${deps_root}/qnx-arm}"
jobs="${WPE_DEPS_JOBS:-4}"
jpeg_version="${LIBJPEG_TURBO_VERSION:-2.1.5.1}"

jpeg_archive="${deps_root}/src/libjpeg-turbo-${jpeg_version}.tar.gz"
jpeg_url="${LIBJPEG_TURBO_URL:-https://github.com/libjpeg-turbo/libjpeg-turbo/archive/refs/tags/${jpeg_version}.tar.gz}"
jpeg_src="${deps_root}/src/libjpeg-turbo-${jpeg_version}"
jpeg_build="${deps_root}/build/libjpeg-turbo-${jpeg_version}-qnx-arm"
toolchain_file="/workspace/tools/jsc/qnx-gcc9-toolchain.cmake"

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
export BB10_EXTRA_FIND_ROOTS="${prefix}"

readelf="${toolchain_root}/bin/arm-blackberry-qnx8eabi-readelf"

for tool in curl tar cmake ninja "${toolchain_root}/bin/arm-blackberry-qnx8eabi-gcc"; do
  if ! command -v "${tool}" >/dev/null 2>&1; then
    echo "Missing required tool: ${tool}" >&2
    exit 30
  fi
done

mkdir -p "${deps_root}/src" "${deps_root}/build" "${prefix}"

if [[ ! -f "${jpeg_archive}" ]]; then
  echo "Downloading ${jpeg_url}"
  curl -L --fail --output "${jpeg_archive}" "${jpeg_url}"
else
  echo "Using existing archive: ${jpeg_archive}"
fi

if [[ ! -d "${jpeg_src}" ]]; then
  echo "Extracting ${jpeg_archive}"
  tar -xf "${jpeg_archive}" -C "${deps_root}/src"
fi

if [[ -f "${prefix}/include/jpeglib.h" && -f "${prefix}/lib/libjpeg.so" ]]; then
  echo "libjpeg-turbo already installed: ${prefix}"
else
  echo "Building libjpeg-turbo ${jpeg_version} for QNX ARM..."
  rm -rf "${jpeg_build}"
  cmake -S "${jpeg_src}" -B "${jpeg_build}" -G Ninja \
    -DCMAKE_TOOLCHAIN_FILE="${toolchain_file}" \
    -DCMAKE_BUILD_TYPE=Release \
    -DCMAKE_INSTALL_PREFIX="${prefix}" \
    -DENABLE_SHARED=ON \
    -DENABLE_STATIC=OFF \
    -DWITH_JPEG8=ON \
    -DWITH_SIMD=OFF \
    -DWITH_TURBOJPEG=OFF \
    -DWITH_JAVA=OFF \
    -DCMAKE_C_FLAGS="-O2 -fPIC" \
    -DCMAKE_EXE_LINKER_FLAGS="-lsocket"
  cmake --build "${jpeg_build}" --parallel "${jobs}"
  cmake --install "${jpeg_build}"
fi

echo "Dependency prefix: ${prefix}"
for file in "${prefix}/include/jpeglib.h" "${prefix}/lib/libjpeg.so"; do
  if [[ ! -e "${file}" ]]; then
    echo "Missing expected libjpeg-turbo artifact: ${file}" >&2
    exit 50
  fi
done

file "${prefix}/lib/libjpeg.so" || true
"${readelf}" -d "${prefix}/lib/libjpeg.so" | grep -E 'NEEDED|SONAME' || true

echo "WPE JPEG dependency probe OK: ${prefix}"
