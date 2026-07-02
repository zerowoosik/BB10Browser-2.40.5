#!/usr/bin/env bash
set -euo pipefail

toolchain_root="${BB10_GCC9_ROOT:-/work/tgxbb10-gcc9/root/qnx800}"
deps_root="${WPE_DEPS_ROOT:-/workspace/.bb10-build/wpe-deps}"
prefix="${WPE_DEPS_PREFIX:-${deps_root}/qnx-arm}"
jobs="${WPE_DEPS_JOBS:-4}"
gpg_error_version="${LIBGPG_ERROR_VERSION:-1.47}"
gcrypt_version="${LIBGCRYPT_VERSION:-1.10.3}"

gpg_error_archive="${deps_root}/src/libgpg-error-${gpg_error_version}.tar.bz2"
gpg_error_url="${LIBGPG_ERROR_URL:-https://gnupg.org/ftp/gcrypt/libgpg-error/libgpg-error-${gpg_error_version}.tar.bz2}"
gpg_error_src="${deps_root}/src/libgpg-error-${gpg_error_version}"
gpg_error_build="${deps_root}/build/libgpg-error-${gpg_error_version}-qnx-arm"

gcrypt_archive="${deps_root}/src/libgcrypt-${gcrypt_version}.tar.bz2"
gcrypt_url="${LIBGCRYPT_URL:-https://gnupg.org/ftp/gcrypt/libgcrypt/libgcrypt-${gcrypt_version}.tar.bz2}"
gcrypt_src="${deps_root}/src/libgcrypt-${gcrypt_version}"
gcrypt_build="${deps_root}/build/libgcrypt-${gcrypt_version}-qnx-arm"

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
export PATH="${toolchain_root}/bin:${prefix}/bin:${PATH}"

compiler_c="${toolchain_root}/bin/arm-blackberry-qnx8eabi-gcc"
ar="${toolchain_root}/bin/arm-blackberry-qnx8eabi-ar"
ranlib="${toolchain_root}/bin/arm-blackberry-qnx8eabi-ranlib"
strip="${toolchain_root}/bin/arm-blackberry-qnx8eabi-strip"
readelf="${toolchain_root}/bin/arm-blackberry-qnx8eabi-readelf"

for tool in curl make python3 pkg-config "${compiler_c}" "${ar}" "${ranlib}" "${strip}"; do
  if ! command -v "${tool}" >/dev/null 2>&1; then
    echo "Missing required tool: ${tool}" >&2
    exit 30
  fi
done

mkdir -p "${deps_root}/src" "${deps_root}/build" "${prefix}"

download_if_missing() {
  local url="$1"
  local archive="$2"
  if [[ ! -f "${archive}" ]]; then
    echo "Downloading ${url}"
    curl -L --fail --output "${archive}" "${url}"
  else
    echo "Using existing archive: ${archive}"
  fi
}

extract_if_missing() {
  local archive="$1"
  local src_dir="$2"
  if [[ ! -d "${src_dir}" ]]; then
    echo "Extracting ${archive}"
    python3 - "${archive}" "${deps_root}/src" <<'PY'
import sys
import tarfile

archive, out_dir = sys.argv[1], sys.argv[2]
with tarfile.open(archive, "r:*") as tar:
    tar.extractall(out_dir)
PY
  fi
}

common_env=(
  CC="${compiler_c} --sysroot=${QNX_TARGET}"
  AR="${ar}"
  RANLIB="${ranlib}"
  STRIP="${strip}"
  CPPFLAGS="-I${prefix}/include -D__QNXNTO__"
  CFLAGS="-O2 -fPIC"
  LDFLAGS="-L${prefix}/lib -Wl,-rpath-link,${prefix}/lib -Wl,-rpath-link,${QNX_TARGET}/usr/lib"
  LIBS="-lsocket"
  PKG_CONFIG_SYSROOT_DIR=
  PKG_CONFIG_LIBDIR="${prefix}/lib/pkgconfig:${QNX_TARGET}/usr/lib/pkgconfig:${QNX_TARGET}/usr/share/pkgconfig"
)

