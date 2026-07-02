#!/usr/bin/env bash
set -euo pipefail

toolchain_root="${BB10_GCC9_ROOT:-/work/tgxbb10-gcc9/root/qnx800}"
deps_root="${WPE_DEPS_ROOT:-/workspace/.bb10-build/wpe-deps}"
prefix="${WPE_DEPS_PREFIX:-${deps_root}/qnx-arm}"
jobs="${WPE_DEPS_JOBS:-4}"
tasn1_version="${LIBTASN1_VERSION:-4.19.0}"

tasn1_archive="${deps_root}/src/libtasn1-${tasn1_version}.tar.gz"
tasn1_url="${LIBTASN1_URL:-https://ftp.gnu.org/gnu/libtasn1/libtasn1-${tasn1_version}.tar.gz}"
tasn1_src="${deps_root}/src/libtasn1-${tasn1_version}"
tasn1_build="${deps_root}/build/libtasn1-${tasn1_version}-qnx-arm"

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
ar="${toolchain_root}/bin/arm-blackberry-qnx8eabi-ar"
ranlib="${toolchain_root}/bin/arm-blackberry-qnx8eabi-ranlib"
strip="${toolchain_root}/bin/arm-blackberry-qnx8eabi-strip"
readelf="${toolchain_root}/bin/arm-blackberry-qnx8eabi-readelf"

for tool in curl tar make pkg-config "${compiler_c}" "${ar}" "${ranlib}" "${strip}"; do
  if ! command -v "${tool}" >/dev/null 2>&1; then
    echo "Missing required tool: ${tool}" >&2
    exit 30
  fi
done

mkdir -p "${deps_root}/src" "${deps_root}/build" "${prefix}"

if [[ -f "${tasn1_archive}" ]] && ! tar -tf "${tasn1_archive}" >/dev/null 2>&1; then
  echo "Removing invalid archive: ${tasn1_archive}"
  rm -f "${tasn1_archive}"
fi

if [[ ! -f "${tasn1_archive}" ]]; then
  tmp_archive="${tasn1_archive}.tmp"
  echo "Downloading ${tasn1_url}"
  rm -f "${tmp_archive}"
  curl -L --fail --output "${tmp_archive}" "${tasn1_url}"
  mv "${tmp_archive}" "${tasn1_archive}"
else
  echo "Using existing archive: ${tasn1_archive}"
fi

if [[ ! -d "${tasn1_src}" ]]; then
  echo "Extracting ${tasn1_archive}"
  tar -xf "${tasn1_archive}" -C "${deps_root}/src"
fi

if [[ -f "${prefix}/include/libtasn1.h" && -f "${prefix}/lib/libtasn1.so" ]]; then
  echo "libtasn1 already installed: ${prefix}"
else
  echo "Building libtasn1 ${tasn1_version} for QNX ARM..."
  rm -rf "${tasn1_build}"
  mkdir -p "${tasn1_build}"
  (
    cd "${tasn1_build}"
    env \
      CC="${compiler_c} --sysroot=${QNX_TARGET}" \
      AR="${ar}" \
      RANLIB="${ranlib}" \
      STRIP="${strip}" \
      CPPFLAGS="-I${prefix}/include -D__QNXNTO__" \
      CFLAGS="-O2 -fPIC" \
      LDFLAGS="-L${prefix}/lib -Wl,-rpath-link,${prefix}/lib -Wl,-rpath-link,${QNX_TARGET}/usr/lib" \
      LIBS="-lsocket" \
      PKG_CONFIG_SYSROOT_DIR= \
      PKG_CONFIG_LIBDIR="${prefix}/lib/pkgconfig:${QNX_TARGET}/usr/lib/pkgconfig:${QNX_TARGET}/usr/share/pkgconfig" \
      "${tasn1_src}/configure" \
        --host=arm-blackberry-qnx8eabi \
        --prefix="${prefix}" \
        --enable-shared \
        --disable-static \
        --disable-doc \
        --disable-valgrind-tests
    make -j "${jobs}"
    make install
  )
fi

export PKG_CONFIG_SYSROOT_DIR=
export PKG_CONFIG_LIBDIR="${prefix}/lib/pkgconfig:${QNX_TARGET}/usr/lib/pkgconfig:${QNX_TARGET}/usr/share/pkgconfig"

echo "Dependency prefix: ${prefix}"
pkg-config --modversion libtasn1

for file in "${prefix}/include/libtasn1.h" "${prefix}/lib/pkgconfig/libtasn1.pc" "${prefix}/lib/libtasn1.so"; do
  if [[ ! -e "${file}" ]]; then
    echo "Missing expected libtasn1 artifact: ${file}" >&2
    exit 50
  fi
done

file "${prefix}/lib/libtasn1.so" || true
"${readelf}" -d "${prefix}/lib/libtasn1.so" | grep -E 'NEEDED|SONAME' || true

echo "WPE libtasn1 dependency probe OK: ${prefix}"
