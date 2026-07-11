#!/usr/bin/env bash
set -euo pipefail

toolchain_root="${BB10_GCC9_ROOT:-/work/tgxbb10-gcc9/root/qnx800}"
deps_root="${WPE_DEPS_ROOT:-/workspace/.bb10-build/wpe-deps}"
prefix="${WPE_DEPS_PREFIX:-${deps_root}/qnx-arm}"
jobs="${WPE_DEPS_JOBS:-4}"
webp_version="${WEBP_VERSION:-1.3.2}"
opt_flags="${WPE_OPT_FLAGS:--O2 -fPIC}"
force_rebuild="${WPE_FORCE_REBUILD:-0}"

webp_archive="${deps_root}/src/libwebp-${webp_version}.tar.gz"
webp_url="${WEBP_URL:-https://storage.googleapis.com/downloads.webmproject.org/releases/webp/libwebp-${webp_version}.tar.gz}"
webp_src="${deps_root}/src/libwebp-${webp_version}"
webp_build="${deps_root}/build/libwebp-${webp_version}-qnx-arm"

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
compiler_cxx="${toolchain_root}/bin/arm-blackberry-qnx8eabi-g++"
ar="${toolchain_root}/bin/arm-blackberry-qnx8eabi-ar"
ranlib="${toolchain_root}/bin/arm-blackberry-qnx8eabi-ranlib"
strip="${toolchain_root}/bin/arm-blackberry-qnx8eabi-strip"
readelf="${toolchain_root}/bin/arm-blackberry-qnx8eabi-readelf"

for tool in curl tar make pkg-config "${compiler_c}" "${compiler_cxx}" "${ar}" "${ranlib}" "${strip}"; do
  if ! command -v "${tool}" >/dev/null 2>&1; then
    echo "Missing required tool: ${tool}" >&2
    exit 30
  fi
done

mkdir -p "${deps_root}/src" "${deps_root}/build" "${prefix}"

if [[ -f "${webp_archive}" ]] && ! tar -tf "${webp_archive}" >/dev/null 2>&1; then
  echo "Removing invalid archive: ${webp_archive}"
  rm -f "${webp_archive}"
fi

if [[ ! -f "${webp_archive}" ]]; then
  tmp_archive="${webp_archive}.tmp"
  echo "Downloading ${webp_url}"
  rm -f "${tmp_archive}"
  curl -L --fail --output "${tmp_archive}" "${webp_url}"
  mv "${tmp_archive}" "${webp_archive}"
else
  echo "Using existing archive: ${webp_archive}"
fi

if [[ ! -d "${webp_src}" ]]; then
  echo "Extracting ${webp_archive}"
  tar -xf "${webp_archive}" -C "${deps_root}/src"
fi

if [[ "${force_rebuild}" != "1" && -f "${prefix}/include/webp/decode.h" && -f "${prefix}/lib/libwebp.so" && -f "${prefix}/lib/libwebpdemux.so" ]]; then
  echo "libwebp already installed: ${prefix}"
else
  echo "Building libwebp ${webp_version} for QNX ARM..."
  rm -rf "${webp_build}"
  mkdir -p "${webp_build}"
  (
    cd "${webp_build}"
    env \
      CC="${compiler_c} --sysroot=${QNX_TARGET}" \
      CXX="${compiler_cxx} --sysroot=${QNX_TARGET}" \
      AR="${ar}" \
      RANLIB="${ranlib}" \
      STRIP="${strip}" \
      CPPFLAGS="-I${prefix}/include -D__QNXNTO__" \
      CFLAGS="${opt_flags}" \
      CXXFLAGS="${opt_flags}" \
      LDFLAGS="-L${prefix}/lib -Wl,-rpath-link,${prefix}/lib -Wl,-rpath-link,${QNX_TARGET}/usr/lib" \
      LIBS="-lm -lsocket" \
      PKG_CONFIG_SYSROOT_DIR= \
      PKG_CONFIG_LIBDIR="${prefix}/lib/pkgconfig:${QNX_TARGET}/usr/lib/pkgconfig:${QNX_TARGET}/usr/share/pkgconfig" \
      "${webp_src}/configure" \
        --host=arm-blackberry-qnx8eabi \
        --prefix="${prefix}" \
        --enable-shared \
        --disable-static \
        --disable-gl \
        --disable-sdl \
        --disable-png \
        --disable-jpeg \
        --disable-tiff \
        --disable-gif
    make -j "${jobs}"
    make install
  )
fi

export PKG_CONFIG_SYSROOT_DIR=
export PKG_CONFIG_LIBDIR="${prefix}/lib/pkgconfig:${QNX_TARGET}/usr/lib/pkgconfig:${QNX_TARGET}/usr/share/pkgconfig"

echo "Dependency prefix: ${prefix}"
pkg-config --modversion libwebp
pkg-config --modversion libwebpdemux

for file in "${prefix}/include/webp/decode.h" "${prefix}/lib/libwebp.so" "${prefix}/lib/libwebpdemux.so"; do
  if [[ ! -e "${file}" ]]; then
    echo "Missing expected WebP artifact: ${file}" >&2
    exit 50
  fi
done

for lib in "${prefix}/lib/libwebp.so" "${prefix}/lib/libwebpdemux.so"; do
  file "${lib}" || true
  "${readelf}" -d "${lib}" | grep -E 'NEEDED|SONAME' || true
done

echo "WPE WebP dependency probe OK: ${prefix}"
