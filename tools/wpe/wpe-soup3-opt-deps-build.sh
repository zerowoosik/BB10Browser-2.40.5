#!/usr/bin/env bash
set -euo pipefail

toolchain_root="${BB10_GCC9_ROOT:-/work/tgxbb10-gcc9/root/qnx800}"
base_deps_root="${WPE_BASE_DEPS_ROOT:-/workspace/.bb10-build/wpe-deps}"
base_prefix="${WPE_BASE_DEPS_PREFIX:-${base_deps_root}/qnx-arm}"
opt_root="${WPE_SOUP3_DEPS_ROOT:-/workspace/.bb10-build/wpe-deps-soup3-opt}"
prefix="${WPE_SOUP3_DEPS_PREFIX:-${opt_root}/qnx-arm}"
icu_prefix="${WPE_ICU_PREFIX:-/workspace/.bb10-build/icu/qnx-arm-icu-66_1}"
jobs="${WPE_DEPS_JOBS:-8}"
nghttp2_version="${NGHTTP2_VERSION:-1.52.0}"
libsoup_version="${LIBSOUP3_VERSION:-3.4.2}"
arm_flags="${WPE_OPT_FLAGS:--O2 -fPIC -march=armv7-a -mthumb -mtune=cortex-a15 -mfpu=neon -mfloat-abi=softfp -fomit-frame-pointer}"

export QNX_HOST="${toolchain_root}/x86_64-linux"
export QNX_TARGET="${toolchain_root}/arm-blackberry-qnx8eabi"
export QNX_CONFIGURATION="/work/tgxbb10-gcc9/bbndk"
export QNX_PREBUILT="${QNX_HOST}/arm-blackberry-qnx8eabi"
export QNX_PREBUILT_GCCLIB="${QNX_HOST}/arm-blackberry-qnx8eabi/lib64/gcc/arm-blackberry-qnx8eabi/9.3.0"
export QNX_INC="${toolchain_root}/include"
export LD_LIBRARY_PATH="${QNX_HOST}/arm-blackberry-qnx8eabi/lib64:${LD_LIBRARY_PATH:-}"
export PATH="${toolchain_root}/bin:${PATH}"

cc="${toolchain_root}/bin/arm-blackberry-qnx8eabi-gcc"
cxx="${toolchain_root}/bin/arm-blackberry-qnx8eabi-g++"
ar="${toolchain_root}/bin/arm-blackberry-qnx8eabi-ar"
ranlib="${toolchain_root}/bin/arm-blackberry-qnx8eabi-ranlib"
strip="${toolchain_root}/bin/arm-blackberry-qnx8eabi-strip"
readelf="${toolchain_root}/bin/arm-blackberry-qnx8eabi-readelf"

for path in "${base_prefix}" "${icu_prefix}" "${cc}" "${readelf}"; do
    [[ -e "${path}" ]] || { echo "missing Soup3 optimized dependency input: ${path}" >&2; exit 20; }
done
for tool in curl tar make meson ninja pkg-config; do
    command -v "${tool}" >/dev/null || { echo "missing build tool: ${tool}" >&2; exit 21; }
done

mkdir -p "${opt_root}" "${base_deps_root}/src" "${base_deps_root}/build"
if [[ ! -f "${prefix}/lib/pkgconfig/glib-2.0.pc" ]]; then
    echo "Initializing isolated Soup3 optimized prefix from the known-good Soup2 dependency closure"
    rm -rf "${prefix}"
    mkdir -p "$(dirname "${prefix}")"
    cp -a "${base_prefix}" "${prefix}"
fi

echo "Building ARMv7 optimization smoke binaries"
BB10_GCC9_ROOT="${toolchain_root}" \
    bash /workspace/tools/wpe/wpe-armv7-opt-smoke-build.sh

