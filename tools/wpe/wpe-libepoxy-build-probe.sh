#!/usr/bin/env bash
set -euo pipefail

toolchain_root="${BB10_GCC9_ROOT:-/work/tgxbb10-gcc9/root/qnx800}"
bb10_ndk_target="${BB10_NDK_TARGET:-/bbndk-target}"
deps_root="${WPE_DEPS_ROOT:-/workspace/.bb10-build/wpe-deps}"
prefix="${WPE_DEPS_PREFIX:-${deps_root}/qnx-arm}"
jobs="${WPE_DEPS_JOBS:-4}"
epoxy_version="${LIBEPOXY_VERSION:-1.5.10}"

epoxy_archive="${deps_root}/src/libepoxy-${epoxy_version}.tar.xz"
epoxy_url="${LIBEPOXY_URL:-https://download.gnome.org/sources/libepoxy/1.5/libepoxy-${epoxy_version}.tar.xz}"
epoxy_src="${deps_root}/src/libepoxy-${epoxy_version}"
epoxy_build="${deps_root}/build/libepoxy-${epoxy_version}-qnx-arm"
cross_file="${deps_root}/build/libepoxy-${epoxy_version}-qnx-arm.cross"

if [[ ! -d "${toolchain_root}" ]]; then
  echo "Missing GCC9 QNX toolchain root: ${toolchain_root}" >&2
  exit 20
fi

if [[ ! -f "${bb10_ndk_target}/usr/include/EGL/egl.h" ]]; then
  echo "Missing BB10 NDK EGL headers: ${bb10_ndk_target}/usr/include/EGL/egl.h" >&2
  exit 21
fi

if [[ ! -f "${bb10_ndk_target}/usr/include/GLES2/gl2.h" ]]; then
  echo "Missing BB10 NDK GLES2 headers: ${bb10_ndk_target}/usr/include/GLES2/gl2.h" >&2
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

for tool in curl tar meson ninja pkg-config "${toolchain_root}/bin/arm-blackberry-qnx8eabi-gcc"; do
  if ! command -v "${tool}" >/dev/null 2>&1; then
    echo "Missing required tool: ${tool}" >&2
    exit 30
  fi
done

mkdir -p "${deps_root}/src" "${deps_root}/build" "${prefix}"

if [[ ! -f "${epoxy_archive}" ]]; then
  echo "Downloading ${epoxy_url}"
  curl -L --fail --output "${epoxy_archive}" "${epoxy_url}"
else
  echo "Using existing archive: ${epoxy_archive}"
fi

if [[ ! -d "${epoxy_src}" ]]; then
  echo "Extracting ${epoxy_archive}"
  tar -xf "${epoxy_archive}" -C "${deps_root}/src"
fi

if [[ -f "${prefix}/include/epoxy/gl.h" \
   && -f "${prefix}/lib/pkgconfig/epoxy.pc" \
   && -f "${prefix}/lib/libepoxy.so" ]]; then
  echo "libepoxy already installed: ${prefix}"
else
  cat > "${cross_file}" <<EOF
[binaries]
c = '${toolchain_root}/bin/arm-blackberry-qnx8eabi-gcc'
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
pkg_config_libdir = ['${prefix}/lib/pkgconfig', '${QNX_TARGET}/usr/lib/pkgconfig', '${QNX_TARGET}/usr/share/pkgconfig']

[built-in options]
c_args = ['--sysroot=${QNX_TARGET}', '-I${bb10_ndk_target}/usr/include', '-D__QNXNTO__', '-fPIC']
c_link_args = ['--sysroot=${QNX_TARGET}', '-L${bb10_ndk_target}/armle-v7/usr/lib', '-Wl,-rpath-link,${bb10_ndk_target}/armle-v7/usr/lib', '-lsocket']
EOF

  echo "Building libepoxy ${epoxy_version} for QNX ARM..."
  rm -rf "${epoxy_build}"
  meson setup "${epoxy_build}" "${epoxy_src}" \
    --cross-file "${cross_file}" \
    --prefix "${prefix}" \
    --libdir lib \
    --buildtype release \
    -Dx11=false \
    -Dglx=false \
    -Degl=true \
    -Dtests=false
  meson compile -C "${epoxy_build}" -j "${jobs}"
  meson install -C "${epoxy_build}"
fi

export PKG_CONFIG_SYSROOT_DIR=
export PKG_CONFIG_LIBDIR="${prefix}/lib/pkgconfig:${QNX_TARGET}/usr/lib/pkgconfig:${QNX_TARGET}/usr/share/pkgconfig"

echo "Dependency prefix: ${prefix}"
pkg-config --modversion epoxy

for file in "${prefix}/include/epoxy/gl.h" "${prefix}/include/epoxy/egl.h" "${prefix}/lib/libepoxy.so"; do
  if [[ ! -e "${file}" ]]; then
    echo "Missing expected libepoxy artifact: ${file}" >&2
    exit 50
  fi
done

file "${prefix}/lib/libepoxy.so" || true
"${readelf}" -d "${prefix}/lib/libepoxy.so" | grep -E 'NEEDED|SONAME' || true

echo "WPE LibEpoxy dependency probe OK: ${prefix}"
