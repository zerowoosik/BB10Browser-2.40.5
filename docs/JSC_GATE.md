# JavaScriptCore Gate

The current project state proves the BB10 native shell. The next gate is a QNX
ARM32 JavaScriptCore command-line build.

## Why This Gate Exists

JavaScriptCore is the smallest useful part of the WPE/WebKit plan. A full WPE
browser cannot be judged until the C++ runtime, LLInt-friendly build settings,
and QNX ARM32 standard-library behavior are understood.

The project-local GCC 9 smoke uses the same Windows Docker toolchain family that
was previously verified for modern C++ BB10 binaries:

```text
sw7ft/bb10-gcc9:latest
bb10-gcc9-work
```

## Run The GCC 9 Smoke

From the Windows build node:

```powershell
cd C:\bb10dev\BB10Browser
powershell -NoProfile -ExecutionPolicy Bypass -File tools\gcc9\Run-Gcc9Smoke.ps1
```

Expected output:

```text
arm-blackberry-qnx8eabi-g++ (GCC) 9.3.0
GCC9 JSC gate smoke OK: .bb10-build/gcc9-smoke/out/jsc_gate_probe
```

The output binary should be a QNX ARM32 ELF and is intentionally ignored by Git.

## Current Result

Verified on 2026-07-02 from the Windows build node:

```text
arm-blackberry-qnx8eabi-g++ (GCC) 9.3.0
.bb10-build/gcc9-smoke/out/jsc_gate_probe:
  ELF 32-bit LSB shared object, ARM, EABI5, dynamically linked,
  interpreter /usr/lib/ldqnx.so.2
NEEDED: libsocket.so.3
NEEDED: libstdc++.so.6
NEEDED: libm.so.2
NEEDED: libgcc_s.so.1
NEEDED: libc.so.3
GCC9 JSC gate smoke OK
```

This proves the project can use the previously verified GCC 9.3 Docker
toolchain for the next JavaScriptCore attempt. It does not prove that JSC
itself builds yet.

The first WebKit source fetch also succeeded on 2026-07-02:

```text
WebKit HEAD: 9de1add22c90b99c1770c024c121cbe72e1eab4a
Path: C:\bb10dev\BB10Browser\.bb10-build\webkit\WebKit
```

The first configure probe found a host-tool issue rather than a JSC/QNX issue:
the GCC9 container did not include `ninja`. The probe now falls back to
`Unix Makefiles` when `ninja` is unavailable.

The next configure probe reached CMake `3.5.1`, which predates the modern
`cmake -S/-B` form. The probe now uses that form only when supported and falls
back to the older build-directory invocation.

After that, upstream WebKit stopped the configure because its top-level
`CMakeLists.txt` requires CMake `3.20` or newer. The next engineering step is a
host-tools layer for the GCC9 Docker path, not a WebKit source patch.

The host-tools layer is now represented by:

```text
tools/jsc/Dockerfile.jsc-host
tools/jsc/Build-JSCHostImage.ps1
```

It uses Ubuntu 22.04 for modern CMake/Ninja while still mounting
`bb10-gcc9-work` for the QNX ARM32 toolchain.

On the Windows SSH build node, Docker registry access may fail through Docker
Desktop's credential helper. `Build-JSCHostImage.ps1` therefore uses a
project-safe empty Docker config and the Docker Desktop Linux engine pipe for
the image build step.

The first Ubuntu 22.04 host image could see the QNX compiler but could not
execute it, which points to a missing 32-bit runtime/loader rather than a missing
toolchain. The host image now enables `i386` packages and installs the basic
32-bit runtime libraries needed by the GCC9 QNX tools.

With that fixed, WebKit CMake recognized the QNX GCC 9.3 compilers and then
stopped at the current upstream compiler policy:

```text
GCC 12.2 or newer is required to build WebKit. Use a newer GCC version or Clang.
```

The next branch is to probe for an existing QNX Clang in the toolchain volume.
If none exists, the JSC source gate must move to a WebKit baseline before this
GCC 12.2 requirement.

