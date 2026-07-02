#!/usr/bin/env bash
set -euo pipefail

toolchain_root="${BB10_GCC9_ROOT:-/work/tgxbb10-gcc9/root/qnx800}"
build_dir="${JSC_BUILD_DIR:-/workspace/.bb10-build/jsc-gcc9/configure-wpe-2.40.5}"
target="${JSC_BUILD_TARGET:-jsc}"
jobs="${JSC_BUILD_JOBS:-2}"
log_dir="${JSC_BUILD_LOG_DIR:-${build_dir}}"
icu_prefix="${JSC_ICU_PREFIX:-}"
default_icu_prefix="/workspace/.bb10-build/icu/qnx-arm-icu-66_1"

if [[ ! -d "${toolchain_root}" ]]; then
  echo "Missing GCC9 QNX toolchain root: ${toolchain_root}" >&2
  exit 20
fi

if [[ ! -f "${build_dir}/build.ninja" && ! -f "${build_dir}/Makefile" ]]; then
  echo "Missing configured build files in ${build_dir}" >&2
  exit 30
fi

export QNX_HOST="${toolchain_root}/x86_64-linux"
export QNX_TARGET="${toolchain_root}/arm-blackberry-qnx8eabi"
export QNX_CONFIGURATION="/work/tgxbb10-gcc9/bbndk"
export QNX_PREBUILT="${QNX_HOST}/arm-blackberry-qnx8eabi"
export QNX_PREBUILT_GCCLIB="${QNX_HOST}/arm-blackberry-qnx8eabi/lib64/gcc/arm-blackberry-qnx8eabi/9.3.0"
export QNX_INC="${toolchain_root}/include"
export LD_LIBRARY_PATH="${QNX_HOST}/arm-blackberry-qnx8eabi/lib64:${LD_LIBRARY_PATH:-}"
export PATH="${toolchain_root}/bin:${PATH}"

icu_include_dir=""
if [[ -f "${build_dir}/CMakeCache.txt" ]]; then
  icu_include_dir="$(awk -F= '/^ICU_INCLUDE_DIR:PATH=/{ value = $2 } END { print value }' "${build_dir}/CMakeCache.txt")"
fi

if [[ -z "${icu_prefix}" && -d "${default_icu_prefix}/include/unicode" ]]; then
  icu_prefix="${default_icu_prefix}"
fi

if [[ -n "${icu_prefix}" && -d "${icu_prefix}/include/unicode" ]]; then
  echo "Build ICU prefix override: ${icu_prefix}"
  if [[ -f "${build_dir}/build.ninja" ]]; then
    echo "Patching build.ninja to link against QNX-built ICU libraries."
    ICU_PREFIX_FOR_NINJA="${icu_prefix}" QNX_TARGET_FOR_NINJA="${QNX_TARGET}" perl -0pi -e '
      my $p = $ENV{ICU_PREFIX_FOR_NINJA};
      my $q = $ENV{QNX_TARGET_FOR_NINJA};
      s{\Q$q/usr/lib/libicuuc.so\E}{$p/lib/libicuuc.so}g;
      s{\Q$q/usr/lib/libicui18n.so\E}{$p/lib/libicui18n.so}g;
      s{\Q$q/usr/lib/libicudata.so\E}{$p/lib/libicudata.so}g;
    ' "${build_dir}/build.ninja"
  fi
  icu_include_dir="${icu_prefix}/include"
fi

if [[ -n "${icu_include_dir}" && -d "${icu_include_dir}/unicode" ]]; then
  export CPATH="${icu_include_dir}:${CPATH:-}"
  echo "Build ICU include override: ${icu_include_dir}"
  if [[ -f "${build_dir}/build.ninja" ]] && grep -Fq -- "-isystem ${icu_include_dir}" "${build_dir}/build.ninja"; then
    echo "Patching build.ninja to use bundled ICU as a normal include, not a duplicate system include."
    ICU_INCLUDE_DIR_FOR_NINJA="${icu_include_dir}" perl -0pi -e '
      my $p = $ENV{ICU_INCLUDE_DIR_FOR_NINJA};
      s{\Q-I$p\E\s+\Q-isystem $p\E}{-I$p}g;
      s{\Q-isystem $p\E}{-I$p}g;
      s{\Q-I$p\E\s+\Q-I$p\E}{-I$p}g;
    ' "${build_dir}/build.ninja"
  fi
  if [[ -f "${build_dir}/build.ninja" ]] && ! grep -Fq -- "-DUCONFIG_NO_FORMATTING=0" "${build_dir}/build.ninja"; then
    echo "Patching build.ninja to keep ICU formatting declarations visible."
    perl -0pi -e 's{ -fdiagnostics-color=always }{ -DU_SHOW_INTERNAL_API=1 -DUCONFIG_NO_FORMATTING=0 -DU_DISABLE_RENAMING=1 -fdiagnostics-color=always }g' "${build_dir}/build.ninja"
  fi
  if [[ -f "${build_dir}/build.ninja" ]] && ! grep -Fq -- "-DU_DISABLE_RENAMING=1" "${build_dir}/build.ninja"; then
    echo "Patching build.ninja to match QNX ICU 49 unversioned library symbols."
    perl -0pi -e 's{ -DU_SHOW_INTERNAL_API=1 -DUCONFIG_NO_FORMATTING=0 }{ -DU_SHOW_INTERNAL_API=1 -DUCONFIG_NO_FORMATTING=0 -DU_DISABLE_RENAMING=1 }g' "${build_dir}/build.ninja"
  fi
fi

echo "Build directory: ${build_dir}"
echo "Build target: ${target}"
echo "Build jobs: ${jobs}"
echo "Build log directory: ${log_dir}"
arm-blackberry-qnx8eabi-g++ --version | head -n 1
cmake --version | head -n 1

if [[ "${target}" == "list" ]]; then
  if [[ -f "${build_dir}/build.ninja" ]]; then
    ninja -C "${build_dir}" -t targets all | sed -n '1,240p'
  else
    cmake --build "${build_dir}" --target help | sed -n '1,240p'
  fi
  exit 0
fi

mkdir -p "${log_dir}"
build_log="${log_dir}/jsc-build-${target}.log"
echo "Writing build log: ${build_log}"

set +e
cmake --build "${build_dir}" --target "${target}" --parallel "${jobs}" 2>&1 | tee "${build_log}"
build_rc=${PIPESTATUS[0]}
set -e

if [[ "${build_rc}" -ne 0 ]]; then
  echo "JSC build failed. Log: ${build_log}" >&2
  echo "First error-like lines:" >&2
  grep -n -E '(^|[^[:alpha:]])(fatal error|error:|undefined reference|No such file)' "${build_log}" | head -n 80 >&2 || true
  exit "${build_rc}"
fi

echo "JSC build probe OK: ${target}"
find "${build_dir}" -maxdepth 4 -type f \
  \( -name 'jsc' -o -name 'libJavaScriptCore.so*' -o -name 'libWTF.so*' \) \
  -print \
  -exec file {} \;
