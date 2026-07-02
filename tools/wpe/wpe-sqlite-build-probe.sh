#!/usr/bin/env bash
set -euo pipefail

toolchain_root="${BB10_GCC9_ROOT:-/work/tgxbb10-gcc9/root/qnx800}"
deps_root="${WPE_DEPS_ROOT:-/workspace/.bb10-build/wpe-deps}"
prefix="${WPE_DEPS_PREFIX:-${deps_root}/qnx-arm}"
jobs="${WPE_DEPS_JOBS:-4}"
sqlite_version_num="${SQLITE_VERSION_NUM:-3450300}"
sqlite_version="${SQLITE_VERSION:-3.45.3}"
sqlite_year="${SQLITE_YEAR:-2024}"

sqlite_archive="${deps_root}/src/sqlite-autoconf-${sqlite_version_num}.tar.gz"
sqlite_url="${SQLITE_URL:-https://www.sqlite.org/${sqlite_year}/sqlite-autoconf-${sqlite_version_num}.tar.gz}"
sqlite_src="${deps_root}/src/sqlite-autoconf-${sqlite_version_num}"
sqlite_build="${deps_root}/build/sqlite-${sqlite_version}-qnx-arm"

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

if [[ -f "${sqlite_archive}" ]] && ! tar -tf "${sqlite_archive}" >/dev/null 2>&1; then
  echo "Removing invalid archive: ${sqlite_archive}"
  rm -f "${sqlite_archive}"
fi

if [[ ! -f "${sqlite_archive}" ]]; then
  tmp_archive="${sqlite_archive}.tmp"
  echo "Downloading ${sqlite_url}"
  rm -f "${tmp_archive}"
  curl -L --fail --output "${tmp_archive}" "${sqlite_url}"
  mv "${tmp_archive}" "${sqlite_archive}"
else
  echo "Using existing archive: ${sqlite_archive}"
fi

if [[ ! -d "${sqlite_src}" ]]; then
  echo "Extracting ${sqlite_archive}"
  tar -xf "${sqlite_archive}" -C "${deps_root}/src"
fi

if [[ -f "${prefix}/include/sqlite3.h" && -f "${prefix}/lib/libsqlite3.so" ]]; then
  echo "SQLite already installed: ${prefix}"
else
  echo "Building SQLite ${sqlite_version} for QNX ARM..."
  rm -rf "${sqlite_build}"
  mkdir -p "${sqlite_build}"
  (
    cd "${sqlite_build}"
    env \
      CC="${compiler_c} --sysroot=${QNX_TARGET}" \
      AR="${ar}" \
      RANLIB="${ranlib}" \
      STRIP="${strip}" \
      CPPFLAGS="-I${prefix}/include -D__QNXNTO__ -DSQLITE_THREADSAFE=1 -DSQLITE_OMIT_LOAD_EXTENSION" \
      CFLAGS="-O2 -fPIC" \
      LDFLAGS="-L${prefix}/lib -Wl,-rpath-link,${prefix}/lib -Wl,-rpath-link,${QNX_TARGET}/usr/lib" \
      LIBS="-lpthread -lm -lsocket" \
      PKG_CONFIG_SYSROOT_DIR= \
      PKG_CONFIG_LIBDIR="${prefix}/lib/pkgconfig:${QNX_TARGET}/usr/lib/pkgconfig:${QNX_TARGET}/usr/share/pkgconfig" \
      "${sqlite_src}/configure" \
        --host=arm-blackberry-qnx8eabi \
        --prefix="${prefix}" \
        --enable-shared \
        --disable-static \
        --disable-readline \
        --disable-editline \
        --disable-dynamic-extensions
    make -j "${jobs}"
    make install
  )
fi

export PKG_CONFIG_SYSROOT_DIR=
export PKG_CONFIG_LIBDIR="${prefix}/lib/pkgconfig:${QNX_TARGET}/usr/lib/pkgconfig:${QNX_TARGET}/usr/share/pkgconfig"

echo "Dependency prefix: ${prefix}"
pkg-config --modversion sqlite3

for file in "${prefix}/include/sqlite3.h" "${prefix}/lib/libsqlite3.so"; do
  if [[ ! -e "${file}" ]]; then
    echo "Missing expected SQLite artifact: ${file}" >&2
    exit 50
  fi
done

file "${prefix}/lib/libsqlite3.so" || true
"${readelf}" -d "${prefix}/lib/libsqlite3.so" | grep -E 'NEEDED|SONAME' || true

echo "WPE SQLite dependency probe OK: ${prefix}"
