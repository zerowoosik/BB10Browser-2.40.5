#!/usr/bin/env bash
# Rebuild pixman and libjpeg-turbo WITH ARM NEON for QNX (b71).
#
# Both recipes had all SIMD explicitly disabled (pixman --disable-arm-neon,
# jpeg WITH_SIMD=OFF) - conservative cross-build choices. Measured result on
# device: zero neon code in either lib, so every pixel naver paints went
# through plain C on two Krait cores (raster 2-4x slower than needed) and
# every feed JPEG decoded without SIMD (2-6x slower). The Krait 300 has full
# VFPv3+NEON; BB10 userspace is softfp.
#
# pixman's old failure was "cc1: error: iWMMXt and NEON are incompatible"
# during configure's NEON probe - fixed by forcing -march/-mfpu/-mfloat-abi
# explicitly and keeping iwmmxt disabled.
set -euo pipefail

toolchain_root="${BB10_GCC9_ROOT:-/work/tgxbb10-gcc9/root/qnx800}"
deps_root="${WPE_DEPS_ROOT:-/workspace/.bb10-build/wpe-deps}"
prefix="${WPE_DEPS_PREFIX:-${deps_root}/qnx-arm}"
jobs="${WPE_DEPS_JOBS:-4}"
toolchain_file="/workspace/tools/jsc/qnx-gcc9-toolchain.cmake"

export QNX_HOST="${toolchain_root}/x86_64-linux"
export QNX_TARGET="${toolchain_root}/arm-blackberry-qnx8eabi"
export QNX_CONFIGURATION="/work/tgxbb10-gcc9/bbndk"
export QNX_PREBUILT="${QNX_HOST}/arm-blackberry-qnx8eabi"
export QNX_PREBUILT_GCCLIB="${QNX_HOST}/arm-blackberry-qnx8eabi/lib64/gcc/arm-blackberry-qnx8eabi/9.3.0"
export QNX_INC="${toolchain_root}/include"
export LD_LIBRARY_PATH="${QNX_HOST}/arm-blackberry-qnx8eabi/lib64:${LD_LIBRARY_PATH:-}"
export PATH="${toolchain_root}/bin:${PATH}"

NEON_FLAGS="-O2 -fPIC -march=armv7-a -mfpu=neon -mfloat-abi=softfp"

# --- pixman 0.42.2 with NEON ------------------------------------------------
pixman_src="${deps_root}/src/pixman-0.42.2"
pixman_build="${deps_root}/build/pixman-0.42.2-qnx-arm-neon"

[[ -d "${pixman_src}" ]] || { echo "missing pixman src" >&2; exit 21; }

# pixman's runtime CPU detection has branches for Windows/iOS/Android/Linux
# and even 3DS/Vita homebrew - but not QNX, which falls through to "no
# features" and leaves every NEON fast path dormant (b71 shipped NEON code
# that never executed; measured: zero perceived change). This library only
# ever runs on BB10 Krait hardware and is compiled -mfpu=neon, so hardcode
# the truth.
if ! grep -q BB10BROWSER_QNX_NEON_DETECT_V1 "${pixman_src}/pixman/pixman-arm.c"; then
  python3 - "${pixman_src}/pixman/pixman-arm.c" <<'PY'
import sys
path = sys.argv[1]
text = open(path, encoding='utf-8').read()
anchor = "#elif defined (_3DS) /* 3DS homebrew (devkitARM) */"
if anchor not in text:
    raise SystemExit("3DS anchor not found in pixman-arm.c")
branch = """#elif defined (__QNXNTO__) /* BB10BROWSER_QNX_NEON_DETECT_V1 */
/* BB10 (Krait/MSM8960): ARMv7 + NEON always present, and this build is
 * compiled with -mfpu=neon anyway - if the binary runs at all, NEON works. */

static arm_cpu_features_t
detect_cpu_features (void)
{
    return ARM_V6 | ARM_V7 | ARM_NEON;
}

"""
open(path, 'w', encoding='utf-8').write(text.replace(anchor, branch + anchor, 1))
print("pixman QNX NEON detection installed")
PY
fi

echo "Building pixman with NEON..."
rm -rf "${pixman_build}"
mkdir -p "${pixman_build}"
(
  cd "${pixman_build}"
  CC="${toolchain_root}/bin/arm-blackberry-qnx8eabi-gcc" \
  CFLAGS="${NEON_FLAGS}" \
  "${pixman_src}/configure" \
    --host=arm-blackberry-qnx8eabi \
    --prefix="${prefix}" \
    --enable-shared \
    --disable-static \
    --disable-gtk \
    --disable-libpng \
    --disable-openmp \
    --disable-arm-simd \
    --enable-arm-neon \
    --disable-arm-iwmmxt \
    --disable-arm-a64-neon
  make -j "${jobs}"
  make install
)

pixman_lib="$(ls "${prefix}"/lib/libpixman-1.so.* | grep -v '\.la$' | sort | tail -1)"
neon_count="$(grep -ac neon "${pixman_lib}" || true)"
echo "pixman installed: ${pixman_lib} neon_strings=${neon_count}"
[[ "${neon_count}" -gt 0 ]] || { echo "FATAL: pixman still has no NEON" >&2; exit 22; }

# --- libjpeg-turbo 2.1.5.1 with SIMD ----------------------------------------
jpeg_src="${deps_root}/src/libjpeg-turbo-2.1.5.1"
jpeg_build="${deps_root}/build/libjpeg-turbo-2.1.5.1-qnx-arm-neon"

[[ -d "${jpeg_src}" ]] || { echo "missing jpeg src" >&2; exit 23; }

echo "Building libjpeg-turbo with SIMD..."
rm -rf "${jpeg_build}"
cmake -S "${jpeg_src}" -B "${jpeg_build}" -G Ninja \
  -DCMAKE_TOOLCHAIN_FILE="${toolchain_file}" \
  -DCMAKE_BUILD_TYPE=Release \
  -DCMAKE_INSTALL_PREFIX="${prefix}" \
  -DENABLE_SHARED=ON \
  -DENABLE_STATIC=OFF \
  -DWITH_JPEG8=ON \
  -DWITH_SIMD=ON \
  -DWITH_TURBOJPEG=OFF \
  -DWITH_JAVA=OFF \
  -DCMAKE_C_FLAGS="${NEON_FLAGS}" \
  -DCMAKE_ASM_FLAGS="${NEON_FLAGS}" \
  -DCMAKE_EXE_LINKER_FLAGS="-lsocket"
cmake --build "${jpeg_build}" --parallel "${jobs}"
cmake --install "${jpeg_build}"

jpeg_lib="$(ls "${prefix}"/lib/libjpeg.so.8* | sort | tail -1)"
jpeg_neon="$(grep -ac -i -e neon -e simd "${jpeg_lib}" || true)"
echo "jpeg installed: ${jpeg_lib} simd_strings=${jpeg_neon}"
[[ "${jpeg_neon}" -gt 0 ]] || { echo "FATAL: libjpeg still has no SIMD" >&2; exit 24; }

echo "NEON_DEPS_REBUILD_OK"