echo "Rebuilding image, compression and font dependencies with verified ARMv7 flags"
common_env=(
    "BB10_GCC9_ROOT=${toolchain_root}"
    "WPE_DEPS_ROOT=${base_deps_root}"
    "WPE_DEPS_PREFIX=${prefix}"
    "WPE_ICU_PREFIX=${icu_prefix}"
    "WPE_DEPS_JOBS=${jobs}"
    "WPE_OPT_FLAGS=${arm_flags}"
    "WPE_FORCE_REBUILD=1"
)
if [[ "${WPE_REBUILD_BASE_OPT_DEPS:-1}" == "1" ]]; then
    env "${common_env[@]}" bash /workspace/tools/wpe/wpe-png-build-probe.sh
    env "${common_env[@]}" bash /workspace/tools/wpe/wpe-webp-build-probe.sh
    env "${common_env[@]}" bash /workspace/tools/wpe/wpe-fonts-build-probe.sh
    env "${common_env[@]}" bash /workspace/tools/wpe/wpe-harfbuzz-build-probe.sh
else
    echo "Reusing completed ARMv7 image/compression/font rebuilds for this retry"
fi

nghttp2_archive="${base_deps_root}/src/nghttp2-${nghttp2_version}.tar.xz"
nghttp2_src="${base_deps_root}/src/nghttp2-${nghttp2_version}"
nghttp2_build="${base_deps_root}/build/nghttp2-${nghttp2_version}-qnx-arm-opt"
nghttp2_url="https://github.com/nghttp2/nghttp2/releases/download/v${nghttp2_version}/nghttp2-${nghttp2_version}.tar.xz"
if [[ ! -f "${nghttp2_archive}" ]]; then
    curl -L --fail --output "${nghttp2_archive}.tmp" "${nghttp2_url}"
    mv "${nghttp2_archive}.tmp" "${nghttp2_archive}"
fi
if [[ ! -d "${nghttp2_src}" ]]; then
    tar -xf "${nghttp2_archive}" -C "${base_deps_root}/src"
fi
echo "Building nghttp2 ${nghttp2_version}"
rm -rf "${nghttp2_build}"
mkdir -p "${nghttp2_build}"
(
    cd "${nghttp2_build}"
    env CC="${cc} --sysroot=${QNX_TARGET}" AR="${ar}" RANLIB="${ranlib}" STRIP="${strip}" \
        CFLAGS="${arm_flags}" \
        LDFLAGS="-L${prefix}/lib -Wl,-rpath-link,${prefix}/lib -Wl,-rpath-link,${QNX_TARGET}/usr/lib" \
        "${nghttp2_src}/configure" \
        --host=arm-blackberry-qnx8eabi --prefix="${prefix}" \
        --enable-lib-only --enable-shared --disable-static
    make -j "${jobs}"
    make install
)

libsoup_series="${libsoup_version%.*}"
libsoup_archive="${base_deps_root}/src/libsoup-${libsoup_version}.tar.xz"
libsoup_src="${base_deps_root}/src/libsoup-${libsoup_version}"
libsoup_build="${base_deps_root}/build/libsoup-${libsoup_version}-qnx-arm-opt"
libsoup_cross="${base_deps_root}/build/libsoup-${libsoup_version}-qnx-arm-opt.cross"
libsoup_url="https://download.gnome.org/sources/libsoup/${libsoup_series}/libsoup-${libsoup_version}.tar.xz"
if [[ ! -f "${libsoup_archive}" ]]; then
    curl -L --fail --output "${libsoup_archive}.tmp" "${libsoup_url}"
    mv "${libsoup_archive}.tmp" "${libsoup_archive}"
fi
if [[ ! -d "${libsoup_src}" ]]; then
    tar -xf "${libsoup_archive}" -C "${base_deps_root}/src"
fi

cat > "${libsoup_cross}" <<EOF
[binaries]
c = '${cc}'
cpp = '${cxx}'
ar = '${ar}'
strip = '${strip}'
pkgconfig = 'pkg-config'

[host_machine]
system = 'qnx'
cpu_family = 'arm'
cpu = 'armv7'
endian = 'little'

[properties]
pkg_config_libdir = ['${prefix}/lib/pkgconfig', '${icu_prefix}/lib/pkgconfig', '${QNX_TARGET}/usr/lib/pkgconfig', '${QNX_TARGET}/usr/share/pkgconfig']

