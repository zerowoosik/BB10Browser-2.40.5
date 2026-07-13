#!/usr/bin/env bash
set -euo pipefail

# Build a Brotli-enabled libsoup3 experiment without mutating the stable
# Soup3/HTTP2 prefix or runtime.  The PowerShell launcher mounts the stable
# workspace volume read-only at /stable and a dedicated A/B volume at
# /workspace.

toolchain_root="${BB10_GCC9_ROOT:-/work/tgxbb10-gcc9/root/qnx800}"
stable_root="${WPE_STABLE_ROOT:-/stable}"
stable_prefix="${WPE_STABLE_SOUP3_PREFIX:-${stable_root}/.bb10-build/wpe-deps-soup3-opt/qnx-arm}"
stable_runtime="${WPE_STABLE_SOUP3_RUNTIME:-${stable_root}/.bb10-build/wpe-runtime/qnx-arm-wpe-soup3-opt}"
experiment_root="${WPE_BROTLI_AB_ROOT:-/workspace/.bb10-build/wpe-soup3-brotli-ab}"
prefix="${WPE_BROTLI_AB_PREFIX:-/workspace/.bb10-build/wpe-deps-soup3-brotli-ab/qnx-arm}"
runtime="${WPE_BROTLI_AB_RUNTIME:-/workspace/.bb10-build/wpe-runtime/qnx-arm-wpe-soup3-brotli-ab}"
icu_prefix="${WPE_ICU_PREFIX:-${stable_root}/.bb10-build/icu/qnx-arm-icu-66_1}"
jobs="${WPE_DEPS_JOBS:-4}"
brotli_version="${BROTLI_VERSION:-1.1.0}"
brotli_sha256="${BROTLI_SHA256:-e720a6ca29428b803f4ad165371771f5398faba397edf6778837a18599ea13ff}"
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

for path in \
  "${stable_prefix}/lib/pkgconfig/libsoup-3.0.pc" \
  "${stable_prefix}/lib/libnghttp2.so" \
  "${stable_runtime}/lib/libWPEWebKit-2.0.so.1" \
  "${stable_runtime}/lib/libsoup-3.0.so.0" \
  "${icu_prefix}/lib/pkgconfig/icu-uc.pc" \
  "${cc}" "${readelf}"; do
  [[ -e "${path}" ]] || { echo "missing stable Brotli A/B input: ${path}" >&2; exit 20; }
done
for tool in curl tar cmake ninja meson pkg-config sha256sum python3; do
  command -v "${tool}" >/dev/null || { echo "missing Brotli A/B build tool: ${tool}" >&2; exit 21; }
done

stable_webkit_sha_before="$(sha256sum "${stable_runtime}/lib/libWPEWebKit-2.0.so.1" | awk '{print $1}')"
stable_soup_sha_before="$(sha256sum "${stable_runtime}/lib/libsoup-3.0.so.0" | awk '{print $1}')"

rm -rf "${experiment_root}" "${prefix}" "${runtime}"
mkdir -p "${experiment_root}/src" "${experiment_root}/build" "$(dirname "${prefix}")" "$(dirname "${runtime}")"

echo "Seeding isolated Brotli prefix from stable Soup3 prefix"
cp -a "${stable_prefix}" "${prefix}"

# The known-good prefix was originally installed below /workspace, so some
# pkg-config metadata intentionally contains those absolute install prefixes.
# Recreate only those paths as aliases inside the dedicated experiment volume;
# never write them into the read-only stable volume.
for alias in \
  /workspace/.bb10-build/wpe-deps/qnx-arm \
  /workspace/.bb10-build/wpe-deps-soup3-opt/qnx-arm; do
  if [[ -e "${alias}" || -L "${alias}" ]]; then
    rm -rf "${alias}"
  fi
  mkdir -p "$(dirname "${alias}")"
  ln -s "${prefix}" "${alias}"
done
if [[ -e /workspace/.bb10-build/icu || -L /workspace/.bb10-build/icu ]]; then
  rm -rf /workspace/.bb10-build/icu
fi
ln -s "${stable_root}/.bb10-build/icu" /workspace/.bb10-build/icu

brotli_archive="${experiment_root}/src/brotli-${brotli_version}.tar.gz"
brotli_src="${experiment_root}/src/brotli-${brotli_version}"
brotli_build="${experiment_root}/build/brotli-${brotli_version}-qnx-arm"
brotli_toolchain="${experiment_root}/build/brotli-${brotli_version}-qnx-arm.toolchain.cmake"
brotli_url="https://github.com/google/brotli/archive/refs/tags/v${brotli_version}.tar.gz"

if [[ ! -f "${brotli_archive}" ]]; then
  curl -L --fail --retry 3 --output "${brotli_archive}.tmp" "${brotli_url}"
  mv "${brotli_archive}.tmp" "${brotli_archive}"
