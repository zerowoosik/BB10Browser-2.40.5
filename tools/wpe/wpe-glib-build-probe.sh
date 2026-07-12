#!/usr/bin/env bash
set -euo pipefail

toolchain_root="${BB10_GCC9_ROOT:-/work/tgxbb10-gcc9/root/qnx800}"
deps_root="${WPE_DEPS_ROOT:-/workspace/.bb10-build/wpe-deps}"
prefix="${WPE_DEPS_PREFIX:-${deps_root}/qnx-arm}"
jobs="${WPE_DEPS_JOBS:-4}"
force_rebuild="${WPE_GLIB_FORCE_REBUILD:-0}"
libffi_version="${LIBFFI_VERSION:-3.4.6}"
glib_version="${GLIB_VERSION:-2.74.7}"

libffi_archive="${deps_root}/src/libffi-${libffi_version}.tar.gz"
libffi_url="${LIBFFI_URL:-https://github.com/libffi/libffi/releases/download/v${libffi_version}/libffi-${libffi_version}.tar.gz}"
libffi_src="${deps_root}/src/libffi-${libffi_version}"
libffi_build="${deps_root}/build/libffi-${libffi_version}-qnx-arm"

glib_series="${glib_version%.*}"
glib_archive="${deps_root}/src/glib-${glib_version}.tar.xz"
glib_url="${GLIB_URL:-https://download.gnome.org/sources/glib/${glib_series}/glib-${glib_version}.tar.xz}"
glib_src="${deps_root}/src/glib-${glib_version}"
glib_build="${deps_root}/build/glib-${glib_version}-qnx-arm"
cross_file="${deps_root}/build/glib-${glib_version}-qnx-arm.cross"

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

readelf="${toolchain_root}/bin/arm-blackberry-qnx8eabi-readelf"

for tool in curl tar make meson ninja pkg-config python3 "${toolchain_root}/bin/arm-blackberry-qnx8eabi-gcc"; do
  if ! command -v "${tool}" >/dev/null 2>&1; then
    echo "Missing required tool: ${tool}" >&2
    exit 30
  fi
done

mkdir -p "${deps_root}/src" "${deps_root}/build" "${prefix}"

download_archive() {
  local url="$1"
  local archive="$2"

  if [[ -f "${archive}" ]] && ! tar -tf "${archive}" >/dev/null 2>&1; then
    echo "Removing invalid archive: ${archive}"
    rm -f "${archive}"
  fi

  if [[ ! -f "${archive}" ]]; then
    local tmp_archive="${archive}.tmp"
    echo "Downloading ${url}"
    rm -f "${tmp_archive}"
    curl -L --fail --output "${tmp_archive}" "${url}"
    mv "${tmp_archive}" "${archive}"
  else
    echo "Using existing archive: ${archive}"
  fi
}

download_archive "${libffi_url}" "${libffi_archive}"
if [[ ! -d "${libffi_src}" ]]; then
  echo "Extracting ${libffi_archive}"
  tar -xf "${libffi_archive}" -C "${deps_root}/src"
fi

if [[ -f "${prefix}/lib/pkgconfig/libffi.pc" && -f "${prefix}/lib/libffi.so" ]]; then
  echo "libffi already installed: ${prefix}"
else
  echo "Building libffi ${libffi_version} for QNX ARM..."
  rm -rf "${libffi_build}"
  mkdir -p "${libffi_build}"
  (
    cd "${libffi_build}"
    CC="${toolchain_root}/bin/arm-blackberry-qnx8eabi-gcc" \
    AR="${toolchain_root}/bin/arm-blackberry-qnx8eabi-ar" \
    RANLIB="${toolchain_root}/bin/arm-blackberry-qnx8eabi-ranlib" \
    STRIP="${toolchain_root}/bin/arm-blackberry-qnx8eabi-strip" \
    CFLAGS="--sysroot=${QNX_TARGET} -D__QNXNTO__ -fPIC" \
    LDFLAGS="--sysroot=${QNX_TARGET} -lsocket" \
    lt_cv_deplibs_check_method=pass_all \
      "${libffi_src}/configure" \
        --host=arm-blackberry-qnx8eabi \
        --prefix="${prefix}" \
        --disable-static \
        --enable-shared
    make -j "${jobs}"
    make install
  )
fi

download_archive "${glib_url}" "${glib_archive}"
if [[ ! -d "${glib_src}" ]]; then
  echo "Extracting ${glib_archive}"
  tar -xf "${glib_archive}" -C "${deps_root}/src"
fi

if [[ -d "${glib_src}" ]]; then
  echo "Applying QNX GLib warning-policy patch..."
  find "${glib_src}" -type f \( -name 'meson.build' -o -name '*.py' \) -print | while IFS= read -r file; do
    if grep -q -- '-Werror=format' "${file}" &&
        ! grep -q 'BB10Browser QNX keeps format diagnostics non-fatal' "${file}"; then
      echo "  relaxing -Werror=format in ${file#${glib_src}/}"
      python3 - "$file" <<'PY'
