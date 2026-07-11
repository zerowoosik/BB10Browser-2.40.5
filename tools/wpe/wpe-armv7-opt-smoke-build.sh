#!/usr/bin/env bash
set -euo pipefail

toolchain_root="${BB10_GCC9_ROOT:-/work/tgxbb10-gcc9/root/qnx800}"
out_dir="${BB10_ARMV7_SMOKE_OUT:-/workspace/.bb10-build/armv7-opt-smoke}"
source_file="${BB10_ARMV7_SMOKE_SOURCE:-/workspace/tools/wpe/armv7-opt-smoke.c}"
compiler="${toolchain_root}/bin/arm-blackberry-qnx8eabi-gcc"
readelf="${toolchain_root}/bin/arm-blackberry-qnx8eabi-readelf"
objdump="${toolchain_root}/bin/arm-blackberry-qnx8eabi-objdump"
sysroot="${toolchain_root}/arm-blackberry-qnx8eabi"
common=(--sysroot="${sysroot}" -Wall -Wextra -Werror -march=armv7-a -mfloat-abi=softfp)
optimized=(-O2 -mthumb -mtune=cortex-a15 -mfpu=neon -fomit-frame-pointer)

for path in "${compiler}" "${readelf}" "${objdump}" "${source_file}"; do
    [[ -e "${path}" ]] || { echo "missing ARMv7 smoke input: ${path}" >&2; exit 20; }
done

mkdir -p "${out_dir}"
"${compiler}" "${common[@]}" -O2 -DBB10_USE_NEON=0 \
    "${source_file}" -o "${out_dir}/armv7-opt-smoke-baseline"
"${compiler}" "${common[@]}" "${optimized[@]}" -DBB10_USE_NEON=1 \
    "${source_file}" -o "${out_dir}/armv7-opt-smoke-neon"

"${readelf}" -h "${out_dir}/armv7-opt-smoke-neon" > "${out_dir}/readelf-header.txt"
"${readelf}" -A "${out_dir}/armv7-opt-smoke-neon" > "${out_dir}/readelf-attributes.txt" || true
"${objdump}" -d "${out_dir}/armv7-opt-smoke-neon" > "${out_dir}/objdump-neon.txt"

grep -q 'ARM' "${out_dir}/readelf-header.txt"
grep -q 'Tag_THUMB_ISA_use: Thumb-2' "${out_dir}/readelf-attributes.txt"
if ! grep -Eq '\bv(add|ld1|st1)\.' "${out_dir}/objdump-neon.txt"; then
    echo "FATAL: optimized smoke binary contains no expected NEON instructions" >&2
    exit 30
fi

sha256sum "${out_dir}/armv7-opt-smoke-baseline" \
    "${out_dir}/armv7-opt-smoke-neon" > "${out_dir}/SHA256SUMS"
echo "ARMV7_OPT_BUILD_OK baseline=${out_dir}/armv7-opt-smoke-baseline neon=${out_dir}/armv7-opt-smoke-neon"