fi
printf '%s  %s\n' "${brotli_sha256}" "${brotli_archive}" | sha256sum --check --status || {
  echo "Brotli source checksum mismatch: ${brotli_archive}" >&2
  exit 22
}
tar -xf "${brotli_archive}" -C "${experiment_root}/src"

cat > "${brotli_toolchain}" <<EOF
set(CMAKE_SYSTEM_NAME QNX)
set(CMAKE_SYSTEM_PROCESSOR armv7)
set(CMAKE_SYSROOT "${QNX_TARGET}")
set(CMAKE_C_COMPILER "${cc}")
set(CMAKE_AR "${ar}")
set(CMAKE_RANLIB "${ranlib}")
set(CMAKE_STRIP "${strip}")
set(CMAKE_FIND_ROOT_PATH "${prefix}" "${QNX_TARGET}")
set(CMAKE_FIND_ROOT_PATH_MODE_PROGRAM NEVER)
set(CMAKE_FIND_ROOT_PATH_MODE_LIBRARY ONLY)
set(CMAKE_FIND_ROOT_PATH_MODE_INCLUDE ONLY)
set(CMAKE_C_FLAGS_INIT "${arm_flags}")
set(CMAKE_SHARED_LINKER_FLAGS_INIT "-Wl,-rpath-link,${prefix}/lib -Wl,-rpath-link,${QNX_TARGET}/usr/lib")
EOF

echo "Building Google Brotli ${brotli_version} for QNX ARM"
cmake -S "${brotli_src}" -B "${brotli_build}" -G Ninja \
  -DCMAKE_TOOLCHAIN_FILE="${brotli_toolchain}" \
  -DCMAKE_INSTALL_PREFIX="${prefix}" \
  -DCMAKE_INSTALL_LIBDIR=lib \
  -DCMAKE_BUILD_TYPE=Release \
  -DCMAKE_SKIP_RPATH=ON \
  -DBUILD_SHARED_LIBS=ON \
  -DBROTLI_DISABLE_TESTS=ON
# The upstream default target also builds the `brotli` CLI. QNX 8 has no
# Linux-style stat.st_atim/utimensat API used only by that tool. libsoup needs
# the decoder and common libraries, so build and install exactly those targets
# rather than carrying a dead command-line program (or an unnecessary encoder)
# in the browser runtime.
cmake --build "${brotli_build}" --target brotlidec brotlicommon --parallel "${jobs}"
mkdir -p "${prefix}/lib/pkgconfig" "${prefix}/include"
rm -f "${prefix}/lib/libbrotlidec.so"* "${prefix}/lib/libbrotlicommon.so"*
cp "${brotli_build}/libbrotlidec.so.${brotli_version}" \
  "${prefix}/lib/libbrotlidec.so.${brotli_version}"
cp "${brotli_build}/libbrotlicommon.so.${brotli_version}" \
  "${prefix}/lib/libbrotlicommon.so.${brotli_version}"
ln -s "libbrotlidec.so.${brotli_version}" "${prefix}/lib/libbrotlidec.so.1"
ln -s "libbrotlidec.so.1" "${prefix}/lib/libbrotlidec.so"
ln -s "libbrotlicommon.so.${brotli_version}" "${prefix}/lib/libbrotlicommon.so.1"
ln -s "libbrotlicommon.so.1" "${prefix}/lib/libbrotlicommon.so"
cp -a "${brotli_src}/c/include/brotli" "${prefix}/include/"
cp "${brotli_build}/libbrotlidec.pc" "${prefix}/lib/pkgconfig/"
cp "${brotli_build}/libbrotlicommon.pc" "${prefix}/lib/pkgconfig/"

export PKG_CONFIG_SYSROOT_DIR=
export PKG_CONFIG_LIBDIR="${prefix}/lib/pkgconfig:${icu_prefix}/lib/pkgconfig:${QNX_TARGET}/usr/lib/pkgconfig:${QNX_TARGET}/usr/share/pkgconfig"
pkg-config --exists 'libbrotlidec >= 1.0.6' || {
  echo "Brotli decoder pkg-config metadata is missing from ${prefix}" >&2
  exit 23
}

libsoup_series="${libsoup_version%.*}"
libsoup_archive="${experiment_root}/src/libsoup-${libsoup_version}.tar.xz"
libsoup_src="${experiment_root}/src/libsoup-${libsoup_version}"
libsoup_build="${experiment_root}/build/libsoup-${libsoup_version}-qnx-arm-brotli"
libsoup_cross="${experiment_root}/build/libsoup-${libsoup_version}-qnx-arm-brotli.cross"
libsoup_url="https://download.gnome.org/sources/libsoup/${libsoup_series}/libsoup-${libsoup_version}.tar.xz"

if [[ ! -f "${libsoup_archive}" ]]; then
  curl -L --fail --retry 3 --output "${libsoup_archive}.tmp" "${libsoup_url}"
  mv "${libsoup_archive}.tmp" "${libsoup_archive}"
fi
tar -xf "${libsoup_archive}" -C "${experiment_root}/src"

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

