#!/usr/bin/env bash
set -euo pipefail

toolchain_root="${BB10_GCC9_ROOT:-/work/tgxbb10-gcc9/root/qnx800}"
webkit_source="${WEBKIT_SOURCE:-/workspace/.bb10-build/webkit/WebKit}"
build_dir="${JSC_BUILD_DIR:-/workspace/.bb10-build/jsc-gcc9/configure-probe}"
toolchain_file="/workspace/tools/jsc/qnx-gcc9-toolchain.cmake"
generator="${JSC_CMAKE_GENERATOR:-}"
extra_c_flags="${JSC_EXTRA_C_FLAGS:--Wno-ignored-attributes}"
extra_cxx_flags="${JSC_EXTRA_CXX_FLAGS:--Wno-ignored-attributes}"
icu_prefix="${JSC_ICU_PREFIX:-}"
default_icu_prefix="/workspace/.bb10-build/icu/qnx-arm-icu-66_1"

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

if [[ ! -f "${webkit_source}/CMakeLists.txt" ]]; then
  echo "WebKit source root is missing CMakeLists.txt: ${webkit_source}" >&2
  exit 30
fi

if [[ ! -d "${webkit_source}/Source/JavaScriptCore" ]]; then
  echo "WebKit source root is missing Source/JavaScriptCore: ${webkit_source}" >&2
  exit 31
fi

patch_only="${JSC_PATCH_ONLY:-0}"

platform_registers="${webkit_source}/Source/WTF/wtf/PlatformRegisters.h"
if [[ -f "${platform_registers}" ]]; then
  if grep -q '#include <sys/ucontext.h>' "${platform_registers}" && ! grep -q '#include <ucontext.h>' "${platform_registers}"; then
    qnx_has_ucontext=0
    for include_root in "${QNX_INC}" "${QNX_TARGET}/usr/include" "${QNX_TARGET}/include"; do
      if [[ -f "${include_root}/ucontext.h" && ! -f "${include_root}/sys/ucontext.h" ]]; then
        qnx_has_ucontext=1
      fi
    done
    if [[ "${qnx_has_ucontext}" -eq 1 ]]; then
      echo "Patching PlatformRegisters.h to include <ucontext.h> on QNX."
      sed -i.bak 's|#include <sys/ucontext.h>|#if defined(__QNXNTO__)\n#include <ucontext.h>\n#else\n#include <sys/ucontext.h>\n#endif|' "${platform_registers}"
    fi
  fi
fi

math_extras="${webkit_source}/Source/WTF/wtf/MathExtras.h"
if [[ -f "${math_extras}" ]]; then
  if grep -q 'double fmodValue = fmod(trunc(d), maxPlusOne<unsigned long long>);' "${math_extras}"; then
    echo "Patching MathExtras.h fmod() argument type for QNX GCC/libstdc++."
    sed -i.bak 's|double fmodValue = fmod(trunc(d), maxPlusOne<unsigned long long>);|double fmodValue = fmod(trunc(d), static_cast<double>(maxPlusOne<unsigned long long>));|' "${math_extras}"
  fi
fi

math_common="${webkit_source}/Source/JavaScriptCore/runtime/MathCommon.h"
if [[ -f "${math_common}" ]]; then
  if grep -q 'double reciprocal = std::ldexp(1, -exponent);' "${math_common}"; then
    echo "Patching MathCommon.h ldexp() argument type for QNX GCC/libstdc++."
    sed -i.bak 's|double reciprocal = std::ldexp(1, -exponent);|double reciprocal = std::ldexp(1.0, -exponent);|' "${math_common}"
  fi
fi

for temporal_source in "${webkit_source}"/Source/JavaScriptCore/runtime/Temporal*.cpp; do
  if [[ -f "${temporal_source}" ]]; then
    if grep -Eq 'std::fmod\([^,]+, [0-9]+\)' "${temporal_source}"; then
      echo "Patching $(basename "${temporal_source}") fmod() integer literal argument types for QNX GCC/libstdc++."
      perl -0pi.bak -e 's/std::fmod\(([^,\n]+), ([0-9]+)\)/std::fmod($1, $2.0)/g' "${temporal_source}"
    fi
  fi
done

