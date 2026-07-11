#!/usr/bin/env bash
set -euo pipefail

toolchain_root="${BB10_GCC9_ROOT:-/work/tgxbb10-gcc9/root/qnx800}"
webkit_source="${WEBKIT_SOURCE:-/workspace/.bb10-build/wpewebkit/wpewebkit-2.40.5}"
build_dir="${WPE_BUILD_DIR:-/workspace/.bb10-build/wpe-gcc9/configure-wpe-2.40.5-minimal}"
toolchain_file="/workspace/tools/jsc/qnx-gcc9-toolchain.cmake"
generator="${WPE_CMAKE_GENERATOR:-Ninja}"
icu_prefix="${WPE_ICU_PREFIX:-/workspace/.bb10-build/icu/qnx-arm-icu-66_1}"
wpe_deps_prefix="${WPE_DEPS_PREFIX:-/workspace/.bb10-build/wpe-deps/qnx-arm}"
extra_c_flags="${WPE_EXTRA_C_FLAGS:--Wno-ignored-attributes}"
extra_cxx_flags="${WPE_EXTRA_CXX_FLAGS:--Wno-ignored-attributes}"
use_soup2="${WPE_USE_SOUP2:-ON}"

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

export PKG_CONFIG_SYSROOT_DIR="${QNX_TARGET}"
export BB10_EXTRA_FIND_ROOTS="${icu_prefix};${wpe_deps_prefix}"
export PKG_CONFIG_SYSROOT_DIR=""
export PKG_CONFIG_LIBDIR="${wpe_deps_prefix}/lib/pkgconfig:${icu_prefix}/lib/pkgconfig:${QNX_TARGET}/usr/lib/pkgconfig:${QNX_TARGET}/usr/share/pkgconfig"

if [[ ! -f "${webkit_source}/CMakeLists.txt" ]]; then
  echo "WebKit source root is missing CMakeLists.txt: ${webkit_source}" >&2
  exit 30
fi

if [[ ! -f "${webkit_source}/Source/cmake/OptionsWPE.cmake" ]]; then
  echo "WebKit source root is missing WPE port options: ${webkit_source}/Source/cmake/OptionsWPE.cmake" >&2
  exit 31
fi

if ! command -v cmake >/dev/null 2>&1; then
  echo "cmake is not installed in the host image." >&2
  exit 40
fi

if [[ "${generator}" == "Ninja" ]] && ! command -v ninja >/dev/null 2>&1; then
  echo "Requested CMake generator Ninja, but ninja is not installed." >&2
  exit 41
fi

echo "Applying shared JSC/QNX source patches before WPE configure..."
JSC_PATCH_ONLY=1 \
BB10_GCC9_ROOT="${toolchain_root}" \
WEBKIT_SOURCE="${webkit_source}" \
JSC_BUILD_DIR="${build_dir}/patch-only" \
bash /workspace/tools/jsc/jsc-configure-probe.sh

gcc9_backport_script="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/wpe-gcc9-cxx20-backport.sh"
if [[ -f "${gcc9_backport_script}" ]]; then
  echo "Applying GCC 9.3 C++20 backport (needed for WPE 2.42.x sources)..."
  WEBKIT_SOURCE="${webkit_source}" bash "${gcc9_backport_script}"
fi

qnx_stackbounds_script="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/wpe-webkit-qnx-stackbounds-patch.sh"
if [[ -f "${qnx_stackbounds_script}" ]]; then
  echo "Applying real QNX StackBounds patch for WPE sources..."
  WEBKIT_SOURCE="${webkit_source}" bash "${qnx_stackbounds_script}"
fi

wpe_options="${webkit_source}/Source/cmake/OptionsWPE.cmake"
if [[ -f "${wpe_options}" ]] &&
    grep -q 'SET_AND_EXPOSE_TO_BUILD(USE_GBM TRUE)' "${wpe_options}" &&
    ! grep -q 'BB10Browser QNX disables GBM for Screen/EGL backend work' "${wpe_options}"; then
  echo "Patching WPE options to keep GBM disabled on QNX..."
  python3 - "${wpe_options}" <<'PY'
from pathlib import Path
import sys

path = Path(sys.argv[1])
text = path.read_text()
old = "SET_AND_EXPOSE_TO_BUILD(USE_GBM TRUE)"
new = """if (CMAKE_SYSTEM_NAME STREQUAL "QNX")
    # BB10Browser QNX disables GBM for Screen/EGL backend work.
    SET_AND_EXPOSE_TO_BUILD(USE_GBM FALSE)
else ()
    SET_AND_EXPOSE_TO_BUILD(USE_GBM TRUE)
endif ()"""
if old not in text:
    raise SystemExit(f"expected USE_GBM line not found in {path}")
path.write_text(text.replace(old, new, 1))
PY
fi

