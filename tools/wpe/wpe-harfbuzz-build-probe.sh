#!/usr/bin/env bash
set -euo pipefail

toolchain_root="${BB10_GCC9_ROOT:-/work/tgxbb10-gcc9/root/qnx800}"
deps_root="${WPE_DEPS_ROOT:-/workspace/.bb10-build/wpe-deps}"
prefix="${WPE_DEPS_PREFIX:-${deps_root}/qnx-arm}"
icu_prefix="${WPE_ICU_PREFIX:-/workspace/.bb10-build/icu/qnx-arm-icu-66_1}"
jobs="${WPE_DEPS_JOBS:-4}"
harfbuzz_version="${HARFBUZZ_VERSION:-2.7.4}"
opt_flags="${WPE_OPT_FLAGS:--O2 -fPIC}"
force_rebuild="${WPE_FORCE_REBUILD:-0}"

harfbuzz_archive="${deps_root}/src/harfbuzz-${harfbuzz_version}.tar.xz"
harfbuzz_url="${HARFBUZZ_URL:-https://github.com/harfbuzz/harfbuzz/releases/download/${harfbuzz_version}/harfbuzz-${harfbuzz_version}.tar.xz}"
harfbuzz_src="${deps_root}/src/harfbuzz-${harfbuzz_version}"
harfbuzz_build="${deps_root}/build/harfbuzz-${harfbuzz_version}-qnx-arm"

if [[ ! -d "${toolchain_root}" ]]; then
  echo "Missing GCC9 QNX toolchain root: ${toolchain_root}" >&2
  exit 20
fi

if [[ ! -d "${icu_prefix}/include/unicode" ]]; then
  echo "Missing QNX-built ICU prefix: ${icu_prefix}" >&2
  exit 21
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

for tool in curl tar make perl pkg-config "${compiler_c}" "${compiler_cxx}" "${ar}" "${ranlib}" "${strip}"; do
  if ! command -v "${tool}" >/dev/null 2>&1; then
    echo "Missing required tool: ${tool}" >&2
    exit 30
  fi
done

mkdir -p "${deps_root}/src" "${deps_root}/build" "${prefix}"

if [[ ! -f "${harfbuzz_archive}" ]]; then
  echo "Downloading ${harfbuzz_url}"
  curl -L --fail --output "${harfbuzz_archive}" "${harfbuzz_url}"
else
  echo "Using existing archive: ${harfbuzz_archive}"
fi

if [[ ! -d "${harfbuzz_src}" ]]; then
  echo "Extracting ${harfbuzz_archive}"
  tar -xf "${harfbuzz_archive}" -C "${deps_root}/src"
fi

if [[ "${force_rebuild}" != "1" \
   && -f "${prefix}/lib/pkgconfig/harfbuzz.pc" \
   && -f "${prefix}/lib/pkgconfig/harfbuzz-icu.pc" \
   && -f "${prefix}/lib/libharfbuzz.so" \
   && -f "${prefix}/lib/libharfbuzz-icu.so" ]]; then
  echo "HarfBuzz already installed: ${prefix}"
else
  echo "Building HarfBuzz ${harfbuzz_version} for QNX ARM..."
  rm -rf "${harfbuzz_build}"
  mkdir -p "${harfbuzz_build}"
  (
    cd "${harfbuzz_build}"
    env \
      CC="${compiler_c} --sysroot=${QNX_TARGET}" \
      CXX="${compiler_cxx} --sysroot=${QNX_TARGET}" \
      AR="${ar}" \
      RANLIB="${ranlib}" \
      STRIP="${strip}" \
      CPPFLAGS="-I${prefix}/include -I${prefix}/include/freetype2 -I${icu_prefix}/include -D__QNXNTO__ -DU_DISABLE_RENAMING=1 -DU_SHOW_INTERNAL_API=1" \
      CFLAGS="${opt_flags}" \
      CXXFLAGS="${opt_flags} -std=c++11" \
      LDFLAGS="-L${prefix}/lib -L${icu_prefix}/lib -Wl,-rpath-link,${prefix}/lib -Wl,-rpath-link,${icu_prefix}/lib -Wl,-rpath-link,${QNX_TARGET}/usr/lib" \
      LIBS="-lsocket" \
      PKG_CONFIG_SYSROOT_DIR= \
      PKG_CONFIG_LIBDIR="${prefix}/lib/pkgconfig:${icu_prefix}/lib/pkgconfig:${QNX_TARGET}/usr/lib/pkgconfig:${QNX_TARGET}/usr/share/pkgconfig" \
      "${harfbuzz_src}/configure" \
        --host=arm-blackberry-qnx8eabi \
        --prefix="${prefix}" \
        --enable-shared \
        --disable-static \
        --with-freetype=yes \
        --with-icu=yes \
        --with-glib=no \
        --with-gobject=no \
        --with-cairo=no \
        --with-fontconfig=no \
        --with-graphite2=no
    make -j "${jobs}"
    make install
  )
fi

export PKG_CONFIG_SYSROOT_DIR=
export PKG_CONFIG_LIBDIR="${prefix}/lib/pkgconfig:${icu_prefix}/lib/pkgconfig:${QNX_TARGET}/usr/lib/pkgconfig:${QNX_TARGET}/usr/share/pkgconfig"

echo "Dependency prefix: ${prefix}"
pkg-config --modversion harfbuzz
pkg-config --modversion harfbuzz-icu

for lib in "${prefix}/lib/libharfbuzz.so" "${prefix}/lib/libharfbuzz-icu.so"; do
  if [[ ! -f "${lib}" ]]; then
    echo "Missing expected library: ${lib}" >&2
    exit 50
  fi
  file "${lib}" || true
  "${readelf}" -d "${lib}" | grep -E 'NEEDED|SONAME' || true
done

echo "WPE HarfBuzz dependency probe OK: ${prefix}"