block_directory="${webkit_source}/Source/JavaScriptCore/heap/BlockDirectory.cpp"
if [[ -f "${block_directory}" ]]; then
  if grep -q 'decltype(mincore)' "${block_directory}" && ! grep -q 'BB10Browser JSC gate skips mincore' "${block_directory}"; then
    echo "Patching BlockDirectory.cpp to skip missing mincore() on QNX."
    perl -0pi.bak -e 's|    // FIXME: We should figure out a solution for Windows\.\n#if OS\(UNIX\)|    // FIXME: We should figure out a solution for Windows.\n#if defined(__QNXNTO__)\n    UNUSED_PARAM(stats);\n    // BB10Browser JSC gate skips mincore() page-residency stats because QNX does not expose mincore().\n#elif OS(UNIX)|s' "${block_directory}"
  fi
  if grep -q 'decltype(mincore)' "${block_directory}" && ! grep -q 'BB10Browser JSC gate skips mincore' "${block_directory}"; then
    echo "Patching BlockDirectory.cpp (2.42 layout) to skip missing mincore() on QNX."
    perl -0pi.bak -e 's|    // FIXME: We should figure out a solution for Windows and PlayStation\.\n#if OS\(UNIX\) && !PLATFORM\(PLAYSTATION\)|    // FIXME: We should figure out a solution for Windows and PlayStation.\n#if defined(__QNXNTO__)\n    UNUSED_PARAM(stats);\n    // BB10Browser JSC gate skips mincore() page-residency stats because QNX does not expose mincore().\n#elif OS(UNIX) \&\& !PLATFORM(PLAYSTATION)|s' "${block_directory}"
  fi
fi

marked_space="${webkit_source}/Source/JavaScriptCore/heap/MarkedSpace.cpp"
if [[ -f "${marked_space}" ]]; then
  if grep -q 'pow(Options::sizeClassProgression(), i);' "${marked_space}"; then
    echo "Patching MarkedSpace.cpp pow() argument types for QNX GCC/libstdc++."
    sed -i.bak 's|pow(Options::sizeClassProgression(), i);|pow(static_cast<double>(Options::sizeClassProgression()), static_cast<double>(i));|' "${marked_space}"
  fi
fi

intl_number_format_inlines="${webkit_source}/Source/JavaScriptCore/runtime/IntlNumberFormatInlines.h"
if [[ -f "${intl_number_format_inlines}" ]]; then
  if grep -q 'ufieldpositer_next' "${intl_number_format_inlines}" && ! grep -q '#include <unicode/ufieldpositer.h>' "${intl_number_format_inlines}"; then
    echo "Patching IntlNumberFormatInlines.h to include ICU UFieldPositionIterator declarations."
    sed -i.bak 's|#include "JSGlobalObjectFunctions.h"|#include "JSGlobalObjectFunctions.h"\n\n#include <unicode/ufieldpositer.h>|' "${intl_number_format_inlines}"
  fi
fi

intl_date_time_format="${webkit_source}/Source/JavaScriptCore/runtime/IntlDateTimeFormat.cpp"
if [[ -f "${intl_date_time_format}" ]]; then
  intl_datetime_icu_block='#if !defined(U_SHOW_INTERNAL_API)
