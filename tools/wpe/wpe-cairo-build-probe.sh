#!/usr/bin/env bash
set -euo pipefail

toolchain_root="${BB10_GCC9_ROOT:-/work/tgxbb10-gcc9/root/qnx800}"
deps_root="${WPE_DEPS_ROOT:-/workspace/.bb10-build/wpe-deps}"
prefix="${WPE_DEPS_PREFIX:-${deps_root}/qnx-arm}"
jobs="${WPE_DEPS_JOBS:-4}"
pixman_version="${PIXMAN_VERSION:-0.42.2}"
cairo_version="${CAIRO_VERSION:-1.16.0}"

pixman_archive="${deps_root}/src/pixman-${pixman_version}.tar.gz"
pixman_url="${PIXMAN_URL:-https://www.cairographics.org/releases/pixman-${pixman_version}.tar.gz}"
pixman_src="${deps_root}/src/pixman-${pixman_version}"
pixman_build="${deps_root}/build/pixman-${pixman_version}-qnx-arm"

cairo_archive="${deps_root}/src/cairo-${cairo_version}.tar.xz"
cairo_url="${CAIRO_URL:-https://www.cairographics.org/releases/cairo-${cairo_version}.tar.xz}"
cairo_src="${deps_root}/src/cairo-${cairo_version}"
cairo_build="${deps_root}/build/cairo-${cairo_version}-qnx-arm"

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

common_env=(
  "CC=${compiler_c} --sysroot=${QNX_TARGET}"
  "CXX=${compiler_cxx} --sysroot=${QNX_TARGET}"
  "AR=${ar}"
  "RANLIB=${ranlib}"
  "STRIP=${strip}"
  "CPPFLAGS=-I${prefix}/include -I${prefix}/include/freetype2 -D__QNXNTO__"
  "CFLAGS=-O2 -fPIC"
  "CXXFLAGS=-O2 -fPIC"
  "LDFLAGS=-L${prefix}/lib -Wl,-rpath-link,${prefix}/lib -Wl,-rpath-link,${QNX_TARGET}/usr/lib"
  "LIBS=-lsocket"
  "PKG_CONFIG_SYSROOT_DIR="
  "PKG_CONFIG_LIBDIR=${prefix}/lib/pkgconfig:${QNX_TARGET}/usr/lib/pkgconfig:${QNX_TARGET}/usr/share/pkgconfig"
)

build_pixman() {
  download_once "${pixman_url}" "${pixman_archive}"
  extract_once "${pixman_archive}" "${pixman_src}"

  if [[ -f "${prefix}/lib/pkgconfig/pixman-1.pc" && -f "${prefix}/lib/libpixman-1.so" ]]; then
    echo "Pixman already installed: ${prefix}"
    return
  fi

  echo "Building Pixman ${pixman_version} for QNX ARM..."
  rm -rf "${pixman_build}"
  mkdir -p "${pixman_build}"
  (
    cd "${pixman_build}"
    env "${common_env[@]}" "${pixman_src}/configure" \
      --host=arm-blackberry-qnx8eabi \
      --prefix="${prefix}" \
      --enable-shared \
      --disable-static \
      --disable-gtk \
      --disable-libpng \
      --disable-openmp \
      --disable-arm-simd \
      --disable-arm-neon \
      --disable-arm-iwmmxt
    make -j "${jobs}"
    make install
  )
}

build_cairo() {
  download_once "${cairo_url}" "${cairo_archive}"
  extract_once "${cairo_archive}" "${cairo_src}"

  if [[ -f "${prefix}/lib/pkgconfig/cairo.pc" \
        && -f "${prefix}/lib/pkgconfig/cairo-ft.pc" \
        && -f "${prefix}/include/cairo/cairo-ft.h" \
        && -f "${prefix}/lib/libcairo.so" ]]; then
    echo "Cairo already installed: ${prefix}"
    return
  fi

  echo "Building Cairo ${cairo_version} for QNX ARM with FreeType/Fontconfig support..."
  rm -rf "${cairo_build}"
  mkdir -p "${cairo_build}"
  (
    cd "${cairo_build}"
    env "${common_env[@]}" "${cairo_src}/configure" \
      --host=arm-blackberry-qnx8eabi \
      --prefix="${prefix}" \
      --enable-shared \
      --disable-static \
      --enable-xlib=no \
      --enable-xlib-xrender=no \
      --enable-xcb=no \
      --enable-xlib-xcb=no \
      --enable-quartz=no \
      --enable-quartz-font=no \
      --enable-quartz-image=no \
      --enable-win32=no \
      --enable-win32-font=no \
      --enable-os2=no \
      --enable-beos=no \
      --enable-directfb=no \
      --enable-drm=no \
      --enable-gallium=no \
      --enable-gl=no \
      --enable-glesv2=no \
      --enable-egl=no \
      --enable-cogl=no \
      --enable-qt=no \
      --enable-ft=yes \
      --enable-fc=yes \
      --enable-ps=no \
      --enable-pdf=no \
      --enable-svg=no \
      --enable-script=no \
      --enable-tee=no \
      --enable-xml=no \
      --enable-interpreter=no \
      --enable-png=no \
      --enable-gobject=no \
      --enable-trace=no \
      --enable-symbol-lookup=no \
      --disable-gtk-doc \
      --disable-gtk-doc-html \
      --disable-gtk-doc-pdf
    make -j "${jobs}"
    make install
  )
}

build_pixman
build_cairo

export PKG_CONFIG_SYSROOT_DIR=
export PKG_CONFIG_LIBDIR="${prefix}/lib/pkgconfig:${QNX_TARGET}/usr/lib/pkgconfig:${QNX_TARGET}/usr/share/pkgconfig"

echo "Dependency prefix: ${prefix}"
pkg-config --modversion pixman-1
pkg-config --modversion cairo
pkg-config --modversion cairo-ft
pkg-config --modversion cairo-fc

if [[ ! -f "${prefix}/include/cairo/cairo-ft.h" ]]; then
  echo "Missing expected Cairo FreeType header: ${prefix}/include/cairo/cairo-ft.h" >&2
  exit 51
fi

for lib in "${prefix}/lib/libpixman-1.so" "${prefix}/lib/libcairo.so"; do
  if [[ ! -f "${lib}" ]]; then
    echo "Missing expected library: ${lib}" >&2
    exit 50
  fi
  file "${lib}" || true
  "${readelf}" -d "${lib}" | grep -E 'NEEDED|SONAME' || true
done

echo "WPE Cairo dependency probe OK: ${prefix}"
