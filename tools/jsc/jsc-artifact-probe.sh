#!/usr/bin/env bash
set -euo pipefail

toolchain_root="${BB10_GCC9_ROOT:-/work/tgxbb10-gcc9/root/qnx800}"
build_dir="${JSC_BUILD_DIR:-/workspace/.bb10-build/jsc-gcc9/configure-wpe-2.40.5}"
icu_prefix="${JSC_ICU_PREFIX:-/workspace/.bb10-build/icu/qnx-arm-icu-66_1}"

export PATH="${toolchain_root}/bin:${PATH}"
export LD_LIBRARY_PATH="${toolchain_root}/x86_64-linux/arm-blackberry-qnx8eabi/lib64:${LD_LIBRARY_PATH:-}"

jsc_bin="${build_dir}/bin/jsc"
jsc_lib="${build_dir}/lib/libJavaScriptCore.so.1.0.0"
icu_uc="${icu_prefix}/lib/libicuuc.so"
icu_i18n="${icu_prefix}/lib/libicui18n.so"
icu_data="${icu_prefix}/lib/libicudata.so"

for path in "${jsc_bin}" "${jsc_lib}" "${icu_uc}" "${icu_i18n}" "${icu_data}"; do
  if [[ ! -e "${path}" ]]; then
    echo "Missing artifact: ${path}" >&2
    exit 20
  fi
done

echo "JSC executable:"
file "${jsc_bin}"
echo

echo "JavaScriptCore library:"
file "${jsc_lib}"
echo

echo "jsc NEEDED/RUNPATH:"
arm-blackberry-qnx8eabi-readelf -d "${jsc_bin}" | grep -E 'NEEDED|RPATH|RUNPATH' || true
echo

echo "libJavaScriptCore NEEDED/RUNPATH:"
arm-blackberry-qnx8eabi-readelf -d "${jsc_lib}" | grep -E 'NEEDED|RPATH|RUNPATH' || true
echo

echo "ICU target libraries:"
for lib in "${icu_uc}" "${icu_i18n}" "${icu_data}"; do
  file -L "${lib}"
done
echo

echo "ICU unrenamed symbol check:"
arm-blackberry-qnx8eabi-nm -D "${icu_uc}" | grep -E ' (u_getVersion|u_strlen)$'
arm-blackberry-qnx8eabi-nm -D "${icu_i18n}" | grep -E ' (ucfpos_open|udat_formatForFields|udtitvfmt_openResult|unumf_openResult|ureldatefmt_open)$'

echo
echo "JSC artifact probe OK"
