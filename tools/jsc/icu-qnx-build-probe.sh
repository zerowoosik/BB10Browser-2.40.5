#!/usr/bin/env bash
set -euo pipefail

toolchain_root="${BB10_GCC9_ROOT:-/work/tgxbb10-gcc9/root/qnx800}"
icu_version="${ICU_VERSION:-66_1}"
icu_release="${ICU_RELEASE:-66-1}"
jobs="${ICU_BUILD_JOBS:-4}"
icu_root="${ICU_BUILD_ROOT:-/workspace/.bb10-build/icu}"
prefix="${ICU_PREFIX:-${icu_root}/qnx-arm-icu-${icu_version}}"
archive="${icu_root}/icu4c-${icu_version}-src.tgz"
url="${ICU_URL:-https://github.com/unicode-org/icu/releases/download/release-${icu_release}/icu4c-${icu_version}-src.tgz}"
src_dir="${icu_root}/icu/source"
host_build="${icu_root}/build-host-${icu_version}"
target_build="${icu_root}/build-qnx-arm-${icu_version}-unrenamed"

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

compiler_c="${toolchain_root}/bin/arm-blackberry-qnx8eabi-gcc"
compiler_cxx="${toolchain_root}/bin/arm-blackberry-qnx8eabi-g++"
ar="${toolchain_root}/bin/arm-blackberry-qnx8eabi-ar"
ranlib="${toolchain_root}/bin/arm-blackberry-qnx8eabi-ranlib"
strip="${toolchain_root}/bin/arm-blackberry-qnx8eabi-strip"
nm="${toolchain_root}/bin/arm-blackberry-qnx8eabi-nm"

for tool in curl tar make gcc g++ perl python3 "${compiler_c}" "${compiler_cxx}" "${ar}" "${ranlib}"; do
  if ! command -v "${tool}" >/dev/null 2>&1; then
    echo "Missing required tool: ${tool}" >&2
    exit 30
  fi
done

mkdir -p "${icu_root}"

if [[ ! -f "${archive}" ]]; then
  echo "Downloading ICU ${icu_version}: ${url}"
  curl -L --fail --output "${archive}" "${url}"
else
  echo "Using existing ICU archive: ${archive}"
fi

if [[ ! -x "${src_dir}/configure" ]]; then
  echo "Extracting ICU source..."
  rm -rf "${icu_root}/icu"
  tar -xzf "${archive}" -C "${icu_root}"
fi

if [[ ! -x "${src_dir}/configure" ]]; then
  echo "ICU source configure script is missing: ${src_dir}/configure" >&2
  exit 31
fi

apply_icu_qnx_patches() {
  local plurrule="${src_dir}/i18n/plurrule.cpp"

  if [[ -f "${plurrule}" ]] && grep -q 'n = fmod(n, opNum);' "${plurrule}"; then
    echo "Patching ICU plurrule.cpp fmod() argument type for QNX GCC/libstdc++."
    perl -0pi.bak -e 's/n = fmod\(n, opNum\);/n = fmod(n, static_cast<double>(opNum));/g' "${plurrule}"
  fi
}

apply_icu_qnx_patches

echo "ICU source: ${src_dir}"
echo "ICU prefix: ${prefix}"
echo "Build jobs: ${jobs}"
"${compiler_cxx}" --version | head -n 1

mkdir -p "${host_build}"
if [[ ! -f "${host_build}/config.status" ]]; then
  echo "Configuring native ICU host tools..."
  rm -rf "${host_build}"
  mkdir -p "${host_build}"
  (
    cd "${host_build}"
    "${src_dir}/configure" \
      --prefix="${icu_root}/host-${icu_version}" \
      --disable-samples \
      --disable-tests
  )
fi

echo "Building native ICU host tools..."
make -C "${host_build}" -j "${jobs}"

renaming_args=()
if "${src_dir}/configure" --help | grep -q -- '--disable-renaming'; then
  renaming_args+=(--disable-renaming)
fi

if [[ ! -f "${target_build}/config.status" ]]; then
  echo "Configuring QNX ARM ICU target libraries..."
  rm -rf "${target_build}"
  mkdir -p "${target_build}"

  configured=0
  for host_triplet in arm-blackberry-qnx8eabi arm-unknown-nto-qnx8.0.0eabi arm-unknown-nto-qnx; do
    echo "Trying ICU target host triplet: ${host_triplet}"
    if (
      cd "${target_build}"
      env \
        CC="${compiler_c} --sysroot=${QNX_TARGET}" \
        CXX="${compiler_cxx} --sysroot=${QNX_TARGET}" \
        AR="${ar}" \
        RANLIB="${ranlib}" \
        STRIP="${strip}" \
        CPPFLAGS="-DU_DISABLE_RENAMING=1 -D__QNXNTO__" \
        CFLAGS="-O2 -fPIC" \
        CXXFLAGS="-O2 -fPIC -std=c++11" \
        LDFLAGS="-Wl,-rpath-link,${QNX_TARGET}/usr/lib" \
        "${src_dir}/configure" \
          --host="${host_triplet}" \
          --prefix="${prefix}" \
          --with-cross-build="${host_build}" \
          --enable-shared \
          --disable-static \
          --disable-samples \
          --disable-tests \
          --disable-tools \
          "${renaming_args[@]}"
    ); then
      configured=1
      echo "ICU target configure OK with ${host_triplet}"
      break
    fi

    rm -rf "${target_build:?}"/*
  done

  if [[ "${configured}" -ne 1 ]]; then
    echo "ICU target configure failed for all tried QNX host triplets." >&2
    exit 40
  fi
fi

echo "Building QNX ARM ICU target libraries..."
make -C "${target_build}" -j "${jobs}"
make -C "${target_build}" install

for lib in libicuuc.so libicui18n.so libicudata.so; do
  if [[ ! -f "${prefix}/lib/${lib}" ]]; then
    echo "Missing ICU target library: ${prefix}/lib/${lib}" >&2
    exit 50
  fi
  file "${prefix}/lib/${lib}" || true
done

echo "ICU symbol probe:"
"${nm}" -D "${prefix}/lib/libicuuc.so" | grep -E ' (u_getVersion|u_strlen)(_66)?$' || true
"${nm}" -D "${prefix}/lib/libicui18n.so" | grep -E ' (udat_formatForFields|unumf_openResult|ureldatefmt_open|ucfpos_open)(_66)?$' || true

echo "ICU QNX ARM build probe OK: ${prefix}"