#define BB10BROWSER_RESTORE_U_SHOW_INTERNAL_API 1
#define U_SHOW_INTERNAL_API 1
#endif
#include <unicode/utypes.h>
#if defined(U_HIDE_INTERNAL_API)
#undef U_HIDE_INTERNAL_API
#endif
// BB10Browser JSC gate exposes ICU date field declarations used by Intl.DateTimeFormat.
#include <unicode/udat.h>
#include <unicode/udatpg.h>
#include <unicode/ufieldpositer.h>
#if defined(BB10BROWSER_RESTORE_U_SHOW_INTERNAL_API)
#undef U_SHOW_INTERNAL_API
#undef BB10BROWSER_RESTORE_U_SHOW_INTERNAL_API
#endif'
  if grep -q 'UDAT_PATTERN' "${intl_date_time_format}" && ! grep -q 'BB10Browser JSC gate exposes ICU date field declarations' "${intl_date_time_format}"; then
    echo "Patching IntlDateTimeFormat.cpp to expose ICU date field declarations."
    ICU_BLOCK="${intl_datetime_icu_block}" perl -0pi.bak -e 's|#include "config\.h"\n#include "IntlDateTimeFormat\.h"|#include "config.h"\n\n$ENV{ICU_BLOCK}\n\n#include "IntlDateTimeFormat.h"|s' "${intl_date_time_format}"
  elif grep -q 'BB10Browser JSC gate exposes ICU date field declarations' "${intl_date_time_format}" && ! grep -q 'U_SHOW_INTERNAL_API' "${intl_date_time_format}"; then
    echo "Updating IntlDateTimeFormat.cpp ICU date declaration patch to define U_SHOW_INTERNAL_API first."
    ICU_BLOCK="${intl_datetime_icu_block}" perl -0pi.bak -e 's|#if defined\(U_HIDE_INTERNAL_API\)\n#define BB10BROWSER_RESTORE_U_HIDE_INTERNAL_API 1\n#undef U_HIDE_INTERNAL_API\n#endif\n// BB10Browser JSC gate exposes ICU date field declarations used by Intl\.DateTimeFormat\.\n#include <unicode/udat\.h>\n#include <unicode/udatpg\.h>\n#include <unicode/ufieldpositer\.h>\n#if defined\(BB10BROWSER_RESTORE_U_HIDE_INTERNAL_API\)\n#define U_HIDE_INTERNAL_API 1\n#undef BB10BROWSER_RESTORE_U_HIDE_INTERNAL_API\n#endif|$ENV{ICU_BLOCK}|s' "${intl_date_time_format}"
  fi
fi

fast_malloc="${webkit_source}/Source/WTF/wtf/FastMalloc.cpp"
if [[ -f "${fast_malloc}" ]]; then
  if grep -q '#include <sys/resource.h>' "${fast_malloc}" && ! grep -q '#include <sys/time.h>' "${fast_malloc}"; then
    echo "Patching FastMalloc.cpp to include <sys/time.h> before <sys/resource.h> on QNX."
    sed -i.bak 's|#include <sys/resource.h>|#if defined(__QNXNTO__)\n#include <sys/time.h>\n#endif\n#include <sys/resource.h>|' "${fast_malloc}"
  fi
fi

stack_bounds="${webkit_source}/Source/WTF/wtf/StackBounds.cpp"
if [[ -f "${stack_bounds}" ]]; then
  if grep -q 'pthread_getattr_np(thread, &sattr);' "${stack_bounds}" &&
      ! grep -q 'QNX has no pthread_getattr_np' "${stack_bounds}" &&
      ! grep -q 'BB10BROWSER_QNX_REAL_STACK_BOUNDS_V1' "${stack_bounds}"; then
    echo "Patching StackBounds.cpp for QNX pthread stack bounds probe."
    perl -0pi.bak -e 's|StackBounds StackBounds::newThreadStackBounds\(PlatformThreadHandle thread\)\n\{\n    void\* bound = nullptr;|StackBounds StackBounds::newThreadStackBounds(PlatformThreadHandle thread)\n{\n#if defined(__QNXNTO__)\n    UNUSED_PARAM(thread);\n    // QNX has no pthread_getattr_np(). This is a JSC gate approximation;\n    // replace with exact QNX stack bounds before relying on runtime limits.\n    void* stackPointer = __builtin_frame_address(0);\n    void* origin = static_cast<char*>(stackPointer) + 1 * MB;\n    void* bound = static_cast<char*>(stackPointer) - 1 * MB;\n    return StackBounds { origin, bound };\n#else\n    void* bound = nullptr;|s' "${stack_bounds}"
    perl -0pi -e 's|    return StackBounds \{ origin, bound \};\n\}\n\n#endif // OS\(OPENBSD\)|    return StackBounds { origin, bound };\n#endif\n}\n\n#endif // OS(OPENBSD)|s' "${stack_bounds}"
  fi
fi

