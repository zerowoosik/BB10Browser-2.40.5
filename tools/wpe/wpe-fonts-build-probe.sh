#!/usr/bin/env bash
set -euo pipefail

toolchain_root="${BB10_GCC9_ROOT:-/work/tgxbb10-gcc9/root/qnx800}"
deps_root="${WPE_DEPS_ROOT:-/workspace/.bb10-build/wpe-deps}"
prefix="${WPE_DEPS_PREFIX:-${deps_root}/qnx-arm}"
jobs="${WPE_DEPS_JOBS:-4}"
opt_flags="${WPE_OPT_FLAGS:--O2 -fPIC}"
force_rebuild="${WPE_FORCE_REBUILD:-0}"

expat_version="${EXPAT_VERSION:-2.6.2}"
freetype_version="${FREETYPE_VERSION:-2.13.2}"
fontconfig_version="${FONTCONFIG_VERSION:-2.14.2}"

expat_archive="${deps_root}/src/expat-${expat_version}.tar.xz"
expat_url="${EXPAT_URL:-https://github.com/libexpat/libexpat/releases/download/R_${expat_version//./_}/expat-${expat_version}.tar.xz}"
expat_src="${deps_root}/src/expat-${expat_version}"
expat_build="${deps_root}/build/expat-${expat_version}-qnx-arm"

freetype_archive="${deps_root}/src/freetype-${freetype_version}.tar.xz"
freetype_url="${FREETYPE_URL:-https://download.savannah.gnu.org/releases/freetype/freetype-${freetype_version}.tar.xz}"
freetype_src="${deps_root}/src/freetype-${freetype_version}"
freetype_build="${deps_root}/build/freetype-${freetype_version}-qnx-arm"

fontconfig_archive="${deps_root}/src/fontconfig-${fontconfig_version}.tar.xz"
fontconfig_url="${FONTCONFIG_URL:-https://www.freedesktop.org/software/fontconfig/release/fontconfig-${fontconfig_version}.tar.xz}"
fontconfig_src="${deps_root}/src/fontconfig-${fontconfig_version}"
fontconfig_build="${deps_root}/build/fontconfig-${fontconfig_version}-qnx-arm"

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

for tool in curl tar make perl pkg-config "${compiler_c}" "${compiler_cxx}" "${ar}" "${ranlib}" "${strip}"; do
  if ! command -v "${tool}" >/dev/null 2>&1; then
    echo "Missing required tool: ${tool}" >&2
    exit 30
  fi
done

mkdir -p "${deps_root}/src" "${deps_root}/build" "${prefix}"

download_once() {
  local url="$1"
  local output="$2"
  if [[ -f "${output}" ]]; then
    echo "Using existing archive: ${output}"
    return
  fi

  echo "Downloading ${url}"
  curl -L --fail --output "${output}" "${url}"
}

extract_once() {
  local archive="$1"
  local source_dir="$2"
  if [[ -d "${source_dir}" ]]; then
    return
  fi

  echo "Extracting ${archive}"
  tar -xf "${archive}" -C "${deps_root}/src"
}

export PKG_CONFIG_SYSROOT_DIR=
export PKG_CONFIG_LIBDIR="${prefix}/lib/pkgconfig:${QNX_TARGET}/usr/lib/pkgconfig:${QNX_TARGET}/usr/share/pkgconfig"

common_env=(
  "CC=${compiler_c} --sysroot=${QNX_TARGET}"
  "CXX=${compiler_cxx} --sysroot=${QNX_TARGET}"
  "AR=${ar}"
  "RANLIB=${ranlib}"
  "STRIP=${strip}"
  "CPPFLAGS=-I${prefix}/include -D__QNXNTO__"
  "CFLAGS=${opt_flags}"
  "CXXFLAGS=${opt_flags}"
  "LDFLAGS=-L${prefix}/lib -Wl,-rpath-link,${prefix}/lib -Wl,-rpath-link,${QNX_TARGET}/usr/lib"
  "LIBS=-lsocket"
  "PKG_CONFIG_SYSROOT_DIR="
  "PKG_CONFIG_LIBDIR=${PKG_CONFIG_LIBDIR}"
)

build_expat() {
  download_once "${expat_url}" "${expat_archive}"
  extract_once "${expat_archive}" "${expat_src}"

  if [[ "${force_rebuild}" != "1" && -f "${prefix}/lib/pkgconfig/expat.pc" && -f "${prefix}/lib/libexpat.so" ]]; then
    echo "Expat already installed: ${prefix}"
    return
  fi

  echo "Building Expat ${expat_version} for QNX ARM..."
  rm -rf "${expat_build}"
  mkdir -p "${expat_build}"
  (
    cd "${expat_build}"
    env "${common_env[@]}" "${expat_src}/configure" \
      --host=arm-blackberry-qnx8eabi \
      --prefix="${prefix}" \
      --enable-shared \
      --disable-static \
      --without-docbook
    make -j "${jobs}"
    make install
  )
}

build_freetype() {
  download_once "${freetype_url}" "${freetype_archive}"
  extract_once "${freetype_archive}" "${freetype_src}"

  if [[ "${force_rebuild}" != "1" && -f "${prefix}/lib/pkgconfig/freetype2.pc" && -f "${prefix}/lib/libfreetype.so" ]]; then
    echo "Freetype already installed: ${prefix}"
    return
  fi

  echo "Building Freetype ${freetype_version} for QNX ARM..."
  rm -rf "${freetype_build}"
  mkdir -p "${freetype_build}"
  (
    cd "${freetype_build}"
    env "${common_env[@]}" "${freetype_src}/configure" \
      --host=arm-blackberry-qnx8eabi \
      --prefix="${prefix}" \
      --enable-shared \
      --disable-static \
      --without-bzip2 \
      --without-png \
      --without-harfbuzz \
      --without-brotli
    make -j "${jobs}"
    make install
  )
}

build_fontconfig() {
  download_once "${fontconfig_url}" "${fontconfig_archive}"
  extract_once "${fontconfig_archive}" "${fontconfig_src}"

  if [[ "${force_rebuild}" != "1" && -f "${prefix}/lib/pkgconfig/fontconfig.pc" && -f "${prefix}/lib/libfontconfig.so" ]]; then
    echo "Fontconfig already installed: ${prefix}"
    return
  fi

  echo "Building Fontconfig ${fontconfig_version} for QNX ARM..."
  rm -rf "${fontconfig_build}"
  mkdir -p "${fontconfig_build}"
  (
    cd "${fontconfig_build}"
    env "${common_env[@]}" "${fontconfig_src}/configure" \
      --host=arm-blackberry-qnx8eabi \
      --prefix="${prefix}" \
      --enable-shared \
      --disable-static \
      --disable-docs \
      --disable-cache-build \
      --with-cache-dir=/accounts/1000/shared/misc/BB10Browser/fontconfig-cache \
      --with-default-fonts=/usr/fonts
    make -j "${jobs}"
    make install
  )
}

build_expat
build_freetype
build_fontconfig

echo "Dependency prefix: ${prefix}"
pkg-config --modversion expat
pkg-config --modversion freetype2
pkg-config --modversion fontconfig

for lib in "${prefix}/lib/libexpat.so" "${prefix}/lib/libfreetype.so" "${prefix}/lib/libfontconfig.so"; do
  if [[ ! -f "${lib}" ]]; then
    echo "Missing expected library: ${lib}" >&2
    exit 50
  fi
  file "${lib}" || true
  "${readelf}" -d "${lib}" | grep -E 'NEEDED|SONAME' || true
done

echo "WPE font dependency probe OK: ${prefix}"
