#!/usr/bin/env bash
set -euo pipefail

toolchain_root="${BB10_GCC9_ROOT:-/work/tgxbb10-gcc9/root/qnx800}"
deps_root="${WPE_DEPS_ROOT:-/workspace/.bb10-build/wpe-deps}"
prefix="${WPE_DEPS_PREFIX:-${deps_root}/qnx-arm}"
jobs="${WPE_DEPS_JOBS:-4}"
libxml2_version="${LIBXML2_VERSION:-2.10.4}"

libxml2_minor="${libxml2_version%.*}"
libxml2_archive="${deps_root}/src/libxml2-${libxml2_version}.tar.xz"
libxml2_url="${LIBXML2_URL:-https://download.gnome.org/sources/libxml2/${libxml2_minor}/libxml2-${libxml2_version}.tar.xz}"
libxml2_src="${deps_root}/src/libxml2-${libxml2_version}"
libxml2_build="${deps_root}/build/libxml2-${libxml2_version}-qnx-arm"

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

compiler_c="${toolchain_root}/bin/arm-blackberry-qnx8eabi-gcc"
ar="${toolchain_root}/bin/arm-blackberry-qnx8eabi-ar"
ranlib="${toolchain_root}/bin/arm-blackberry-qnx8eabi-ranlib"
strip="${toolchain_root}/bin/arm-blackberry-qnx8eabi-strip"
readelf="${toolchain_root}/bin/arm-blackberry-qnx8eabi-readelf"

for tool in curl tar make pkg-config "${compiler_c}" "${ar}" "${ranlib}" "${strip}"; do
  if ! command -v "${tool}" >/dev/null 2>&1; then
    echo "Missing required tool: ${tool}" >&2
    exit 30
  fi
done

mkdir -p "${deps_root}/src" "${deps_root}/build" "${prefix}"

if [[ ! -f "${libxml2_archive}" ]]; then
  echo "Downloading ${libxml2_url}"
  curl -L --fail --output "${libxml2_archive}" "${libxml2_url}"
else
  echo "Using existing archive: ${libxml2_archive}"
fi

if [[ ! -d "${libxml2_src}" ]]; then
  echo "Extracting ${libxml2_archive}"
  tar -xf "${libxml2_archive}" -C "${deps_root}/src"
fi

if [[ -f "${prefix}/include/libxml2/libxml/parser.h" && -f "${prefix}/lib/libxml2.so" ]]; then
  echo "libxml2 already installed: ${prefix}"
else
  echo "Building libxml2 ${libxml2_version} for QNX ARM..."
  rm -rf "${libxml2_build}"
  mkdir -p "${libxml2_build}"
  (
    cd "${libxml2_build}"
    env \
      CC="${compiler_c} --sysroot=${QNX_TARGET}" \
      AR="${ar}" \
      RANLIB="${ranlib}" \
      STRIP="${strip}" \
      CPPFLAGS="-I${prefix}/include -D__QNXNTO__" \
      CFLAGS="-O2 -fPIC" \
      LDFLAGS="-L${prefix}/lib -Wl,-rpath-link,${prefix}/lib -Wl,-rpath-link,${QNX_TARGET}/usr/lib" \
      LIBS="-lsocket" \
      PKG_CONFIG_SYSROOT_DIR= \
      PKG_CONFIG_LIBDIR="${prefix}/lib/pkgconfig:${QNX_TARGET}/usr/lib/pkgconfig:${QNX_TARGET}/usr/share/pkgconfig" \
      "${libxml2_src}/configure" \
        --host=arm-blackberry-qnx8eabi \
        --prefix="${prefix}" \
        --enable-shared \
        --disable-static \
        --without-python \
        --without-lzma \
        --without-zlib \
        --without-icu \
        --without-readline
    make -j "${jobs}"
    make install
  )
fi

export PKG_CONFIG_SYSROOT_DIR=
export PKG_CONFIG_LIBDIR="${prefix}/lib/pkgconfig:${QNX_TARGET}/usr/lib/pkgconfig:${QNX_TARGET}/usr/share/pkgconfig"

echo "Dependency prefix: ${prefix}"
pkg-config --modversion libxml-2.0

for file in "${prefix}/include/libxml2/libxml/parser.h" "${prefix}/lib/libxml2.so"; do
  if [[ ! -e "${file}" ]]; then
    echo "Missing expected libxml2 artifact: ${file}" >&2
    exit 50
  fi
done

file "${prefix}/lib/libxml2.so" || true
"${readelf}" -d "${prefix}/lib/libxml2.so" | grep -E 'NEEDED|SONAME' || true

echo "WPE LibXml2 dependency probe OK: ${prefix}"