utf8_conversion="${webkit_source}/Source/WTF/wtf/unicode/UTF8Conversion.cpp"
if [[ -f "${utf8_conversion}" ]]; then
  if grep -q '#include <wtf/unicode/UTF8Conversion.h>' "${utf8_conversion}" && ! grep -q '#include <unicode/utf8.h>' "${utf8_conversion}"; then
    echo "Patching UTF8Conversion.cpp to include ICU utf8 macros explicitly."
    sed -i.bak 's|#include <wtf/unicode/UTF8Conversion.h>|#include <wtf/unicode/UTF8Conversion.h>\n\n#include <unicode/utf8.h>|' "${utf8_conversion}"
  fi
  if grep -q '#include <unicode/utf8.h>' "${utf8_conversion}" && ! grep -q 'BB10Browser JSC gate fallback for U8_NEXT_OR_FFFD' "${utf8_conversion}"; then
    echo "Patching UTF8Conversion.cpp with U8_NEXT_OR_FFFD fallback."
    sed -i.bak 's|#include <unicode/utf8.h>|#include <unicode/utf8.h>\n\n#ifndef U8_NEXT_OR_FFFD\n// BB10Browser JSC gate fallback for U8_NEXT_OR_FFFD when QNX exposes older ICU macros.\n#define U8_NEXT_OR_FFFD(s, i, length, c) do { \\\n    U8_NEXT(s, i, length, c); \\\n    if ((c) < 0) \\\n        (c) = 0xfffd; \\\n} while (false)\n#endif|' "${utf8_conversion}"
  fi
fi

threading_posix="${webkit_source}/Source/WTF/wtf/posix/ThreadingPOSIX.cpp"
if [[ -f "${threading_posix}" ]]; then
  if grep -q 'action.sa_flags = SA_RESTART | SA_SIGINFO;' "${threading_posix}" && ! grep -q '#if defined(SA_RESTART)' "${threading_posix}"; then
    echo "Patching ThreadingPOSIX.cpp to tolerate missing SA_RESTART."
    sed -i.bak 's@        action.sa_flags = SA_RESTART | SA_SIGINFO;@#if defined(SA_RESTART)\n        action.sa_flags = SA_RESTART | SA_SIGINFO;\n#else\n        action.sa_flags = SA_SIGINFO;\n#endif@' "${threading_posix}"
  fi
fi

cpu_time_posix="${webkit_source}/Source/WTF/wtf/posix/CPUTimePOSIX.cpp"
if [[ -f "${cpu_time_posix}" ]]; then
  if grep -q '#include <sys/resource.h>' "${cpu_time_posix}" && ! grep -q '__QNXNTO__' "${cpu_time_posix}"; then
    echo "Patching CPUTimePOSIX.cpp to include <sys/time.h> before <sys/resource.h> on QNX."
    perl -0pi.bak -e 's|#include <sys/resource.h>\n#include <sys/time.h>|#if defined(__QNXNTO__)\n#include <sys/time.h>\n#endif\n#include <sys/resource.h>\n#if !defined(__QNXNTO__)\n#include <sys/time.h>\n#endif|s' "${cpu_time_posix}"
  fi
fi

real_time_threads="${webkit_source}/Source/WTF/wtf/linux/RealTimeThreads.cpp"
if [[ -f "${real_time_threads}" ]]; then
  if ! grep -q 'BB10Browser QNX no-op RealTimeThreads v2' "${real_time_threads}"; then
    echo "Patching RealTimeThreads.cpp to no-op Linux realtime scheduling on QNX."
    python3 - "${real_time_threads}" <<'PY'
from pathlib import Path
import sys

