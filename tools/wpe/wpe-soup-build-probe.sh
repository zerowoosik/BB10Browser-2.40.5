#!/usr/bin/env bash
set -euo pipefail

toolchain_root="${BB10_GCC9_ROOT:-/work/tgxbb10-gcc9/root/qnx800}"
deps_root="${WPE_DEPS_ROOT:-/workspace/.bb10-build/wpe-deps}"
prefix="${WPE_DEPS_PREFIX:-${deps_root}/qnx-arm}"
icu_prefix="${WPE_ICU_PREFIX:-/workspace/.bb10-build/icu/qnx-arm-icu-66_1}"
jobs="${WPE_DEPS_JOBS:-4}"
libpsl_version="${LIBPSL_VERSION:-0.21.5}"
libsoup_version="${LIBSOUP_VERSION:-2.74.3}"

libpsl_archive="${deps_root}/src/libpsl-${libpsl_version}.tar.gz"
libpsl_url="${LIBPSL_URL:-https://github.com/rockdaboot/libpsl/releases/download/${libpsl_version}/libpsl-${libpsl_version}.tar.gz}"
libpsl_src="${deps_root}/src/libpsl-${libpsl_version}"
libpsl_build="${deps_root}/build/libpsl-${libpsl_version}-qnx-arm"
libpsl_cross_file="${deps_root}/build/libpsl-${libpsl_version}-qnx-arm.cross"

libsoup_series="${libsoup_version%.*}"
libsoup_archive="${deps_root}/src/libsoup-${libsoup_version}.tar.xz"
libsoup_url="${LIBSOUP_URL:-https://download.gnome.org/sources/libsoup/${libsoup_series}/libsoup-${libsoup_version}.tar.xz}"
libsoup_src="${deps_root}/src/libsoup-${libsoup_version}"
libsoup_build="${deps_root}/build/libsoup-${libsoup_version}-qnx-arm"
libsoup_cross_file="${deps_root}/build/libsoup-${libsoup_version}-qnx-arm.cross"

if [[ ! -d "${toolchain_root}" ]]; then
  echo "Missing GCC9 QNX toolchain root: ${toolchain_root}" >&2
  exit 20
fi

if [[ ! -f "${icu_prefix}/lib/pkgconfig/icu-uc.pc" ]]; then
  echo "Missing QNX ICU pkg-config file: ${icu_prefix}/lib/pkgconfig/icu-uc.pc" >&2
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

readelf="${toolchain_root}/bin/arm-blackberry-qnx8eabi-readelf"

for tool in curl tar meson ninja pkg-config python3 "${toolchain_root}/bin/arm-blackberry-qnx8eabi-gcc"; do
  if ! command -v "${tool}" >/dev/null 2>&1; then
    echo "Missing required tool: ${tool}" >&2
    exit 30
  fi
done

if ! command -v glib-compile-resources >/dev/null 2>&1; then
  if command -v apt-get >/dev/null 2>&1 && [[ "$(id -u)" == "0" ]]; then
    echo "Installing native glib-compile-resources for Meson's build machine..."
    export DEBIAN_FRONTEND=noninteractive
    apt-get update
    apt-get install -y --no-install-recommends libglib2.0-bin libglib2.0-dev-bin
  fi
fi

if ! command -v glib-compile-resources >/dev/null 2>&1; then
  echo "Missing native build-machine tool: glib-compile-resources" >&2
  exit 31
fi

mkdir -p "${deps_root}/src" "${deps_root}/build" "${prefix}"