[built-in options]
c_args = ['--sysroot=${QNX_TARGET}', '-I${prefix}/include', '-I${icu_prefix}/include', '-D__QNXNTO__', '-O2', '-fPIC', '-march=armv7-a', '-mthumb', '-mtune=cortex-a15', '-mfpu=neon', '-mfloat-abi=softfp', '-fomit-frame-pointer', '-include', 'stdint.h', '-Wno-error=format']
cpp_args = ['--sysroot=${QNX_TARGET}', '-I${prefix}/include', '-I${icu_prefix}/include', '-D__QNXNTO__', '-O2', '-fPIC', '-march=armv7-a', '-mthumb', '-mtune=cortex-a15', '-mfpu=neon', '-mfloat-abi=softfp', '-fomit-frame-pointer']
c_link_args = ['--sysroot=${QNX_TARGET}', '-L${prefix}/lib', '-L${icu_prefix}/lib', '-Wl,-rpath-link,${prefix}/lib', '-Wl,-rpath-link,${icu_prefix}/lib', '-Wl,-rpath-link,${QNX_TARGET}/usr/lib', '-lsocket']
cpp_link_args = ['--sysroot=${QNX_TARGET}', '-L${prefix}/lib', '-L${icu_prefix}/lib', '-Wl,-rpath-link,${prefix}/lib', '-Wl,-rpath-link,${icu_prefix}/lib', '-Wl,-rpath-link,${QNX_TARGET}/usr/lib', '-lsocket']
EOF

export PKG_CONFIG_SYSROOT_DIR=
export PKG_CONFIG_LIBDIR="${prefix}/lib/pkgconfig:${icu_prefix}/lib/pkgconfig:${QNX_TARGET}/usr/lib/pkgconfig:${QNX_TARGET}/usr/share/pkgconfig"
echo "Building libsoup ${libsoup_version} with HTTP/2"
rm -rf "${libsoup_build}"
meson setup "${libsoup_build}" "${libsoup_src}" \
    --cross-file "${libsoup_cross}" --prefix "${prefix}" --libdir lib \
    --buildtype release --wrap-mode nodownload -Ddefault_library=shared \
    -Dtests=false -Dinstalled_tests=false -Ddocs=disabled \
    -Dintrospection=disabled -Dvapi=disabled -Dgssapi=disabled \
    -Dsysprof=disabled -Dtls_check=false -Dbrotli=disabled -Dntlm=disabled
# Only the shared library is needed by WebKit. A default `meson compile`
# also builds example C executables; on QNX those pull ICU's C++ runtime
# transitively through GIO and fail under the C linker despite the library
# itself being complete.
ninja -C "${libsoup_build}" -j "${jobs}" libsoup/libsoup-3.0.so.0.7.0
meson install -C "${libsoup_build}" --no-rebuild

python3 /workspace/tools/wpe/fix-libz-needed.py "${prefix}/lib/libsoup-3.0.so.0.7.0"

pkg-config --modversion libnghttp2
pkg-config --modversion libsoup-3.0
for file in "${prefix}/lib/libnghttp2.so" "${prefix}/lib/libsoup-3.0.so"; do
    [[ -f "${file}" ]] || { echo "missing HTTP/2 dependency: ${file}" >&2; exit 50; }
    file "${file}"
    "${readelf}" -d "${file}" | grep -E 'NEEDED|SONAME' || true
done
if ! "${readelf}" -d "${prefix}/lib/libsoup-3.0.so" | grep -q 'libnghttp2'; then
    echo "FATAL: libsoup3 is not linked to libnghttp2" >&2
    exit 51
fi
if "${readelf}" -d "${prefix}/lib/libsoup-3.0.so" | grep NEEDED | grep -q '/workspace'; then
    echo "FATAL: libsoup3 retains an absolute named-volume dependency" >&2
    exit 52
fi
echo "SOUP3_HTTP2_DEPS_OK prefix=${prefix} flags=${arm_flags}"
