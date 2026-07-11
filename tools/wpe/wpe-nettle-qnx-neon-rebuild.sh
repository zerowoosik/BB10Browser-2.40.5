#!/usr/bin/env bash
set -euo pipefail

jobs="${WPE_JOBS:-4}"
toolchain_root="${BB10_GCC9_ROOT:-/work/tgxbb10-gcc9/root/qnx800}"
source_dir="${NETTLE_SOURCE_DIR:-/workspace/.bb10-build/wpe-deps/src/nettle-3.8.1}"
deps_prefix="${WPE_DEPS_PREFIX:-/workspace/.bb10-build/wpe-deps/qnx-arm}"
bundle_root="${WPE_BUNDLE_ROOT:-/workspace/.bb10-build/wpe-runtime/qnx-arm-wpe-smoke}"
benchmark_dir="${NETTLE_BENCHMARK_DIR:-/workspace/.bb10-build/nettle-benchmark}"
cc="${toolchain_root}/bin/arm-blackberry-qnx8eabi-gcc"
readelf="${toolchain_root}/bin/arm-blackberry-qnx8eabi-readelf"
fat_setup="${source_dir}/fat-setup.h"

export QNX_TARGET="${toolchain_root}/arm-blackberry-qnx8eabi"
export QNX_HOST="${toolchain_root}/x86_64-linux"
export QNX_CONFIGURATION="/work/tgxbb10-gcc9/bbndk"
export QNX_PREBUILT="${QNX_HOST}/arm-blackberry-qnx8eabi"
export QNX_PREBUILT_GCCLIB="${QNX_HOST}/arm-blackberry-qnx8eabi/lib64/gcc/arm-blackberry-qnx8eabi/9.3.0"
export QNX_INC="${toolchain_root}/include"
export LD_LIBRARY_PATH="${toolchain_root}/x86_64-linux/arm-blackberry-qnx8eabi/lib64:${LD_LIBRARY_PATH:-}"
export PATH="${toolchain_root}/bin:${PATH}"

for path in "${source_dir}/config.status" "${fat_setup}" "${cc}" \
        "/workspace/tools/wpe/wpe-runtime-bundle.sh" \
        "/workspace/tools/wpe/wpe-nettle-benchmark.c"; do
    if [[ ! -e "${path}" ]]; then
        echo "Missing required Nettle build input: ${path}" >&2
        exit 20
    fi
done

if ! grep -q 'BB10BROWSER_QNX_NETTLE_OVERRIDE_V1' "${fat_setup}"; then
    FAT_SETUP="${fat_setup}" perl -0pi -e '
      my $old = "#if !HAVE_SECURE_GETENV\n#define secure_getenv(s) NULL\n#endif";
      my $new = <<"PATCH";
#if !HAVE_SECURE_GETENV
/* BB10BROWSER_QNX_NETTLE_OVERRIDE_V1: QNX has no secure_getenv(), but
 * WebKit processes are not setuid. Permit the explicit FAT override so
 * ARMv7/NEON dispatch does not depend on Linux /proc/cpuinfo. */
#if defined(__QNXNTO__)
#define secure_getenv(s) getenv(s)
#else
#define secure_getenv(s) NULL
#endif
#endif
PATCH
      chomp $new;
      die "Expected secure_getenv fallback was not found\n" unless index($_, $old) >= 0;
      s/\Q$old\E/$new/;
    ' "${fat_setup}"
fi

grep -q 'BB10BROWSER_QNX_NETTLE_OVERRIDE_V1' "${fat_setup}"
started="$(date +%s)"
make -C "${source_dir}" -j"${jobs}"
make -C "${source_dir}" install
elapsed="$(( $(date +%s) - started ))"

nettle_real="$(readlink -f "${deps_prefix}/lib/libnettle.so.8")"
if [[ ! -f "${nettle_real}" ]]; then
    echo "Installed libnettle.so.8 is missing" >&2
    exit 21
fi
"${readelf}" -d "${nettle_real}" | grep -q 'SONAME.*libnettle.so.8'

# Refresh the named-volume runtime closure. This does not rebuild WebKit.
bash /workspace/tools/wpe/wpe-runtime-bundle.sh

mkdir -p "${benchmark_dir}"
"${cc}" --sysroot="${toolchain_root}/arm-blackberry-qnx8eabi" \
    -O2 -Wall \
    -I"${deps_prefix}/include" \
    -L"${deps_prefix}/lib" \
    -Wl,-rpath-link,"${deps_prefix}/lib" \
    -o "${benchmark_dir}/nettle-benchmark" \
    /workspace/tools/wpe/wpe-nettle-benchmark.c \
    -lnettle -lsocket

"${readelf}" -d "${benchmark_dir}/nettle-benchmark" \
    | grep -q 'Shared library: \[libnettle.so.8\]'
cp -L "${nettle_real}" "${benchmark_dir}/libnettle.so.8"
chmod 0755 "${benchmark_dir}/nettle-benchmark"
chmod 0644 "${benchmark_dir}/libnettle.so.8"

echo "NETTLE_QNX_NEON_BUILD_OK seconds=${elapsed} library=${nettle_real}"
echo "NETTLE_BENCHMARK_BUILD_OK binary=${benchmark_dir}/nettle-benchmark"