from pathlib import Path
import sys

path = Path(sys.argv[1])
text = path.read_text()
text = text.replace("'-Werror=format',", "'-Wno-error=format', # BB10Browser QNX keeps format diagnostics non-fatal\n")
text = text.replace('"-Werror=format",', '"-Wno-error=format", # BB10Browser QNX keeps format diagnostics non-fatal\n')
text = text.replace("'-Werror=format'", "'-Wno-error=format' # BB10Browser QNX keeps format diagnostics non-fatal")
text = text.replace('"-Werror=format"', '"-Wno-error=format" # BB10Browser QNX keeps format diagnostics non-fatal')
path.write_text(text)
PY
    fi
  done

  gspawn_file="${glib_src}/glib/gspawn.c"
  if [[ -f "${gspawn_file}" ]] &&
      ! grep -q 'BB10BROWSER_QNX_POSIX_SPAWN_V1' "${gspawn_file}"; then
    echo "  enabling the standard posix_spawn declarations on QNX"
    python3 - "${gspawn_file}" <<'PY'
from pathlib import Path
import sys

path = Path(sys.argv[1])
text = path.read_text()
upstream = """#ifdef HAVE_SPAWN_H
#include <spawn.h>
#endif /* HAVE_SPAWN_H */
"""
old_qnx_disable = """#if defined(HAVE_SPAWN_H) && !defined(__QNXNTO__)
#include <spawn.h>
#endif /* HAVE_SPAWN_H && !__QNXNTO__ */
/* BB10Browser QNX avoids spawn.h sys/part.h enum constants. */
"""
new = """#ifdef HAVE_SPAWN_H
#if defined(__QNXNTO__) && defined(__EXT_QNX)
#define BB10BROWSER_RESTORE_EXT_QNX 1
#undef __EXT_QNX
#endif
#include <spawn.h>
#ifdef BB10BROWSER_RESTORE_EXT_QNX
#define __EXT_QNX 1
#undef BB10BROWSER_RESTORE_EXT_QNX
#endif
#endif /* HAVE_SPAWN_H */
/* BB10BROWSER_QNX_POSIX_SPAWN_V1: hide only the obsolete QNX partition
 * extension while including the standard POSIX spawn declarations. */
"""
if old_qnx_disable in text:
    text = text.replace(old_qnx_disable, new, 1)
elif upstream in text:
    text = text.replace(upstream, new, 1)
else:
    raise SystemExit(f"expected spawn.h include block not found in {path}")
path.write_text(text)
PY
  fi

  if ! grep -q 'BB10BROWSER_QNX_FORCE_POSIX_SPAWN_V1' "${glib_src}/meson.build"; then
    echo "  overriding the broken QNX posix_spawn feature probe"
    python3 - "${glib_src}/meson.build" <<'PY'
from pathlib import Path
import sys

path = Path(sys.argv[1])
text = path.read_text()
old = """# Check that posix_spawn() is usable; must use header
if cc.has_function('posix_spawn', prefix : '#include <spawn.h>')
  glib_conf.set('HAVE_POSIX_SPAWN', 1)
endif
"""
new = """# Check that posix_spawn() is usable; must use header.
# BB10BROWSER_QNX_FORCE_POSIX_SPAWN_V1: QNX's standard API is present, but
# its optional sys/part.h extension fails this Meson probe with GCC 9. The
# gspawn.c's patched include block hides only that unused extension.
if host_system == 'qnx'
  glib_conf.set('HAVE_POSIX_SPAWN', 1)
elif cc.has_function('posix_spawn', prefix : '#include <spawn.h>')
  glib_conf.set('HAVE_POSIX_SPAWN', 1)
endif
"""
if old not in text:
    raise SystemExit(f"expected posix_spawn Meson probe not found in {path}")
path.write_text(text.replace(old, new, 1))
PY
  fi
fi

if [[ "${force_rebuild}" != "1" && -f "${prefix}/include/glib-2.0/glib.h" && -f "${prefix}/lib/libglib-2.0.so" ]]; then
  echo "GLib already installed: ${prefix}"
else
  cat > "${cross_file}" <<EOF
[binaries]
c = '${toolchain_root}/bin/arm-blackberry-qnx8eabi-gcc'
cpp = '${toolchain_root}/bin/arm-blackberry-qnx8eabi-g++'
ar = '${toolchain_root}/bin/arm-blackberry-qnx8eabi-ar'
strip = '${toolchain_root}/bin/arm-blackberry-qnx8eabi-strip'
pkgconfig = 'pkg-config'
python = '/usr/bin/python3'

[host_machine]
system = 'qnx'
cpu_family = 'arm'
cpu = 'armv7'
endian = 'little'

[properties]
pkg_config_libdir = ['${prefix}/lib/pkgconfig', '${QNX_TARGET}/usr/lib/pkgconfig', '${QNX_TARGET}/usr/share/pkgconfig']