The QNX toolchain probe found no Clang binaries in `bb10-gcc9-work`; only GCC
9.3 is available. Therefore the next JSC path is WPE WebKit release baseline
testing rather than current WebKit `main`.

The WPE WebKit 2.52.4 release tarball downloaded correctly, but Windows
`tar.exe` could not extract `.tar.xz` without an `xz` helper. The release fetch
script now falls back to extraction inside the JSC host Docker image.

WPE WebKit 2.52.4 extraction succeeded, but its `JSCOnly` configure reached the
same GCC 12.2 requirement. Baseline search now needs to inspect older WPE
release compiler policies before extracting another full tree.

The release compiler-policy probe narrowed the GCC9-compatible WPE baseline:

```text
2.52.4: CMake 3.20, GCC 12.2+
2.50.6: CMake 3.20, GCC 12.2+
2.48.7: CMake 3.20, GCC 11.2+
2.46.7: CMake 3.20, GCC 11.2+
2.44.4: CMake 3.16, GCC 10.2+
2.42.5: CMake 3.16, GCC 10.2+
2.40.5: CMake 3.16, GCC 9.3+
2.38.6: CMake 3.12, GCC 8.3+
2.36.8: CMake 3.12, GCC 8.3+
2.34.7: CMake 3.12, GCC 7.3+
```

This makes WPE WebKit `2.40.5` the newest release-line candidate that matches
the available QNX GCC `9.3.0` toolchain without compiler-version patching.
`2.40.5` was downloaded and extracted successfully under:

```text
C:\bb10dev\BB10Browser\.bb10-build\wpewebkit\wpewebkit-2.40.5
```

The next command to rerun after Docker Desktop is healthy is:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File tools\jsc\Run-JSCConfigureProbe.ps1 -WebKitSourceRel .bb10-build\wpewebkit\wpewebkit-2.40.5 -BuildRel .bb10-build\jsc-gcc9\configure-wpe-2.40.5
```

The first attempt to run that configure got stuck while Docker Desktop's Linux
engine was returning API `500` responses, so it did not produce a meaningful
WebKit configure result.

If Docker Desktop returns API `500` from both `desktop-linux` and `default`
contexts, use:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File tools\jsc\Restart-DockerDesktop.ps1
```

