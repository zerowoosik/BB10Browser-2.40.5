#!/usr/bin/env bash
set -euo pipefail

toolchain_root="${BB10_GCC9_ROOT:-/work/tgxbb10-gcc9/root/qnx800}"
wpe_icu="${WPE_ICU_INCLUDE_DIR:-/workspace/.bb10-build/wpewebkit/wpewebkit-2.40.5/Source/WTF/icu}"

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

echo "== ICU header versions =="
for header in \
  "${QNX_INC}/unicode/uvernum.h" \
  "${QNX_TARGET}/usr/include/unicode/uvernum.h" \
  "${wpe_icu}/unicode/uvernum.h"; do
  if [[ -f "${header}" ]]; then
    echo "-- ${header}"
    grep -E 'U_ICU_VERSION(_MAJOR_NUM)?|U_ICU_VERSION_SHORT' "${header}" | head -n 20 || true
  fi
done

nm_tool="$(command -v arm-blackberry-qnx8eabi-nm || command -v nm)"
echo "== ICU library symbols =="
for lib in \
  "${QNX_TARGET}/usr/lib/libicuuc.so" \
  "${QNX_TARGET}/usr/lib/libicui18n.so" \
  "${QNX_TARGET}/usr/lib/libicudata.so"; do
  if [[ -f "${lib}" ]]; then
    echo "-- ${lib}"
    file "${lib}" || true
    "${nm_tool}" -D "${lib}" 2>/dev/null | grep -E ' (u_getVersion|u_charDirection|uidna_openUTS46|uidna_nameToASCII|ucal_getCanonicalTimeZoneID|ubrk_open|utext_setup|ucol_open|udat_formatForFields)(_?[0-9]*)?$' | head -n 80 || true
  fi
done

cat > /tmp/bb10-icu-link.cpp <<'PROBE'
#include <unicode/utypes.h>
#include <unicode/uchar.h>
#include <unicode/ucal.h>
#include <unicode/uidna.h>

int main()
{
    UVersionInfo version;
    u_getVersion(version);
    (void)u_charDirection(0x41);
    UErrorCode status = U_ZERO_ERROR;
    UIDNA* idna = uidna_openUTS46(0, &status);
    if (idna)
        uidna_close(idna);
    UChar zone[8] = { 0 };
    UChar out[16] = { 0 };
    ucal_getCanonicalTimeZoneID(zone, 0, out, 16, nullptr, &status);
    return U_SUCCESS(status) ? 0 : 1;
}
PROBE

echo "== Link test with bundled ICU headers and normal renaming =="
set +e
arm-blackberry-qnx8eabi-g++ --sysroot="${QNX_TARGET}" \
  -I"${wpe_icu}" \
  -o /tmp/bb10-icu-link-renamed /tmp/bb10-icu-link.cpp \
  -L"${QNX_TARGET}/usr/lib" -licui18n -licuuc -licudata 2>&1
renamed_rc=$?
set -e
echo "renamed link rc=${renamed_rc}"

echo "== Link test with bundled ICU headers and U_DISABLE_RENAMING=1 =="
set +e
arm-blackberry-qnx8eabi-g++ --sysroot="${QNX_TARGET}" \
  -I"${wpe_icu}" -DU_DISABLE_RENAMING=1 \
  -o /tmp/bb10-icu-link-unrenamed /tmp/bb10-icu-link.cpp \
  -L"${QNX_TARGET}/usr/lib" -licui18n -licuuc -licudata 2>&1
unrenamed_rc=$?
set -e
echo "unrenamed link rc=${unrenamed_rc}"

if [[ "${unrenamed_rc}" -eq 0 ]]; then
  file /tmp/bb10-icu-link-unrenamed || true
fi