download_archive() {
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

download_archive "${libpsl_url}" "${libpsl_archive}"
if [[ ! -d "${libpsl_src}" ]]; then
  echo "Extracting ${libpsl_archive}"
  tar -xf "${libpsl_archive}" -C "${deps_root}/src"
fi

download_archive "${libsoup_url}" "${libsoup_archive}"
if [[ ! -d "${libsoup_src}" ]]; then
  echo "Extracting ${libsoup_archive}"
  tar -xf "${libsoup_archive}" -C "${deps_root}/src"
fi

libsoup_meson="${libsoup_src}/meson.build"
if [[ -f "${libsoup_meson}" ]] &&
    ! grep -q 'BB10Browser QNX probe skips libsoup examples' "${libsoup_meson}"; then
  echo "Patching libsoup examples out of the QNX dependency probe..."
  python3 - "${libsoup_meson}" <<'PY'
from pathlib import Path
import sys

path = Path(sys.argv[1])
text = path.read_text()
old = "subdir('examples')"
new = """if false
  # BB10Browser QNX probe skips libsoup examples; Gate 3B only needs the library.
  subdir('examples')
endif"""
if old not in text:
    raise SystemExit(f"expected examples subdir line not found in {path}")
path.write_text(text.replace(old, new, 1))
PY
fi

if [[ ! -f "${prefix}/lib/pkgconfig/glib-2.0.pc" || ! -f "${prefix}/lib/pkgconfig/gio-2.0.pc" ]]; then
  echo "Missing GLib/GIO pkg-config files in dependency prefix: ${prefix}" >&2
  exit 40
fi

export PKG_CONFIG_SYSROOT_DIR=
export PKG_CONFIG_LIBDIR="${prefix}/lib/pkgconfig:${icu_prefix}/lib/pkgconfig:${QNX_TARGET}/usr/lib/pkgconfig:${QNX_TARGET}/usr/share/pkgconfig"

if [[ -f "${prefix}/include/libpsl.h" \
   && -f "${prefix}/lib/pkgconfig/libpsl.pc" \
   && -f "${prefix}/lib/libpsl.so" ]]; then
  echo "libpsl already installed: ${prefix}"
else
  cat > "${libpsl_cross_file}" <<EOF
[binaries]
c = '${toolchain_root}/bin/arm-blackberry-qnx8eabi-gcc'
cpp = '${toolchain_root}/bin/arm-blackberry-qnx8eabi-g++'
ar = '${toolchain_root}/bin/arm-blackberry-qnx8eabi-ar'
strip = '${toolchain_root}/bin/arm-blackberry-qnx8eabi-strip'
pkgconfig = 'pkg-config'

[host_machine]
system = 'qnx'
cpu_family = 'arm'
cpu = 'armv7'
endian = 'little'

[properties]
pkg_config_libdir = ['${prefix}/lib/pkgconfig', '${icu_prefix}/lib/pkgconfig', '${QNX_TARGET}/usr/lib/pkgconfig', '${QNX_TARGET}/usr/share/pkgconfig']

[built-in options]
c_args = ['--sysroot=${QNX_TARGET}', '-I${prefix}/include', '-I${icu_prefix}/include', '-D__QNXNTO__', '-DU_DISABLE_RENAMING=1', '-fPIC', '-include', 'stdint.h']
cpp_args = ['--sysroot=${QNX_TARGET}', '-I${prefix}/include', '-I${icu_prefix}/include', '-D__QNXNTO__', '-DU_DISABLE_RENAMING=1', '-fPIC']
c_link_args = ['--sysroot=${QNX_TARGET}', '-L${prefix}/lib', '-L${icu_prefix}/lib', '-Wl,-rpath-link,${prefix}/lib', '-Wl,-rpath-link,${icu_prefix}/lib', '-Wl,-rpath-link,${QNX_TARGET}/usr/lib', '-licui18n', '-lsocket']
cpp_link_args = ['--sysroot=${QNX_TARGET}', '-L${prefix}/lib', '-L${icu_prefix}/lib', '-Wl,-rpath-link,${prefix}/lib', '-Wl,-rpath-link,${icu_prefix}/lib', '-Wl,-rpath-link,${QNX_TARGET}/usr/lib', '-licui18n', '-lsocket']
EOF

  echo "Building libpsl ${libpsl_version} for QNX ARM..."
  rm -rf "${libpsl_build}"
  meson setup "${libpsl_build}" "${libpsl_src}" \
    --cross-file "${libpsl_cross_file}" \
    --prefix "${prefix}" \
    --libdir lib \
    --buildtype release \
    -Ddefault_library=shared \
    -Druntime=libicu \
    -Dbuiltin=true \
    -Dtests=false \
    -Ddocs=false
  meson compile -C "${libpsl_build}" -j "${jobs}"
  meson install -C "${libpsl_build}"
fi

cat > "${libsoup_cross_file}" <<EOF
[binaries]
c = '${toolchain_root}/bin/arm-blackberry-qnx8eabi-gcc'
cpp = '${toolchain_root}/bin/arm-blackberry-qnx8eabi-g++'
ar = '${toolchain_root}/bin/arm-blackberry-qnx8eabi-ar'
strip = '${toolchain_root}/bin/arm-blackberry-qnx8eabi-strip'
pkgconfig = 'pkg-config'

[host_machine]
system = 'qnx'
cpu_family = 'arm'
cpu = 'armv7'
endian = 'little'

[properties]
pkg_config_libdir = ['${prefix}/lib/pkgconfig', '${icu_prefix}/lib/pkgconfig', '${QNX_TARGET}/usr/lib/pkgconfig', '${QNX_TARGET}/usr/share/pkgconfig']

[built-in options]
c_args = ['--sysroot=${QNX_TARGET}', '-I${prefix}/include', '-I${icu_prefix}/include', '-D__QNXNTO__', '-fPIC', '-Wno-error=format', '-Wno-error=nonnull', '-include', 'stdint.h', '-DINT16_MIN=(-32767-1)', '-DINT16_MAX=32767', '-DUINT16_MAX=65535', '-DUINT32_MAX=4294967295U']
cpp_args = ['--sysroot=${QNX_TARGET}', '-I${prefix}/include', '-I${icu_prefix}/include', '-D__QNXNTO__', '-fPIC', '-Wno-error=format', '-Wno-error=nonnull']
c_link_args = ['--sysroot=${QNX_TARGET}', '-L${prefix}/lib', '-L${icu_prefix}/lib', '-Wl,-rpath-link,${prefix}/lib', '-Wl,-rpath-link,${icu_prefix}/lib', '-Wl,-rpath-link,${QNX_TARGET}/usr/lib', '-lsocket']
cpp_link_args = ['--sysroot=${QNX_TARGET}', '-L${prefix}/lib', '-L${icu_prefix}/lib', '-Wl,-rpath-link,${prefix}/lib', '-Wl,-rpath-link,${icu_prefix}/lib', '-Wl,-rpath-link,${QNX_TARGET}/usr/lib', '-lsocket']
EOF

if [[ -f "${prefix}/include/libsoup-2.4/libsoup/soup.h" \
   && -f "${prefix}/lib/pkgconfig/libsoup-2.4.pc" \
   && -f "${prefix}/lib/libsoup-2.4.so" ]]; then
  echo "libsoup already installed: ${prefix}"
else
  echo "Building libsoup ${libsoup_version} for QNX ARM..."
  rm -rf "${libsoup_build}"
  meson_args=(
    setup "${libsoup_build}" "${libsoup_src}"
    --cross-file "${libsoup_cross_file}"
    --prefix "${prefix}"
    --libdir lib
    --buildtype release
    --wrap-mode nodownload
    -Ddefault_library=shared
    -Dtests=false
    -Dinstalled_tests=false
    -Dgtk_doc=false
    -Dintrospection=disabled
    -Dvapi=disabled
    -Dgssapi=disabled
    -Dsysprof=disabled
    -Dtls_check=false
    -Dgnome=false
    -Dbrotli=disabled
    -Dntlm=disabled
  )

  if ! meson "${meson_args[@]}"; then
    echo "Initial libsoup meson setup failed; retrying with the minimal common option set." >&2
    rm -rf "${libsoup_build}"
    meson setup "${libsoup_build}" "${libsoup_src}" \
      --cross-file "${libsoup_cross_file}" \
      --prefix "${prefix}" \
      --libdir lib \
      --buildtype release \
      --wrap-mode nodownload \
      -Ddefault_library=shared \
      -Dtests=false \
      -Dgtk_doc=false \
      -Dintrospection=disabled \
      -Dtls_check=false \
      -Dgnome=false
  fi

  meson compile -C "${libsoup_build}" -j "${jobs}"
  meson install -C "${libsoup_build}"
fi

echo "Dependency prefix: ${prefix}"
pkg-config --modversion glib-2.0
pkg-config --modversion gio-2.0
pkg-config --modversion libxml-2.0
pkg-config --modversion sqlite3
pkg-config --modversion libpsl
pkg-config --modversion libsoup-2.4

for file in \
  "${prefix}/include/libpsl.h" \
  "${prefix}/lib/pkgconfig/libpsl.pc" \
  "${prefix}/lib/libpsl.so" \
  "${prefix}/include/libsoup-2.4/libsoup/soup.h" \
  "${prefix}/lib/pkgconfig/libsoup-2.4.pc" \
  "${prefix}/lib/libsoup-2.4.so"; do
  if [[ ! -e "${file}" ]]; then
    echo "Missing expected libsoup artifact: ${file}" >&2
    exit 50
  fi
done

file "${prefix}/lib/libpsl.so" || true
"${readelf}" -d "${prefix}/lib/libpsl.so" | grep -E 'NEEDED|SONAME' || true
file "${prefix}/lib/libsoup-2.4.so" || true
"${readelf}" -d "${prefix}/lib/libsoup-2.4.so" | grep -E 'NEEDED|SONAME' || true

echo "WPE libsoup dependency probe OK: ${prefix}"