If the same API `500` state persists after a normal restart, use the hard path:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File tools\jsc\Restart-DockerDesktop.ps1 -Hard
```

The configure and build wrappers use a timeout-based Docker readiness check so
they do not hang indefinitely when Docker Desktop's engine pipe stops answering.
If a wrapper still starts with no build output for an extended period, restart
Docker Desktop with the helper above and rerun the same probe.

After Docker recovery, WPE WebKit 2.40.5 `JSCOnly` configure reached real
dependency discovery and stopped at ICU headers:

```text
Failed to find all ICU components (missing: ICU_INCLUDE_DIR)
Required is at least version "61.2"
```

The QNX GCC9 volume already provides target ICU libraries:

```text
libicudata.so
libicui18n.so
libicuuc.so
```

The stock BB10 NDK has ICU headers, but they are ICU `49.1.2`, too old for this
WebKit baseline. WPE WebKit 2.40.5 carries ICU `66.1` headers under
`Source/WTF/icu`, so `jsc-configure-probe.sh` now passes that path as
`ICU_INCLUDE_DIR`.

With ICU fixed, configure then reached `Source/CMakeLists.txt` and failed
because `USE_CAPSTONE` tried to add `Source/ThirdParty/capstone`, which is not
present in the WPE 2.40.5 tarball. The JSC gate does not need JIT/disassembler
support first, so the probe now disables `USE_CAPSTONE` and API tests for the
minimal configure path.

Plain `-DUSE_CAPSTONE=OFF` was not enough because
`Source/cmake/OptionsJSCOnly.cmake` forces `USE_CAPSTONE TRUE`. The configure
probe now patches the ignored `.bb10-build` release tree to set it to `FALSE`
when `Source/ThirdParty/capstone` is absent.

After configure generation succeeded, the first `jsc` target build reached C++
compilation and stopped at a QNX header layout difference:

```text
fatal error: sys/ucontext.h: No such file or directory
```

The BB10/QNX target headers provide `ucontext.h` but not `sys/ucontext.h`.
The GCC9 Docker layout exposes that header through `QNX_INC`, while the stock
NDK layout may expose it under `QNX_TARGET/usr/include`. The configure probe now
checks both layouts and patches the ignored WPE release tree so
`PlatformRegisters.h` includes `<ucontext.h>` when `__QNXNTO__` is defined and
keeps the original `<sys/ucontext.h>` path for other platforms.

With the QNX `ucontext` patch applied, the build advanced into more WTF source
files and reached the next QNX GCC/libstdc++ compatibility issue:

```text
MathExtras.h:438:73: error: call of overloaded 'fmod(double, const float&)' is ambiguous
```

The configure probe now patches that ignored release tree line so the second
`fmod()` argument is explicitly cast to `double`, avoiding the QNX math overload
ambiguity without changing the intended calculation.

After that patch, the build advanced to `FastMalloc.cpp` and stopped because
QNX `sys/resource.h` uses `struct timeval` without defining it itself:

```text
sys/resource.h:38:20: error: field 'ru_utime' has incomplete type 'timeval'
```

The configure probe now patches `FastMalloc.cpp` to include `<sys/time.h>`
before `<sys/resource.h>` when `__QNXNTO__` is defined.

After quieting the repeated GCC template-attribute warnings, the next build
probe progressed past the previous `FastMalloc.cpp` failure and stopped at QNX
pthread stack-bound discovery:

```text
StackBounds.cpp:103:5: error: 'pthread_getattr_np' was not declared in this scope
```

WPE WebKit 2.40.5 assumes either BSD-style `pthread_attr_get_np()` or
Linux/glibc-style `pthread_getattr_np()` for generic Unix. The QNX headers in
the GCC9 toolchain expose neither in the current configure result. For the JSC
compile gate, the configure probe now patches the ignored release tree so QNX
uses a temporary stack-pointer based approximation in
`StackBounds::newThreadStackBounds()`. This is good enough to continue compile
classification, but it must be replaced with exact QNX stack bounds before the
runtime `jsc` smoke is treated as product-quality evidence.

With the StackBounds patch applied, the build progressed into WTF unicode code
and stopped at an ICU macro visibility issue:

```text
UTF8Conversion.cpp:102:13: error: there are no arguments to 'U8_NEXT_OR_FFFD'
UTF8Conversion.cpp:102:28: error: 'U8_NEXT_OR_FFFD' was not declared in this scope
```

The bundled WPE WebKit 2.40.5 ICU headers do provide `U8_NEXT_OR_FFFD` in
`unicode/utf8.h`, but `UTF8Conversion.cpp` only included WebKit's
`UTF8Conversion.h`, which includes `unicode/utypes.h`. The configure probe now
patches `UTF8Conversion.cpp` to include `<unicode/utf8.h>` explicitly so the
ICU UTF-8 macros are visible to GCC 9.3.

The explicit include moved the failing line number, proving the patch landed,
but QNX still did not expose `U8_NEXT_OR_FFFD` to the compilation unit. The
probe therefore also adds a guarded fallback macro: when `U8_NEXT_OR_FFFD` is
missing, call `U8_NEXT` and convert negative/invalid results to `0xfffd`. This
keeps newer ICU behavior when available and only fills the missing macro in the
QNX compile gate.

With the ICU fallback applied, the build progressed into POSIX threading and
stopped at QNX signal flags:

```text
ThreadingPOSIX.cpp:202:27: error: 'SA_RESTART' was not declared in this scope
```

The signal handler only needs `SA_RESTART` when the platform exposes it. The
configure probe now patches `ThreadingPOSIX.cpp` so platforms with
`SA_RESTART` keep the original `SA_RESTART | SA_SIGINFO`, while QNX can compile
with `SA_SIGINFO` alone.

With the signal patch applied, the build progressed to `CPUTimePOSIX.cpp` and
hit the same QNX `sys/resource.h`/`timeval` ordering issue seen earlier:

```text
sys/resource.h:38:20: error: field 'ru_utime' has incomplete type 'timeval'
```

`CPUTimePOSIX.cpp` includes `<sys/resource.h>` before `<sys/time.h>`. The
configure probe now patches that source so QNX includes `<sys/time.h>` first,
while preserving the original include order for other platforms.

With the CPU time include patch applied, the build reached
`LLIntOffsetsExtractor.cpp` and stopped in `MathCommon.h` on another QNX
libstdc++ overload ambiguity:

```text
MathCommon.h:211:48: error: call of overloaded 'ldexp(int, int)' is ambiguous
```

The configure probe now patches that call from `std::ldexp(1, -exponent)` to
`std::ldexp(1.0, -exponent)`, matching the intended double overload without
changing the algorithm.

With the `ldexp` patch applied, the build passed the previous 604-step failure,
linked `LLIntOffsetsExtractor`, generated `LLIntAssembly.h`, and compiled
`LowLevelInterpreter.cpp`. That file was a major build-time hotspot under GCC
9.3 Release `-O3`, taking over ten minutes on the Windows Docker builder.

The next stop was JavaScriptCore heap statistics code:

```text
BlockDirectory.cpp:68:77: error: 'mincore' was not declared in this scope
```

QNX does not expose the POSIX-ish `mincore()` API used here to estimate paged
out MarkedBlock pages. This path is heap residency telemetry, not the core JS
execution path, so the configure probe now patches
`BlockDirectory::updatePercentageOfPagedOutPages()` to skip that statistic on
QNX while leaving the UNIX/mincore path intact elsewhere.

With the `mincore()` patch applied, the previous `UnifiedSource-ee8a7a7a-1.cpp`
failure passed. The next stop was the same QNX/libstdc++ math overload family:

```text
MarkedSpace.cpp:72:101: error: call of overloaded 'pow(JSC::OptionsStorage::Double&, unsigned int&)' is ambiguous
```

The configure probe now patches that size-class calculation to cast both
arguments to `double` before calling `pow()`.

With the `pow()` patch applied, a clean WPE 2.40.5 configure/build reached
`[824/1633]`. The build passed `LLIntSettingsExtractor`,
`LLIntOffsetsExtractor`, `LowLevelInterpreter.cpp`, the previous
`BlockDirectory.cpp`/`mincore()` failure, and the `MarkedSpace.cpp`/`pow()`
failure. The next stop was an ICU declaration visibility issue:

```text
IntlNumberFormatInlines.h:214:16: error: 'ufieldpositer_next' was not declared in this scope
```

The WPE-bundled ICU headers include `unicode/ufieldpositer.h`, which declares
`ufieldpositer_next()`. The configure probe now patches
`IntlNumberFormatInlines.h` to include that header explicitly.

With the field-position include patch applied, the previous
`UnifiedSource-f2e18ffc-3.cpp` failure passed. The next stop was
`IntlDateTimeFormat.cpp` and `IntlCache.h` relying on ICU date declarations
that are either in headers not included by that translation unit or behind ICU
internal API guards:

```text
IntlCache.h:42:89: error: 'UDateTimePGDisplayWidth' has not been declared
IntlDateTimeFormat.cpp:998:79: error: 'UDAT_PATTERN' was not declared in this scope
IntlDateTimeFormat.cpp:1393:90: error: 'ufieldpositer_open' was not declared in this scope
```

The bundled ICU 66.1 headers do contain these declarations in `udat.h`,
`udatpg.h`, and `ufieldpositer.h`. The configure probe now patches
`IntlDateTimeFormat.cpp` to include those ICU date headers before the WebKit
Intl headers, with `U_SHOW_INTERNAL_API` temporarily enabled before `utypes.h`
sets `U_HIDE_INTERNAL_API`.

After that patch, the incremental build no longer returned to the full
`1633`-edge graph; it stopped at `[1/798]` / `[2/798]` on the same Intl/ICU
family. The generated CMake cache reports ICU headers from the WPE 2.40.5
bundle, but ICU libraries from the QNX GCC9 sysroot:

```text
ICU_INCLUDE_DIR=/workspace/.bb10-build/wpewebkit/wpewebkit-2.40.5/Source/WTF/icu
ICU_I18N_LIBRARY=/work/tgxbb10-gcc9/root/qnx800/arm-blackberry-qnx8eabi/usr/lib/libicui18n.so
```

That means the next probe needs to distinguish header selection from a possible
header/library ABI gap. The build probe now reads `ICU_INCLUDE_DIR` from the
existing `CMakeCache.txt` and exports it through `CPATH`, so the current build
directory can retry from the incremental failure point without deleting and
recreating the `1633`-edge configure tree.

`CPATH` alone did not change the printed Ninja compile command or clear the
failure, so a dedicated ICU visibility probe was added. With the same
`IntlDateTimeFormat.cpp` compile flags, even a tiny scratch file that included
`config.h`, `unicode/udat.h`, and `unicode/udatpg.h` failed to see
`UDateTimePGDisplayWidth`, `UDAT_PATTERN`, and `udat_formatForFields`.

The include trace showed why: the compile command had both
`-I${ICU_INCLUDE_DIR}` and `-isystem ${ICU_INCLUDE_DIR}` for the bundled WPE ICU
directory, and GCC treated the duplicate directory as a system include. QNX's
older `/work/tgxbb10-gcc9/root/qnx800/include/unicode/*.h` was selected first,
then WPE's newer `ufieldpositer.h` was mixed in later. That produced an
unsafe hybrid of old QNX ICU and bundled WPE ICU headers.

The build probe now rewrites the existing `build.ninja` to collapse the bundled
ICU directory to a single normal `-I${ICU_INCLUDE_DIR}` entry and also injects
`-DU_SHOW_INTERNAL_API=1 -DUCONFIG_NO_FORMATTING=0` into the current graph.
Future configure runs still pass the WPE ICU directory as a normal include and
expose ICU internal formatting declarations needed by WebKit's Intl code.

After the header selection fix, the build moved from compile errors to the
`LLIntSettingsExtractor` link stage. The QNX sysroot ICU headers/libraries are
ICU `49.1.2`, while the WPE 2.40.5 bundled headers are ICU `66.1`. The QNX
libraries export unversioned symbols such as `u_getVersion` and
`uidna_openUTS46`, but the ICU 66 headers rename calls to `u_getVersion_66` by
default. A small link probe proved that bundled ICU headers plus QNX ICU libs
link when `U_DISABLE_RENAMING=1` is defined. The build and configure probes now
add `-DU_DISABLE_RENAMING=1` alongside the other ICU visibility flags.

With ICU symbol renaming disabled, the build passed the previous hard
`IntlDateTimeFormat.cpp` failure, linked the host-side LLInt extractor tools,
generated LLInt headers, and compiled the large `LowLevelInterpreter.cpp` unit.
The next stop was another QNX GCC/libstdc++ overload ambiguity:

```text
TemporalObject.cpp:593:48: error: call of overloaded 'fmod(double&, int)' is ambiguous
```

That is the same class of issue as the earlier `MathExtras.h` and
`MathCommon.h` fixes. The first narrow patch fixed `TemporalObject.cpp`, and
the next `-Jobs 3` build proved the same pattern exists in `TemporalCalendar.cpp`
and `TemporalDuration.cpp` for integer constants such as `7`, `60`, and `1000`.
The configure probe now patches the ignored WPE 2.40.5 source tree so
`std::fmod(..., integer-literal)` uses a `double` literal, keeping both
arguments in the `double` overload set.

The next incremental retry should run with `-Jobs 3`. If CPU and memory remain
comfortable during that run, the same build wrapper can be rerun with
`-Jobs 4`.

After the Windows laptop reboot, Docker Desktop reported 8 CPUs and about
7.65 GiB of Linux engine memory. A `-Jobs 4` incremental build completed the
remaining JavaScriptCore compile work and reached the first
`libJavaScriptCore.so` link attempt. The link failed because the build was still
linking against the QNX sysroot ICU 49 libraries while compiling against ICU
66.1 headers:

```text
undefined reference to `udtitvfmt_openResult'
undefined reference to `unumf_openResult'
undefined reference to `ureldatefmt_open'
undefined reference to `icu::TimeZone::detectHostTimeZone()'
```

This is now an ICU library-version gate, not a C++ compile gate. The next
probe is to build ICU 66.1 for QNX ARM with symbol renaming disabled, matching
the current `U_DISABLE_RENAMING=1` JSC objects, and then relink
`libJavaScriptCore.so` against those libraries.

The ICU probe entrypoint is:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File tools\jsc\Run-ICUQNXBuildProbe.ps1 -Jobs 4
```

If it succeeds, rerun the existing JSC build probe. `jsc-build-probe.sh`
auto-detects `.bb10-build\icu\qnx-arm-icu-66_1` and patches the current
`build.ninja` link lines from QNX ICU 49 to the QNX-built ICU 66.1 libraries.

That ICU probe now succeeds on the Windows build node. One QNX/libstdc++
compatibility patch was needed for ICU 66.1:

```text
plurrule.cpp:821: error: call of overloaded 'fmod(double&, std::int32_t&)' is ambiguous
```

`tools/jsc/icu-qnx-build-probe.sh` patches that ignored source tree so the
second argument is cast to `double`. After that, the target install prefix was
created at:

```text
C:\bb10dev\BB10Browser\.bb10-build\icu\qnx-arm-icu-66_1
```

The ICU target libraries are QNX ARM32 ELF shared objects and export the
unrenamed symbols that JavaScriptCore needs:

```text
u_getVersion
u_strlen
ucfpos_open
udat_formatForFields
udtitvfmt_openResult
unumf_openResult
ureldatefmt_open
```

With that ICU prefix present, `Run-JSCBuildProbe.ps1 -Jobs 4` now builds the
`jsc` target successfully. Verified on 2026-07-02:

```text
JSC build probe OK: jsc
.bb10-build/jsc-gcc9/configure-wpe-2.40.5/bin/jsc:
  ELF 32-bit LSB pie executable, ARM, EABI5, dynamically linked,
  interpreter /usr/lib/ldqnx.so.2
.bb10-build/jsc-gcc9/configure-wpe-2.40.5/lib/libJavaScriptCore.so.1.0.0:
  ELF 32-bit LSB shared object, ARM, EABI5, dynamically linked
```

Run the artifact probe for a repeatable dependency check:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File tools\jsc\Run-JSCArtifactProbe.ps1
```

The current dependency result is:

```text
jsc NEEDED:
  libsocket.so.3
  libJavaScriptCore.so.1
  libicudata.so.66
  libicui18n.so.66
  libicuuc.so.66
  libstdc++.so.6
  libm.so.2
  libgcc_s.so.1
  libc.so.3

libJavaScriptCore NEEDED:
  libicudata.so.66
  libicui18n.so.66
  libicuuc.so.66
  libstdc++.so.6
  libm.so.2
  libgcc_s.so.1
  libsocket.so.3
  libc.so.3
```

This completes the build half of the JSC gate: the project can produce QNX
ARM32 JavaScriptCore and `jsc` CLI ELF artifacts from WPE WebKit 2.40.5 using
GCC 9.3. It does not yet prove runtime execution on a BlackBerry device.

The next gate is a runtime bundle and device smoke:

- collect `jsc`, `libJavaScriptCore.so.1`, ICU 66.1 target libraries, GCC
  runtime libraries that are not already present on BB10, and any extra
  libraries that appear in `readelf -d` for later builds;
- fix or override runtime library lookup, because current build artifacts still
  contain build-time RPATH entries such as the Docker `/workspace/...` path;
- run `jsc` on-device with a small ES smoke script and capture exit code,
  stdout, memory use, and crash logs.

The first runtime bundle helper is now present:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File tools\jsc\Run-JSCRuntimeBundle.ps1
```

It creates:

```text
C:\bb10dev\BB10Browser\.bb10-build\jsc-runtime\qnx-arm-jsc-smoke
C:\bb10dev\BB10Browser\.bb10-build\jsc-runtime\qnx-arm-jsc-smoke.tar.gz
```

Verified bundle contents include:

```text
bin/jsc
lib/libJavaScriptCore.so.1
lib/libgcc_s.so.1
lib/libicudata.so.66
lib/libicui18n.so.66
lib/libicuuc.so.66
lib/libstdc++.so.6
run-jsc-smoke.sh
smoke/es_smoke.js
deps.txt
manifest.txt
```

The bundle tarball was generated on 2026-07-02 and was about 18 MB. The
on-device smoke wrapper is:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File tools\jsc\Run-JSCDeviceSmoke.ps1
```

It expects rooted-device SSH at `root@169.254.0.1`, copies the tarball to
`/accounts/1000/shared/misc/BB10Browser`, extracts it, and runs
`./run-jsc-smoke.sh`.

Current device status: `root@169.254.0.1` timed out from the Windows build node
on 2026-07-02, so the runtime smoke has not been executed yet.

## JSC Build Defaults

Use these defaults for the first real JavaScriptCore attempt:

- Disable JIT first; target LLInt/no-JIT.
- Use GCC 9.3 Docker for C++17 and libstdc++.
- Keep the stock BB10 NDK path for the small Core Native BAR shell.
- Treat QNX ARM `std::string::find*` behavior as suspicious; prefer explicit
  loops in platform glue until proven safe.
- Do not copy Chromium or BerryBrowser binaries/resources into this project.

## First Real JSC Source Attempt

The first WebKit source wrappers now live under:

```text
tools/jsc/
```

They keep the WebKit checkout under `.bb10-build/webkit/WebKit`, outside this
repository. See `docs/WEBKIT_SOURCE_GATE.md`.

The wrapper should build only JavaScriptCore first and run:

```text
tools/jsc_smoke/es_smoke.js
```

Passing this smoke does not complete the browser. It only allows the project to
advance to WebCore/WPE minimal rendering.

## JSC Build Probe

After configure succeeds, build the `jsc` target:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File tools\jsc\Run-JSCBuildProbe.ps1
```

If target names need inspection:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File tools\jsc\Run-JSCBuildProbe.ps1 -Target list
```

The configure wrapper now passes `-Wno-ignored-attributes` for C and C++ by
default. This keeps GCC 9.3's repeated template-attribute warnings from
swamping the SSH output while preserving real compile errors.

The build wrapper writes the complete build output to:

```text
.bb10-build/jsc-gcc9/configure-wpe-2.40.5/jsc-build-jsc.log
```

When the build fails, it prints the first error-like lines from that log before
returning the failing exit code.

To reapply the source-tree compatibility patches without deleting or
regenerating an existing build directory, run the configure probe with:

```bash
JSC_PATCH_ONLY=1 tools/jsc/jsc-configure-probe.sh
```

The PowerShell wrapper forwards `JSC_PATCH_ONLY` into the Docker container, so
the same mode can be used through `Run-JSCConfigureProbe.ps1` when driving the
probe from Windows.

`Run-JSCBuildProbe.ps1` uses the fixed Docker container name
`bb10browser-jsc-build`. If that container is already running, the wrapper stops
before starting another ninja process against the same build directory. This is
intentional: concurrent ninja runs against
`.bb10-build/jsc-gcc9/configure-wpe-2.40.5` can corrupt incremental state.
