#!/usr/bin/env bash
set -euo pipefail

toolchain_root="${BB10_GCC9_ROOT:-/work/tgxbb10-gcc9/root/qnx800}"
deps_root="${WPE_DEPS_ROOT:-/workspace/.bb10-build/wpe-deps}"
prefix="${WPE_DEPS_PREFIX:-${deps_root}/qnx-arm}"
jobs="${WPE_DEPS_JOBS:-4}"
libsoup_version="${LIBSOUP_VERSION:-2.74.3}"

libsoup_series="${libsoup_version%.*}"
libsoup_archive="${deps_root}/src/libsoup-${libsoup_version}.tar.xz"
libsoup_url="${LIBSOUP_URL:-https://download.gnome.org/sources/libsoup/${libsoup_series}/libsoup-${libsoup_version}.tar.xz}"
libsoup_src="${deps_root}/src/libsoup-${libsoup_version}"
libsoup_build="${deps_root}/build/libsoup-${libsoup_version}-qnx-arm"
cross_file="${deps_root}/build/libsoup-${libsoup_version}-qnx-arm.cross"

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

readelf="${toolchain_root}/bin/arm-blackberry-qnx8eabi-readelf"

for tool in curl tar meson ninja pkg-config python3 "${toolchain_root}/bin/arm-blackberry-qnx8eabi-gcc"; do
  if ! command -v "${tool}" >/dev/null 2>&1; then
    echo "Missing required tool: ${tool}" >&2
    exit 30
  fi
done

mkdir -p "${deps_root}/src" "${deps_root}/build" "${prefix}"

if [[ -f "${libsoup_archive}" ]] && ! tar -tf "${libsoup_archive}" >/dev/null 2>&1; then
  echo "Removing invalid archive: ${libsoup_archive}"
  rm -f "${libsoup_archive}"
fi

if [[ ! -f "${libsoup_archive}" ]]; then
  tmp_archive="${libsoup_archive}.tmp"
  echo "Downloading ${libsoup_url}"
  rm -f "${tmp_archive}"
  curl -L --fail --output "${tmp_archive}" "${libsoup_url}"
  mv "${tmp_archive}" "${libsoup_archive}"
else
  echo "Using existing archive: ${libsoup_archive}"
fi

if [[ ! -d "${libsoup_src}" ]]; then
  echo "Extracting ${libsoup_archive}"
  tar -xf "${libsoup_archive}" -C "${deps_root}/src"
fi

if [[ ! -f "${prefix}/lib/pkgconfig/glib-2.0.pc" || ! -f "${prefix}/lib/pkgconfig/gio-2.0.pc" ]]; then
  echo "Missing GLib/GIO pkg-config files in dependency prefix: ${prefix}" >&2
  exit 40
fi

export PKG_CONFIG_SYSROOT_DIR=
export PKG_CONFIG_LIBDIR="${prefix}/lib/pkgconfig:${QNX_TARGET}/usr/lib/pkgconfig:${QNX_TARGET}/usr/share/pkgconfig"

cat > "${cross_file}" <<EOF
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
pkg_config_libdir = ['${prefix}/lib/pkgconfig', '${QNX_TARGET}/usr/lib/pkgconfig', '${QNX_TARGET}/usr/share/pkgconfig']

[built-in options]
c_args = ['--sysroot=${QNX_TARGET}', '-I${prefix}/include', '-D__QNXNTO__', '-fPIC', '-Wno-error=format', '-Wno-error=nonnull', '-include', 'stdint.h', '-DINT16_MIN=(-32767-1)', '-DINT16_MAX=32767', '-DUINT16_MAX=65535', '-DUINT32_MAX=4294967295U']
cpp_args = ['--sysroot=${QNX_TARGET}', '-I${prefix}/include', '-D__QNXNTO__', '-fPIC', '-Wno-error=format', '-Wno-error=nonnull']
c_link_args = ['--sysroot=${QNX_TARGET}', '-L${prefix}/lib', '-Wl,-rpath-link,${prefix}/lib', '-Wl,-rpath-link,${QNX_TARGET}/usr/lib', '-lsocket']
cpp_link_args = ['--sysroot=${QNX_TARGET}', '-L${prefix}/lib', '-Wl,-rpath-link,${prefix}/lib', '-Wl,-rpath-link,${QNX_TARGET}/usr/lib', '-lsocket']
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
    --cross-file "${cross_file}"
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
  )

  if ! meson "${meson_args[@]}"; then
    echo "Initial libsoup meson setup failed; retrying with the minimal common option set." >&2
    rm -rf "${libsoup_build}"
    meson setup "${libsoup_build}" "${libsoup_src}" \
      --cross-file "${cross_file}" \
      --prefix "${prefix}" \
      --libdir lib \
      --buildtype release \
      --wrap-mode nodownload \
      -Ddefault_library=shared \
      -Dtests=false \
      -Dgtk_doc=false \
      -Dintrospection=disabled
  fi

  meson compile -C "${libsoup_build}" -j "${jobs}"
  meson install -C "${libsoup_build}"
fi

echo "Dependency prefix: ${prefix}"
pkg-config --modversion glib-2.0
pkg-config --modversion gio-2.0
pkg-config --modversion libxml-2.0
pkg-config --modversion sqlite3
pkg-config --modversion libsoup-2.4

for file in \
  "${prefix}/include/libsoup-2.4/libsoup/soup.h" \
  "${prefix}/lib/pkgconfig/libsoup-2.4.pc" \
  "${prefix}/lib/libsoup-2.4.so"; do
  if [[ ! -e "${file}" ]]; then
    echo "Missing expected libsoup artifact: ${file}" >&2
    exit 50
  fi
done

file "${prefix}/lib/libsoup-2.4.so" || true
"${readelf}" -d "${prefix}/lib/libsoup-2.4.so" | grep -E 'NEEDED|SONAME' || true

echo "WPE libsoup dependency probe OK: ${prefix}"