echo "Building libsoup ${libsoup_version} with HTTP/2 and Brotli"
meson setup "${libsoup_build}" "${libsoup_src}" \
  --cross-file "${libsoup_cross}" --prefix "${prefix}" --libdir lib \
  --buildtype release --wrap-mode nodownload -Ddefault_library=shared \
  -Dtests=false -Dinstalled_tests=false -Ddocs=disabled \
  -Dintrospection=disabled -Dvapi=disabled -Dgssapi=disabled \
  -Dsysprof=disabled -Dtls_check=false -Dbrotli=enabled -Dntlm=disabled
ninja -C "${libsoup_build}" -j "${jobs}" libsoup/libsoup-3.0.so.0.7.0
meson install -C "${libsoup_build}" --no-rebuild

python3 /workspace/tools/wpe/fix-libz-needed.py "${prefix}/lib/libsoup-3.0.so.0.7.0"

soup_dynamic="$("${readelf}" -d "${prefix}/lib/libsoup-3.0.so.0")"
grep -q 'Shared library: \[libnghttp2.so' <<< "${soup_dynamic}" || {
  echo "Brotli A/B libsoup lost HTTP/2 linkage" >&2
  exit 50
}
grep -q 'Shared library: \[libbrotlidec.so' <<< "${soup_dynamic}" || {
  echo "Brotli A/B libsoup is not linked to libbrotlidec" >&2
  exit 51
}

echo "Creating isolated Brotli runtime from stable runtime"
cp -a "${stable_runtime}" "${runtime}"

copy_soname_to_runtime() {
  local source="$1"
  local soname
  soname="$("${readelf}" -d "${source}" | sed -n 's/.*Library soname: \[\(.*\)\].*/\1/p' | head -n 1)"
  [[ -n "${soname}" ]] || { echo "missing SONAME in ${source}" >&2; exit 52; }
  cp -L "${source}" "${runtime}/lib/${soname}"
  chmod 0644 "${runtime}/lib/${soname}"
  echo "Runtime library: ${soname}"
}

copy_soname_to_runtime "${prefix}/lib/libsoup-3.0.so.0"
copy_soname_to_runtime "${prefix}/lib/libbrotlidec.so"
copy_soname_to_runtime "${prefix}/lib/libbrotlicommon.so"

smoke_src="${experiment_root}/build/brotli-decode-smoke.c"
smoke_bin="${experiment_root}/build/brotli-decode-smoke-qnx-arm"
cat > "${smoke_src}" <<'EOF'
#include <brotli/decode.h>
#include <stddef.h>
#include <stdint.h>

int main(void)
{
    static const uint8_t input[] = { 0x3b, 0x00 };
    uint8_t output[16];
    size_t output_size = sizeof(output);
    BrotliDecoderResult result = BrotliDecoderDecompress(sizeof(input), input, &output_size, output);
    return BrotliDecoderVersion() == 0 || result == BROTLI_DECODER_RESULT_NEEDS_MORE_OUTPUT;
}
EOF
"${cc}" --sysroot="${QNX_TARGET}" ${arm_flags} \
  -I"${prefix}/include" -L"${prefix}/lib" \
  -Wl,-rpath-link,"${prefix}/lib" -Wl,-rpath-link,"${QNX_TARGET}/usr/lib" \
  "${smoke_src}" -lbrotlidec -o "${smoke_bin}"
grep -q 'Shared library: \[libbrotlidec.so' < <("${readelf}" -d "${smoke_bin}") || {
  echo "QNX ARM Brotli decode smoke is not dynamically linked to libbrotlidec" >&2
  exit 53
}

WPE_STABLE_SOUP3_RUNTIME="${stable_runtime}" \
WPE_BROTLI_AB_PREFIX="${prefix}" \
WPE_BROTLI_AB_RUNTIME="${runtime}" \
BB10_GCC9_ROOT="${toolchain_root}" \
  bash /workspace/tools/wpe/wpe-soup3-brotli-runtime-verify.sh

stable_webkit_sha_after="$(sha256sum "${stable_runtime}/lib/libWPEWebKit-2.0.so.1" | awk '{print $1}')"
stable_soup_sha_after="$(sha256sum "${stable_runtime}/lib/libsoup-3.0.so.0" | awk '{print $1}')"
[[ "${stable_webkit_sha_before}" == "${stable_webkit_sha_after}" ]] || {
  echo "FATAL: stable WebKit runtime changed during Brotli A/B build" >&2
  exit 60
}
[[ "${stable_soup_sha_before}" == "${stable_soup_sha_after}" ]] || {
  echo "FATAL: stable libsoup runtime changed during Brotli A/B build" >&2
  exit 61
}

echo "SOUP3_BROTLI_AB_BUILD_OK prefix=${prefix} runtime=${runtime} jobs=${jobs}"
echo "SOUP3_BROTLI_STABLE_UNTOUCHED webkit_sha256=${stable_webkit_sha_after} soup_sha256=${stable_soup_sha_after}"