if [[ -d "${icu_prefix}/include/unicode" ]]; then
  echo "Using QNX-built ICU prefix: ${icu_prefix}"
  extra_c_flags="-I${icu_prefix}/include -DU_SHOW_INTERNAL_API=1 -DUCONFIG_NO_FORMATTING=0 -DU_DISABLE_RENAMING=1 ${extra_c_flags}"
  extra_cxx_flags="-I${icu_prefix}/include -DU_SHOW_INTERNAL_API=1 -DUCONFIG_NO_FORMATTING=0 -DU_DISABLE_RENAMING=1 ${extra_cxx_flags}"
else
  echo "Missing QNX-built ICU prefix; WPE configure will likely fail ICU discovery: ${icu_prefix}" >&2
fi

if [[ -d "${wpe_deps_prefix}" ]]; then
  echo "Using WPE dependency prefix: ${wpe_deps_prefix}"
  extra_c_flags="-I${wpe_deps_prefix}/include ${extra_c_flags}"
  extra_cxx_flags="-I${wpe_deps_prefix}/include ${extra_cxx_flags}"
else
  echo "Missing WPE dependency prefix; configure may stop at Cairo or the next target library: ${wpe_deps_prefix}" >&2
fi

if [[ -f "${webkit_source}/bb10-gcc9-shim/span" ]]; then
  echo "Using GCC9 std::span shim: ${webkit_source}/bb10-gcc9-shim"
  extra_cxx_flags="-isystem ${webkit_source}/bb10-gcc9-shim ${extra_cxx_flags}"
fi

rm -rf "${build_dir}"
mkdir -p "${build_dir}"