download_if_missing "${gpg_error_url}" "${gpg_error_archive}"
extract_if_missing "${gpg_error_archive}" "${gpg_error_src}"

qnx_lock_header="${gpg_error_src}/src/syscfg/lock-obj-pub.qnx.h"
if [[ ! -f "${qnx_lock_header}" ]]; then
  echo "Creating libgpg-error QNX lock object header: ${qnx_lock_header}"
  cat > "${qnx_lock_header}" <<'EOF'
## lock-obj-pub.qnx.h
## Created for BB10/QNX ARM.  Configure measured pthread_mutex_t as 8 bytes.
## To be included by mkheader into gpg-error.h

typedef struct
{
  long _vers;
  union {
    volatile char _priv[8];
    long _x_align;
    long *_xp_align;
  } u;
} gpgrt_lock_t;

#define GPGRT_LOCK_INITIALIZER {1,{{0,0,0,0,0,0,0,0}}}
##
## Local Variables:
## mode: c
## buffer-read-only: t
## End:
##
EOF
fi

if [[ -f "${prefix}/include/gpg-error.h" && -f "${prefix}/lib/libgpg-error.so" ]]; then
  echo "libgpg-error already installed: ${prefix}"
else
  echo "Building libgpg-error ${gpg_error_version} for QNX ARM..."
  rm -rf "${gpg_error_build}"
  mkdir -p "${gpg_error_build}"
  (
    cd "${gpg_error_build}"
    env "${common_env[@]}" \
      "${gpg_error_src}/configure" \
        --host=arm-blackberry-qnx8eabi \
        --prefix="${prefix}" \
        --enable-shared \
        --disable-static \
        --disable-nls \
        --disable-languages
    make -j "${jobs}"
    make install
  )
fi

download_if_missing "${gcrypt_url}" "${gcrypt_archive}"
extract_if_missing "${gcrypt_archive}" "${gcrypt_src}"

if [[ -f "${prefix}/include/gcrypt.h" && -f "${prefix}/lib/libgcrypt.so" ]]; then
  echo "libgcrypt already installed: ${prefix}"
else
  echo "Building libgcrypt ${gcrypt_version} for QNX ARM..."
  rm -rf "${gcrypt_build}"
  mkdir -p "${gcrypt_build}"
  (
    cd "${gcrypt_build}"
    env "${common_env[@]}" \
      GPG_ERROR_CONFIG="${prefix}/bin/gpg-error-config" \
      GPGRT_CONFIG="${prefix}/bin/gpgrt-config" \
      "${gcrypt_src}/configure" \
        --host=arm-blackberry-qnx8eabi \
        --prefix="${prefix}" \
        --enable-shared \
        --disable-static \
        --disable-asm \
        --disable-doc \
        --with-libgpg-error-prefix="${prefix}"
    make -j "${jobs}"
    make install
  )
fi

export PKG_CONFIG_SYSROOT_DIR=
export PKG_CONFIG_LIBDIR="${prefix}/lib/pkgconfig:${QNX_TARGET}/usr/lib/pkgconfig:${QNX_TARGET}/usr/share/pkgconfig"

echo "Dependency prefix: ${prefix}"
pkg-config --modversion gpg-error
pkg-config --modversion libgcrypt

for lib in "${prefix}/lib/libgpg-error.so" "${prefix}/lib/libgcrypt.so"; do
  if [[ ! -f "${lib}" ]]; then
    echo "Missing expected library: ${lib}" >&2
    exit 50
  fi
  file "${lib}" || true
  "${readelf}" -d "${lib}" | grep -E 'NEEDED|SONAME' || true
done

echo "WPE LibGcrypt dependency probe OK: ${prefix}"