path = Path(sys.argv[1])
path.write_text(r'''/*
 * Copyright (C) 2021 Igalia S.L.
 *
 * Redistribution and use in source and binary forms, with or without
 * modification, are permitted provided that the following conditions
 * are met:
 * 1. Redistributions of source code must retain the above copyright
 *    notice, this list of conditions and the following disclaimer.
 * 2. Redistributions in binary form must reproduce the above copyright
 *    notice, this list of conditions and the following disclaimer in the
 *    documentation and/or other materials provided with the distribution.
 *
 * THIS SOFTWARE IS PROVIDED BY APPLE INC. ``AS IS'' AND ANY
 * EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE
 * IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR
 * PURPOSE ARE DISCLAIMED.  IN NO EVENT SHALL APPLE INC. OR
 * CONTRIBUTORS BE LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL,
 * EXEMPLARY, OR CONSEQUENTIAL DAMAGES (INCLUDING, BUT NOT LIMITED TO,
 * PROCUREMENT OF SUBSTITUTE GOODS OR SERVICES; LOSS OF USE, DATA, OR
 * PROFITS; OR BUSINESS INTERRUPTION) HOWEVER CAUSED AND ON ANY THEORY
 * OF LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY, OR TORT
 * (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE
 * OF THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.
 */

#include "config.h"
#include <wtf/linux/RealTimeThreads.h>

#include <cstdint>
#include <mutex>
#include <wtf/Assertions.h>
#include <wtf/NeverDestroyed.h>
#include <wtf/Threading.h>

namespace WTF {

RealTimeThreads& RealTimeThreads::singleton()
{
    static LazyNeverDestroyed<RealTimeThreads> realTimeThreads;
    static std::once_flag onceFlag;
    std::call_once(onceFlag, [&] {
        realTimeThreads.construct();
    });
    return realTimeThreads;
}

RealTimeThreads::RealTimeThreads()
    : m_threadGroup(ThreadGroup::create())
#if USE(GLIB)
    , m_discardRealTimeKitProxyTimer(RunLoop::main(), this, &RealTimeThreads::discardRealTimeKitProxyTimerFired)
#endif
{
}

void RealTimeThreads::registerThread(Thread& thread)
{
    UNUSED_PARAM(thread);
}

void RealTimeThreads::setEnabled(bool enabled)
{
    m_enabled = enabled;
}

void RealTimeThreads::promoteThreadToRealTime(const Thread& thread)
{
    UNUSED_PARAM(thread);
}

void RealTimeThreads::demoteThreadFromRealTime(const Thread& thread)
{
    UNUSED_PARAM(thread);
}

void RealTimeThreads::demoteAllThreadsFromRealTime()
{
}

#if USE(GLIB)
void RealTimeThreads::realTimeKitMakeThreadRealTime(uint64_t processID, uint64_t threadID, uint32_t priority)
{
    UNUSED_PARAM(processID);
    UNUSED_PARAM(threadID);
    UNUSED_PARAM(priority);
}

void RealTimeThreads::scheduleDiscardRealTimeKitProxy()
{
}

void RealTimeThreads::discardRealTimeKitProxyTimerFired()
{
}
#endif

} // namespace WTF

// BB10Browser QNX no-op RealTimeThreads v2: QNX has no Linux RealtimeKit/thread-id path.
''')
PY
  fi
fi

memory_pressure_unix="${webkit_source}/Source/WTF/wtf/unix/MemoryPressureHandlerUnix.cpp"
if [[ -f "${memory_pressure_unix}" ]]; then
  if ! grep -q 'BB10Browser QNX MemoryPressureHandler v2' "${memory_pressure_unix}"; then
    echo "Patching MemoryPressureHandlerUnix.cpp to QNX periodic memory pressure backend."
    python3 - "${memory_pressure_unix}" <<'PY'
from pathlib import Path
import sys

path = Path(sys.argv[1])
path.write_text(r'''/*
 * Copyright (C) 2011, 2012 Apple Inc. All Rights Reserved.
 * Copyright (C) 2014 Raspberry Pi Foundation. All Rights Reserved.
 * Copyright (C) 2018 Igalia S.L.
 *
 * Redistribution and use in source and binary forms, with or without
 * modification, are permitted provided that the following conditions
 * are met:
 * 1. Redistributions of source code must retain the above copyright
 *    notice, this list of conditions and the following disclaimer.
 * 2. Redistributions in binary form must reproduce the above copyright
 *    notice, this list of conditions and the following disclaimer in the
 *    documentation and/or other materials provided with the distribution.
 *
 * THIS SOFTWARE IS PROVIDED BY APPLE INC. ``AS IS'' AND ANY
 * EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE
 * IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR
 * PURPOSE ARE DISCLAIMED.  IN NO EVENT SHALL APPLE INC. OR
 * CONTRIBUTORS BE LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL,
 * EXEMPLARY, OR CONSEQUENTIAL DAMAGES (INCLUDING, BUT NOT LIMITED TO,
 * PROCUREMENT OF SUBSTITUTE GOODS OR SERVICES; LOSS OF USE, DATA, OR
 * PROFITS; OR BUSINESS INTERRUPTION) HOWEVER CAUSED AND ON ANY THEORY
 * OF LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY, OR TORT
 * (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE
 * OF THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.
 */

#include "config.h"
#include <wtf/MemoryPressureHandler.h>

#include <optional>
#include <sys/stat.h>
#include <wtf/Assertions.h>
#include <wtf/FastMalloc.h>
#include <wtf/MemoryFootprint.h>

namespace WTF {

static size_t qnxFreeMemory()
{
    struct stat st;
    if (stat("/proc", &st) != 0 || st.st_size <= 0)
        return 0;
    return static_cast<size_t>(st.st_size);
}

void MemoryPressureHandler::install()
{
    if (m_installed)
        return;
    m_installed = true;
    setShouldUsePeriodicMemoryMonitor(true);
}

void MemoryPressureHandler::uninstall()
{
    if (!m_installed)
        return;
    setShouldUsePeriodicMemoryMonitor(false);
    m_installed = false;
}

void MemoryPressureHandler::holdOff(Seconds seconds)
{
    UNUSED_PARAM(seconds);
}

void MemoryPressureHandler::respondToMemoryPressure(Critical critical, Synchronous synchronous)
{
    releaseMemory(critical, synchronous);
}

void MemoryPressureHandler::platformReleaseMemory(Critical critical)
{
    UNUSED_PARAM(critical);
    releaseFastMallocFreeMemory();
    releaseFastMallocFreeMemoryForThisThread();
}

std::optional<MemoryPressureHandler::ReliefLogger::MemoryUsage> MemoryPressureHandler::ReliefLogger::platformMemoryUsage()
{
    size_t resident = memoryFootprint();
    size_t freeMemory = qnxFreeMemory();
    size_t physical = freeMemory ? resident + freeMemory : resident;
    return MemoryUsage { resident, physical };
}

} // namespace WTF

// BB10Browser QNX MemoryPressureHandler v2: periodic footprint monitor plus QNX /proc memory sampling.
''')
PY
  fi
