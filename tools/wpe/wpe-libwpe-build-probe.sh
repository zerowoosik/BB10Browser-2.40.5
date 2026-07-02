#!/usr/bin/env bash
set -euo pipefail

toolchain_root="${BB10_GCC9_ROOT:-/work/tgxbb10-gcc9/root/qnx800}"
bb10_ndk_target="${BB10_NDK_TARGET:-/bbndk-target}"
deps_root="${WPE_DEPS_ROOT:-/workspace/.bb10-build/wpe-deps}"
prefix="${WPE_DEPS_PREFIX:-${deps_root}/qnx-arm}"
jobs="${WPE_DEPS_JOBS:-4}"
libwpe_version="${LIBWPE_VERSION:-1.14.1}"

libwpe_archive="${deps_root}/src/libwpe-${libwpe_version}.tar.xz"
libwpe_url="${LIBWPE_URL:-https://wpewebkit.org/releases/libwpe-${libwpe_version}.tar.xz}"
libwpe_src="${deps_root}/src/libwpe-${libwpe_version}"
libwpe_build="${deps_root}/build/libwpe-${libwpe_version}-qnx-arm"
cross_file="${deps_root}/build/libwpe-${libwpe_version}-qnx-arm.cross"
pc_overlay="${deps_root}/build/libwpe-${libwpe_version}-pkgconfig"

if [[ ! -d "${toolchain_root}" ]]; then
  echo "Missing GCC9 QNX toolchain root: ${toolchain_root}" >&2
  exit 20
fi

if [[ ! -f "${bb10_ndk_target}/usr/include/EGL/egl.h" ]]; then
  echo "Missing BB10 NDK EGL headers: ${bb10_ndk_target}/usr/include/EGL/egl.h" >&2
  exit 21
fi

if [[ ! -f "${bb10_ndk_target}/armle-v7/usr/lib/libEGL.so" ]]; then
  echo "Missing BB10 NDK EGL library: ${bb10_ndk_target}/armle-v7/usr/lib/libEGL.so" >&2
  exit 22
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

for tool in curl tar meson ninja perl pkg-config "${toolchain_root}/bin/arm-blackberry-qnx8eabi-gcc"; do
  if ! command -v "${tool}" >/dev/null 2>&1; then
    echo "Missing required tool: ${tool}" >&2
    exit 30
  fi
done

mkdir -p "${deps_root}/src" "${deps_root}/build" "${prefix}" "${pc_overlay}"

cat > "${pc_overlay}/egl.pc" <<EOF
prefix=${bb10_ndk_target}
includedir=\${prefix}/usr/include
libdir=\${prefix}/armle-v7/usr/lib

Name: EGL
Description: BB10 NDK EGL
Version: 1.4
Libs: -L\${libdir} -lEGL
Cflags: -idirafter \${includedir}
EOF

if [[ -f "${libwpe_archive}" ]] && ! tar -tf "${libwpe_archive}" >/dev/null 2>&1; then
  echo "Removing invalid archive: ${libwpe_archive}"
  rm -f "${libwpe_archive}"
fi

if [[ ! -f "${libwpe_archive}" ]]; then
  tmp_archive="${libwpe_archive}.tmp"
  echo "Downloading ${libwpe_url}"
  rm -f "${tmp_archive}"
  curl -L --fail --output "${tmp_archive}" "${libwpe_url}"
  mv "${tmp_archive}" "${libwpe_archive}"
else
  echo "Using existing archive: ${libwpe_archive}"
fi

if [[ ! -d "${libwpe_src}" ]]; then
  echo "Extracting ${libwpe_archive}"
  tar -xf "${libwpe_archive}" -C "${deps_root}/src"
fi

xkb_subproject="${libwpe_src}/subprojects/libxkbcommon-1.4.0"
if [[ ! -d "${xkb_subproject}" ]]; then
  echo "Downloading libwpe xkbcommon fallback subproject..."
  meson subprojects download --sourcedir "${libwpe_src}" libxkbcommon
fi

if [[ -d "${xkb_subproject}/src" ]] \
   && grep -R -q 'eof[[:space:]]*(struct scanner' "${xkb_subproject}/src"; then
  echo "Patching libxkbcommon scanner eof() helper for QNX unistd.h collision..."
  find "${xkb_subproject}/src" -type f \( -name '*.c' -o -name '*.h' -o -name '*.y' \) -print0 \
    | xargs -0 perl -pi -e 's/\beof\s*\(/scanner_eof(/g'
fi

if [[ -f "${prefix}/include/wpe-1.0/wpe/wpe.h" && -f "${prefix}/lib/libwpe-1.0.so" ]]; then
  echo "libwpe already installed: ${prefix}"
else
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
sys_root = '${QNX_TARGET}'
pkg_config_libdir = ['${pc_overlay}', '${prefix}/lib/pkgconfig', '${QNX_TARGET}/usr/lib/pkgconfig', '${QNX_TARGET}/usr/share/pkgconfig']

[built-in options]
c_args = ['--sysroot=${QNX_TARGET}', '-D__QNXNTO__', '-fPIC', '-include', 'stdint.h', '-DINT16_MIN=(-32767-1)', '-DINT16_MAX=32767']
cpp_args = ['--sysroot=${QNX_TARGET}', '-D__QNXNTO__', '-fPIC']
c_link_args = ['--sysroot=${QNX_TARGET}', '-L${bb10_ndk_target}/armle-v7/usr/lib', '-Wl,-rpath-link,${bb10_ndk_target}/armle-v7/usr/lib', '-Wl,-rpath-link,${prefix}/lib', '-lsocket']
cpp_link_args = ['--sysroot=${QNX_TARGET}', '-L${bb10_ndk_target}/armle-v7/usr/lib', '-Wl,-rpath-link,${bb10_ndk_target}/armle-v7/usr/lib', '-Wl,-rpath-link,${prefix}/lib', '-lsocket']
EOF

  echo "Building libwpe ${libwpe_version} for QNX ARM..."
  rm -rf "${libwpe_build}"
  meson setup "${libwpe_build}" "${libwpe_src}" \
    --cross-file "${cross_file}" \
    --prefix "${prefix}" \
    --libdir lib \
    --buildtype release \
    -Dlibxkbcommon:enable-x11=false \
    -Dlibxkbcommon:enable-wayland=false \
    -Dlibxkbcommon:enable-docs=false \
    -Dlibxkbcommon:enable-tools=false \
    -Dlibxkbcommon:enable-xkbregistry=false
  meson compile -C "${libwpe_build}" -j "${jobs}"
  meson install -C "${libwpe_build}"
fi

export PKG_CONFIG_SYSROOT_DIR=
export PKG_CONFIG_LIBDIR="${prefix}/lib/pkgconfig:${QNX_TARGET}/usr/lib/pkgconfig:${QNX_TARGET}/usr/share/pkgconfig"

echo "Dependency prefix: ${prefix}"
pkg-config --modversion wpe-1.0

for file in "${prefix}/include/wpe-1.0/wpe/wpe.h" "${prefix}/lib/libwpe-1.0.so"; do
  if [[ ! -e "${file}" ]]; then
    echo "Missing expected libwpe artifact: ${file}" >&2
    exit 50
  fi
done

file "${prefix}/lib/libwpe-1.0.so" || true
"${readelf}" -d "${prefix}/lib/libwpe-1.0.so" | grep -E 'NEEDED|SONAME' || true

echo "WPE libwpe dependency probe OK: ${prefix}"