[built-in options]
c_args = ['--sysroot=${QNX_TARGET}', '-D__QNXNTO__', '-fPIC', '-Wno-error=format', '-Wno-error=nonnull', '-include', 'stdint.h', '-DINT16_MIN=(-32767-1)', '-DINT16_MAX=32767', '-DUINT16_MAX=65535', '-DUINT32_MAX=4294967295U']
cpp_args = ['--sysroot=${QNX_TARGET}', '-D__QNXNTO__', '-fPIC', '-Wno-error=format', '-Wno-error=nonnull']
c_link_args = ['--sysroot=${QNX_TARGET}', '-Wl,-rpath-link,${prefix}/lib', '-lsocket']
cpp_link_args = ['--sysroot=${QNX_TARGET}', '-Wl,-rpath-link,${prefix}/lib', '-lsocket']
EOF

  export PKG_CONFIG_SYSROOT_DIR=
  export PKG_CONFIG_LIBDIR="${prefix}/lib/pkgconfig:${QNX_TARGET}/usr/lib/pkgconfig:${QNX_TARGET}/usr/share/pkgconfig"

  echo "Building GLib ${glib_version} for QNX ARM (force_rebuild=${force_rebuild})..."
  if [[ "${force_rebuild}" == "1" && -f "${glib_build}/build.ninja" ]]; then
    meson compile -C "${glib_build}" -j "${jobs}"
    meson install -C "${glib_build}"
  else
    rm -rf "${glib_build}"
    meson setup "${glib_build}" "${glib_src}" \
    --cross-file "${cross_file}" \
    --prefix "${prefix}" \
    --libdir lib \
    --buildtype release \
    --wrap-mode default \
    --force-fallback-for=pcre2 \
    -Ddefault_library=shared \
    -Dforce_posix_threads=true \
    -Dtests=false \
    -Dinstalled_tests=false \
    -Dgtk_doc=false \
    -Dman=false \
    -Ddtrace=false \
    -Dsystemtap=false \
    -Dsysprof=disabled \
    -Dnls=disabled \
    -Dglib_debug=disabled \
    -Dlibelf=disabled \
    -Dlibmount=disabled \
    -Dselinux=disabled \
    -Dxattr=false \
      -Dbsymbolic_functions=false
    meson compile -C "${glib_build}" -j "${jobs}"
    meson install -C "${glib_build}"
  fi
fi

export PKG_CONFIG_SYSROOT_DIR=
export PKG_CONFIG_LIBDIR="${prefix}/lib/pkgconfig:${QNX_TARGET}/usr/lib/pkgconfig:${QNX_TARGET}/usr/share/pkgconfig"

echo "Dependency prefix: ${prefix}"
pkg-config --modversion libffi
pkg-config --modversion glib-2.0
pkg-config --modversion gobject-2.0
pkg-config --modversion gio-2.0

for file in \
  "${prefix}/include/glib-2.0/glib.h" \
  "${prefix}/lib/libffi.so" \
  "${prefix}/lib/libglib-2.0.so" \
  "${prefix}/lib/libgobject-2.0.so" \
  "${prefix}/lib/libgio-2.0.so"; do
  if [[ ! -e "${file}" ]]; then
    echo "Missing expected GLib artifact: ${file}" >&2
    exit 50
  fi
done

for lib in libffi.so libglib-2.0.so libgobject-2.0.so libgio-2.0.so; do
  file "${prefix}/lib/${lib}" || true
  "${readelf}" -d "${prefix}/lib/${lib}" | grep -E 'NEEDED|SONAME' || true
done

if [[ "${force_rebuild}" == "1" ]]; then
  if ! grep -Eq '^#define HAVE_POSIX_SPAWN 1$' "${glib_build}/config.h"; then
    echo "Patched GLib configuration did not enable HAVE_POSIX_SPAWN" >&2
    exit 51
  fi
  if ! "${readelf}" -Ws "${prefix}/lib/libglib-2.0.so.0" 2>/dev/null |
      grep 'UND.*posix_spawn' >/dev/null; then
    echo "Patched GLib does not reference posix_spawn" >&2
    exit 52
  fi
  runtime_root="${WPE_RUNTIME_ROOT:-/workspace/.bb10-build/wpe-runtime/qnx-arm-wpe-soup3-opt}"
  [[ -d "${runtime_root}/lib" ]] || { echo "Missing runtime root: ${runtime_root}" >&2; exit 53; }
  for lib in libglib-2.0.so.0 libgobject-2.0.so.0 libgio-2.0.so.0 libgmodule-2.0.so.0; do
    cp -L "${prefix}/lib/${lib}" "${runtime_root}/lib/${lib}"
  done
  echo "GLIB_QNX_POSIX_SPAWN_BUILD_OK runtime=${runtime_root}"
fi

echo "WPE GLib dependency probe OK: ${prefix}"