fi

options_jsc_only="${webkit_source}/Source/cmake/OptionsJSCOnly.cmake"
if [[ ! -d "${webkit_source}/Source/ThirdParty/capstone" && -f "${options_jsc_only}" ]]; then
  if grep -q 'SET_AND_EXPOSE_TO_BUILD(USE_CAPSTONE TRUE)' "${options_jsc_only}"; then
    echo "Patching JSCOnly USE_CAPSTONE to FALSE because ThirdParty/capstone is absent."
    sed -i.bak 's/SET_AND_EXPOSE_TO_BUILD(USE_CAPSTONE TRUE)/SET_AND_EXPOSE_TO_BUILD(USE_CAPSTONE FALSE)/' "${options_jsc_only}"
  fi
fi

if [[ "${patch_only}" == "1" ]]; then
  echo "JSC source patch probe OK: ${webkit_source}"
  exit 0
fi

if ! command -v cmake >/dev/null 2>&1; then
  echo "cmake is not installed in the GCC9 container; cannot configure JSC yet." >&2
  exit 40
fi

if [[ -z "${generator}" ]]; then
  if command -v ninja >/dev/null 2>&1; then
    generator="Ninja"
  elif command -v make >/dev/null 2>&1; then
    generator="Unix Makefiles"
  else
    echo "Neither ninja nor make is installed in the GCC9 container; cannot configure JSC yet." >&2
    exit 41
  fi
fi

case "${generator}" in
  Ninja)
    if ! command -v ninja >/dev/null 2>&1; then
      echo "Requested CMake generator Ninja, but ninja is not installed." >&2
      exit 42
    fi
    ;;
  "Unix Makefiles")
    if ! command -v make >/dev/null 2>&1; then
      echo "Requested CMake generator Unix Makefiles, but make is not installed." >&2
      exit 43
    fi
    ;;
  *)
    echo "Unsupported JSC_CMAKE_GENERATOR: ${generator}" >&2
    exit 44
    ;;
esac

compiler_c="$(command -v arm-blackberry-qnx8eabi-gcc)"
compiler_cxx="$(command -v arm-blackberry-qnx8eabi-g++)"
echo "${compiler_c}"
echo "${compiler_cxx}"
file "${compiler_c}" || true
file "${compiler_cxx}" || true
arm-blackberry-qnx8eabi-g++ --version | head -n 1
cmake_version_line="$(cmake --version | head -n 1)"
echo "${cmake_version_line}"
cmake_version="${cmake_version_line##* }"
cmake_major="${cmake_version%%.*}"
cmake_minor_patch="${cmake_version#*.}"
cmake_minor="${cmake_minor_patch%%.*}"
supports_modern_source_build=0
if [[ "${cmake_major}" =~ ^[0-9]+$ && "${cmake_minor}" =~ ^[0-9]+$ ]]; then
  if (( cmake_major > 3 || (cmake_major == 3 && cmake_minor >= 13) )); then
    supports_modern_source_build=1
  fi
