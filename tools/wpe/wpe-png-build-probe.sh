#!/usr/bin/env bash
set -euo pipefail

toolchain_root="${BB10_GCC9_ROOT:-/work/tgxbb10-gcc9/root/qnx800}"
deps_root="${WPE_DEPS_ROOT:-/workspace/.bb10-build/wpe-deps}"
prefix="${WPE_DEPS_PREFIX:-${deps_root}/qnx-arm}"
jobs="${WPE_DEPS_JOBS:-4}"
opt_flags="${WPE_OPT_FLAGS:--O2 -fPIC}"
force_rebuild="${WPE_FORCE_REBUILD:-0}"
zlib_version="${ZLIB_VERSION:-1.3.1}"
libpng_version="${LIBPNG_VERSION:-1.6.43}"

zlib_archive="${deps_root}/src/zlib-${zlib_version}.tar.gz"
zlib_url="${ZLIB_URL:-https://zlib.net/fossils/zlib-${zlib_version}.tar.gz}"
zlib_src="${deps_root}/src/zlib-${zlib_version}"
zlib_build="${deps_root}/build/zlib-${zlib_version}-qnx-arm"

libpng_archive="${deps_root}/src/libpng-${libpng_version}.tar.xz"
libpng_url="${LIBPNG_URL:-https://download.sourceforge.net/libpng/libpng-${libpng_version}.tar.xz}"
libpng_src="${deps_root}/src/libpng-${libpng_version}"
libpng_build="${deps_root}/build/libpng-${libpng_version}-qnx-arm"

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

download_if_missing() {
  local url="$1"
  local archive="$2"
  if [[ -f "${archive}" ]] && ! tar -tf "${archive}" >/dev/null 2>&1; then
    echo "Removing invalid archive: ${archive}"
    rm -f "${archive}"
  fi

  if [[ ! -f "${archive}" ]]; then
    local tmp_archive="${archive}.tmp"
    echo "Downloading ${url}"
    rm -f "${tmp_archive}"
    curl -L --fail --output "${tmp_archive}" "${url}"
    mv "${tmp_archive}" "${archive}"
  else
    echo "Using existing archive: ${archive}"
  fi
}

extract_if_missing() {
  local archive="$1"
  local src_dir="$2"
  if [[ ! -d "${src_dir}" ]]; then
    echo "Extracting ${archive}"
    tar -xf "${archive}" -C "${deps_root}/src"
  fi
}

download_if_missing "${zlib_url}" "${zlib_archive}"
extract_if_missing "${zlib_archive}" "${zlib_src}"

if [[ "${force_rebuild}" != "1" && -f "${prefix}/include/zlib.h" && -f "${prefix}/lib/libz.so" ]]; then
  echo "zlib already installed: ${prefix}"
else
  echo "Building zlib ${zlib_version} for QNX ARM..."
  rm -rf "${zlib_build}"
  mkdir -p "${zlib_build}"
  cp -a "${zlib_src}/." "${zlib_build}/"
  (
    cd "${zlib_build}"
    env \
      CHOST=arm-blackberry-qnx8eabi \
      CC="${compiler_c} --sysroot=${QNX_TARGET}" \
      AR="${ar}" \
      RANLIB="${ranlib}" \
      LDSHARED="${compiler_c} --sysroot=${QNX_TARGET} -shared" \
      CFLAGS="${opt_flags}" \
      LDFLAGS="-Wl,-rpath-link,${prefix}/lib -Wl,-rpath-link,${QNX_TARGET}/usr/lib" \
      ./configure \
        --prefix="${prefix}" \
        --shared
    make -j "${jobs}"
    make install
  )
fi

download_if_missing "${libpng_url}" "${libpng_archive}"
extract_if_missing "${libpng_archive}" "${libpng_src}"

if [[ "${force_rebuild}" != "1" && -f "${prefix}/include/png.h" && -f "${prefix}/lib/libpng16.so" ]]; then
  echo "libpng already installed: ${prefix}"
else
  echo "Building libpng ${libpng_version} for QNX ARM..."
  rm -rf "${libpng_build}"
  mkdir -p "${libpng_build}"
  (
    cd "${libpng_build}"
    env \
      CC="${compiler_c} --sysroot=${QNX_TARGET}" \
      AR="${ar}" \
      RANLIB="${ranlib}" \
      STRIP="${strip}" \
      CPPFLAGS="-I${prefix}/include -D__QNXNTO__" \
      CFLAGS="${opt_flags}" \
      LDFLAGS="-L${prefix}/lib -Wl,-rpath-link,${prefix}/lib -Wl,-rpath-link,${QNX_TARGET}/usr/lib" \
      LIBS="-lz -lm -lsocket" \
      PKG_CONFIG_SYSROOT_DIR= \
      PKG_CONFIG_LIBDIR="${prefix}/lib/pkgconfig:${QNX_TARGET}/usr/lib/pkgconfig:${QNX_TARGET}/usr/share/pkgconfig" \
      "${libpng_src}/configure" \
        --host=arm-blackberry-qnx8eabi \
        --prefix="${prefix}" \
        --enable-shared \
        --disable-static \
        --enable-arm-neon=yes
    make -j "${jobs}"
    make install
  )
fi

export PKG_CONFIG_SYSROOT_DIR=
export PKG_CONFIG_LIBDIR="${prefix}/lib/pkgconfig:${QNX_TARGET}/usr/lib/pkgconfig:${QNX_TARGET}/usr/share/pkgconfig"

echo "Dependency prefix: ${prefix}"
pkg-config --modversion zlib
pkg-config --modversion libpng

for file in "${prefix}/include/zlib.h" "${prefix}/lib/libz.so" "${prefix}/include/png.h" "${prefix}/lib/libpng16.so"; do
  if [[ ! -e "${file}" ]]; then
    echo "Missing expected zlib/libpng artifact: ${file}" >&2
    exit 50
  fi
done

for lib in "${prefix}/lib/libz.so" "${prefix}/lib/libpng16.so"; do
  file "${lib}" || true
  "${readelf}" -d "${lib}" | grep -E 'NEEDED|SONAME' || true
done

echo "WPE PNG dependency probe OK: ${prefix}"