cmake_log="${build_dir}/cmake-configure.log"
qnx_exe_linker_flags="-L${wpe_deps_prefix}/lib -L${icu_prefix}/lib -Wl,-rpath-link,${wpe_deps_prefix}/lib -Wl,-rpath-link,${icu_prefix}/lib -Wl,-rpath-link,${QNX_TARGET}/usr/lib -lsocket"
qnx_standard_libraries="-lintl -lgmodule-2.0 -lffi -lpcre2-8 -lsocket"
common_cmake_args=(
  -G "${generator}"
  -DPORT=WPE
  -DCMAKE_BUILD_TYPE=Release
  -DCMAKE_TOOLCHAIN_FILE="${toolchain_file}"
  -DENABLE_JIT=OFF
  -DENABLE_FTL_JIT=OFF
  -DENABLE_C_LOOP=ON
  -DENABLE_WEBASSEMBLY=OFF
  -DUSE_SYSTEM_MALLOC=ON
  -DENABLE_API_TESTS=OFF
  -DENABLE_LAYOUT_TESTS=OFF
  -DENABLE_MINIBROWSER=OFF
  -DENABLE_DOCUMENTATION=OFF
  -DENABLE_INTROSPECTION=OFF
  -DENABLE_ACCESSIBILITY=OFF
  -DENABLE_WEBDRIVER=OFF
  -DENABLE_PDFJS=OFF
  -DENABLE_JOURNALD_LOG=OFF
  -DENABLE_NOTIFICATIONS=OFF
  -DENABLE_SERVICE_WORKER=OFF
  -DENABLE_SPEECH_SYNTHESIS=OFF
  -DENABLE_XSLT=OFF
  -DENABLE_WEB_RTC=OFF
  -DENABLE_MEDIA_STREAM=OFF
  -DENABLE_MEDIA_RECORDER=OFF
  -DENABLE_VIDEO=OFF
  -DENABLE_WEB_AUDIO=OFF
  -DENABLE_ENCRYPTED_MEDIA=OFF
  -DENABLE_WEBGL=OFF
  -DENABLE_WEBGPU=OFF
  -DUSE_AVIF=OFF
  -DUSE_GBM=OFF
  -DUSE_JPEGXL=OFF
  -DUSE_LCMS=OFF
  -DUSE_OPENJPEG=OFF
  -DUSE_WOFF2=OFF
  -DUSE_SOUP2="${use_soup2}"
  -DUSE_LIBHYPHEN=OFF
  -DUSE_LIBSECRET=OFF
  -DUSE_GSTREAMER_GL=OFF
  -DICU_INCLUDE_DIR:PATH="${icu_prefix}/include"
  -DICU_UC_LIBRARY_RELEASE:FILEPATH="${icu_prefix}/lib/libicuuc.so"
  -DICU_I18N_LIBRARY_RELEASE:FILEPATH="${icu_prefix}/lib/libicui18n.so"
  -DICU_DATA_LIBRARY_RELEASE:FILEPATH="${icu_prefix}/lib/libicudata.so"
  -DFontconfig_INCLUDE_DIR:PATH="${wpe_deps_prefix}/include"
  -DFontconfig_LIBRARY:FILEPATH="${wpe_deps_prefix}/lib/libfontconfig.so"
  -DFREETYPE_INCLUDE_DIR_ft2build:PATH="${wpe_deps_prefix}/include/freetype2"
  -DFREETYPE_INCLUDE_DIR_freetype2:PATH="${wpe_deps_prefix}/include/freetype2"
  -DFREETYPE_LIBRARY_RELEASE:FILEPATH="${wpe_deps_prefix}/lib/libfreetype.so"
  -DHarfBuzz_INCLUDE_DIR:PATH="${wpe_deps_prefix}/include/harfbuzz"
  -DHarfBuzz_LIBRARY:FILEPATH="${wpe_deps_prefix}/lib/libharfbuzz.so"
  -DHarfBuzz_ICU_INCLUDE_DIR:PATH="${wpe_deps_prefix}/include/harfbuzz"
  -DHarfBuzz_ICU_LIBRARY:FILEPATH="${wpe_deps_prefix}/lib/libharfbuzz-icu.so"
  -DJPEG_INCLUDE_DIR:PATH="${wpe_deps_prefix}/include"
  -DJPEG_LIBRARY_RELEASE:FILEPATH="${wpe_deps_prefix}/lib/libjpeg.so"
  -DLIBEPOXY_INCLUDE_DIRS:PATH="${wpe_deps_prefix}/include"
  -DLIBEPOXY_LIBRARIES:FILEPATH="${wpe_deps_prefix}/lib/libepoxy.so"
  -DLibGcrypt_INCLUDE_DIR:PATH="${wpe_deps_prefix}/include"
  -DLibGcrypt_LIBRARY:FILEPATH="${wpe_deps_prefix}/lib/libgcrypt.so"
  -DLibGcrypt_GpgError_INCLUDE_DIR:PATH="${wpe_deps_prefix}/include"
  -DLibGcrypt_GpgError_LIBRARY:FILEPATH="${wpe_deps_prefix}/lib/libgpg-error.so"
  -DLIBXML2_INCLUDE_DIR:PATH="${wpe_deps_prefix}/include/libxml2"
  -DLIBXML2_LIBRARY:FILEPATH="${wpe_deps_prefix}/lib/libxml2.so"
  -DZLIB_INCLUDE_DIR:PATH="${wpe_deps_prefix}/include"
  -DZLIB_LIBRARY_RELEASE:FILEPATH="${wpe_deps_prefix}/lib/libz.so"
  -DPNG_PNG_INCLUDE_DIR:PATH="${wpe_deps_prefix}/include"
  -DPNG_LIBRARY_RELEASE:FILEPATH="${wpe_deps_prefix}/lib/libpng16.so"
  -DSQLite3_INCLUDE_DIR:PATH="${wpe_deps_prefix}/include"
  -DSQLite3_LIBRARY:FILEPATH="${wpe_deps_prefix}/lib/libsqlite3.so"
  -DWebP_INCLUDE_DIR:PATH="${wpe_deps_prefix}/include"
  -DWebP_LIBRARY:FILEPATH="${wpe_deps_prefix}/lib/libwebp.so"
  -DWebP_DEMUX_LIBRARY:FILEPATH="${wpe_deps_prefix}/lib/libwebpdemux.so"
  -DWPE_INCLUDE_DIR:PATH="${wpe_deps_prefix}/include/wpe-1.0"
  -DWPE_LIBRARY:FILEPATH="${wpe_deps_prefix}/lib/libwpe-1.0.so"
  -DCMAKE_PREFIX_PATH:STRING="${wpe_deps_prefix};${icu_prefix}"
  -DCMAKE_EXE_LINKER_FLAGS:STRING="${qnx_exe_linker_flags}"
  -DCMAKE_C_STANDARD_LIBRARIES:STRING="${qnx_standard_libraries}"
  -DCMAKE_CXX_STANDARD_LIBRARIES:STRING="${qnx_standard_libraries}"
  "-DCMAKE_C_FLAGS=${extra_c_flags}"
  "-DCMAKE_CXX_FLAGS=${extra_cxx_flags}"
)

echo "Configuring WPE WebKit minimal probe for QNX ARM32..."
echo "WebKit source: ${webkit_source}"
echo "Build directory: ${build_dir}"
echo "CMake generator: ${generator}"
arm-blackberry-qnx8eabi-g++ --version | head -n 1
cmake --version | head -n 1
pkg-config --version || true
echo "PKG_CONFIG_LIBDIR=${PKG_CONFIG_LIBDIR}"

set +e
cmake -S "${webkit_source}" -B "${build_dir}" "${common_cmake_args[@]}" 2>&1 | tee "${cmake_log}"
cmake_rc=${PIPESTATUS[0]}
set -e

if [[ "${cmake_rc}" -ne 0 ]]; then
  echo "WPE configure failed. Log: ${cmake_log}" >&2
  echo "First error-like lines:" >&2
  grep -n -E '(CMake Error|Could NOT find|Package .+ not found|FATAL_ERROR|is required|needed for|No package)' "${cmake_log}" | head -n 120 >&2 || true
  exit "${cmake_rc}"
fi

echo "WPE configure probe OK: ${build_dir}"