fi
echo "CMake generator: ${generator}"
if [[ "${generator}" == "Ninja" ]]; then
  ninja --version
else
  make --version | head -n 1
fi

rm -rf "${build_dir}"
mkdir -p "${build_dir}"

cmake_log="${build_dir}/cmake-configure.log"
common_cmake_args=(
  -G "${generator}"
  -DPORT=JSCOnly
  -DCMAKE_BUILD_TYPE=Release
  -DCMAKE_TOOLCHAIN_FILE="${toolchain_file}"
  -DENABLE_JIT=OFF
  -DENABLE_FTL_JIT=OFF
  -DENABLE_C_LOOP=ON
  -DENABLE_WEBASSEMBLY=OFF
  -DENABLE_API_TESTS=OFF
  -DUSE_CAPSTONE=OFF
  -DUSE_SYSTEM_MALLOC=ON
)

if [[ -z "${icu_prefix}" && -d "${default_icu_prefix}/include/unicode" ]]; then
  icu_prefix="${default_icu_prefix}"
fi

if [[ -n "${icu_prefix}" && -d "${icu_prefix}/include/unicode" ]]; then
  echo "Using QNX-built ICU prefix: ${icu_prefix}"
  extra_c_flags="-I${icu_prefix}/include -DU_SHOW_INTERNAL_API=1 -DUCONFIG_NO_FORMATTING=0 -DU_DISABLE_RENAMING=1 ${extra_c_flags}"
  extra_cxx_flags="-I${icu_prefix}/include -DU_SHOW_INTERNAL_API=1 -DUCONFIG_NO_FORMATTING=0 -DU_DISABLE_RENAMING=1 ${extra_cxx_flags}"
  common_cmake_args+=(
    "-DICU_INCLUDE_DIR:PATH=${icu_prefix}/include"
    "-DICU_UC_LIBRARY_RELEASE:FILEPATH=${icu_prefix}/lib/libicuuc.so"
    "-DICU_I18N_LIBRARY_RELEASE:FILEPATH=${icu_prefix}/lib/libicui18n.so"
    "-DICU_DATA_LIBRARY_RELEASE:FILEPATH=${icu_prefix}/lib/libicudata.so"
  )
elif [[ -d "${webkit_source}/Source/WTF/icu/unicode" ]]; then
  echo "Using WebKit-bundled ICU headers: ${webkit_source}/Source/WTF/icu"
  extra_c_flags="-I${webkit_source}/Source/WTF/icu -DU_SHOW_INTERNAL_API=1 -DUCONFIG_NO_FORMATTING=0 -DU_DISABLE_RENAMING=1 ${extra_c_flags}"
  extra_cxx_flags="-I${webkit_source}/Source/WTF/icu -DU_SHOW_INTERNAL_API=1 -DUCONFIG_NO_FORMATTING=0 -DU_DISABLE_RENAMING=1 ${extra_cxx_flags}"
  common_cmake_args+=(
    "-DICU_INCLUDE_DIR:PATH=${webkit_source}/Source/WTF/icu"
  )
fi

common_cmake_args+=(
  "-DCMAKE_C_FLAGS=${extra_c_flags}"
  "-DCMAKE_CXX_FLAGS=${extra_cxx_flags}"
)

echo "Configuring JavaScriptCore for QNX ARM32..."
set +e
if [[ "${supports_modern_source_build}" -eq 1 ]]; then
  cmake -S "${webkit_source}" -B "${build_dir}" "${common_cmake_args[@]}" 2>&1 | tee "${cmake_log}"
else
  (
    cd "${build_dir}" &&
    cmake "${common_cmake_args[@]}" "${webkit_source}"
  ) 2>&1 | tee "${cmake_log}"
fi
cmake_rc=${PIPESTATUS[0]}
set -e

if [[ "${cmake_rc}" -ne 0 ]]; then
  echo "JSC configure failed. Log: ${cmake_log}" >&2
  exit "${cmake_rc}"
fi

echo "JSC configure probe OK: ${build_dir}"
