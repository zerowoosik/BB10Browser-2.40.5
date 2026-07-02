# WPE/WebCore Gate

The WPE gate starts after the JavaScriptCore build gate. The current purpose is
not to build a full browser in one jump; it is to make WPE WebKit 2.40.5's
configure step classify the BB10/QNX ARM32 dependency surface.

## Gate Operation

As of 2026-07-03, this run is continuous from Gate 3A through Gate 5 unless a
hard blocker appears:

- WPE 2.40.5 downgrade is not allowed without new approval.
- Chromium fallback is not allowed without new approval.
- QNX API/ABI structural blockers or repeated small-patch failures still stop
  the run for a report.

The JavaScriptCore runtime gate is now passed through the installed BB10 app:

```text
JSC_SMOKE_OK: JSC_SMOKE_OK values=6 bigint=42
```

Gate 3 may therefore continue from the GLib/GIO pre-gate.

## Current Configure Result

Verified on 2026-07-02 from the Windows build node:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File tools\wpe\Run-WPEConfigureProbe.ps1
```

The WPE WebKit 2.40.5 configure probe now finds:

```text
arm-blackberry-qnx8eabi-g++ (GCC) 9.3.0
cmake version 3.22.1
QNX-built ICU prefix: .bb10-build\icu\qnx-arm-icu-66_1
Cairo 1.16.0
Fontconfig 2.14.2
Freetype 2.13.2
HarfBuzz 2.7.4
ICU 66.1
JPEG/libjpeg-turbo 2.1.5.1
LibEpoxy 1.5.10
LibGcrypt 1.10.3
LibXml2 2.10.4
ZLIB 1.3.1
PNG/libpng 1.6.43
SQLite 3.45.3
Unifdef 2.10
WebP 1.3.2
libwpe 1.14.1
libpsl 0.21.5
libsoup 2.74.3
libtasn1 4.19.0
```

The previous WPE configure blockers were cleared by adding libsoup2/libpsl,
libtasn1, and by turning off nonessential QNX-hostile features for the minimal
browser gate:

```text
ENABLE_XSLT=OFF
ENABLE_JOURNALD_LOG=OFF
USE_GBM=OFF
USE_SOUP2=ON
ENABLE_WEB_CRYPTO=ON
```

The WPE configure probe now generates `build.ninja` under:

```text
C:\bb10dev\BB10Browser\.bb10-build\wpe-gcc9\configure-wpe-2.40.5-minimal
```

Gate 3C has therefore moved from dependency discovery into actual WPE/WebCore
target compilation.

## Dependency Prefix

WPE target libraries are staged under:

```text
C:\bb10dev\BB10Browser\.bb10-build\wpe-deps\qnx-arm
```

The configure probe exports this prefix through `PKG_CONFIG_LIBDIR`,
`CMAKE_PREFIX_PATH`, and `BB10_EXTRA_FIND_ROOTS`, so libraries built there can
be discovered without modifying the QNX GCC9 sysroot.

## Verified Dependency Probes

Run these only when continuing the WPE dependency gate intentionally.

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File tools\wpe\Run-WPECairoBuildProbe.ps1 -Jobs 4
powershell -NoProfile -ExecutionPolicy Bypass -File tools\wpe\Run-WPEFontsBuildProbe.ps1 -Jobs 4
powershell -NoProfile -ExecutionPolicy Bypass -File tools\wpe\Run-WPEHarfBuzzBuildProbe.ps1 -Jobs 4
powershell -NoProfile -ExecutionPolicy Bypass -File tools\wpe\Run-WPEJPEGBuildProbe.ps1 -Jobs 4
powershell -NoProfile -ExecutionPolicy Bypass -File tools\jsc\Build-JSCHostImage.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File tools\wpe\Run-WPELibEpoxyBuildProbe.ps1 -Jobs 4
powershell -NoProfile -ExecutionPolicy Bypass -File tools\wpe\Run-WPEGcryptBuildProbe.ps1 -Jobs 4
powershell -NoProfile -ExecutionPolicy Bypass -File tools\wpe\Run-WPELibXml2BuildProbe.ps1 -Jobs 4
powershell -NoProfile -ExecutionPolicy Bypass -File tools\wpe\Run-WPEPNGBuildProbe.ps1 -Jobs 4
powershell -NoProfile -ExecutionPolicy Bypass -File tools\wpe\Run-WPESQLiteBuildProbe.ps1 -Jobs 4
powershell -NoProfile -ExecutionPolicy Bypass -File tools\wpe\Run-WPEWebPBuildProbe.ps1 -Jobs 4
powershell -NoProfile -ExecutionPolicy Bypass -File tools\wpe\Run-WPELibWPEBuildProbe.ps1 -Jobs 4
powershell -NoProfile -ExecutionPolicy Bypass -File tools\wpe\Run-WPESoupBuildProbe.ps1 -Jobs 4
powershell -NoProfile -ExecutionPolicy Bypass -File tools\wpe\Run-WPETasn1BuildProbe.ps1 -Jobs 4
powershell -NoProfile -ExecutionPolicy Bypass -File tools\wpe\Run-WPEMinimalBuildProbe.ps1 -Jobs 4
```

Verified target artifacts include:

```text
pixman 0.42.2
cairo 1.16.0
expat 2.6.2
freetype 2.13.2
fontconfig 2.14.2
harfbuzz 2.7.4
harfbuzz-icu 2.7.4
libjpeg-turbo 2.1.5.1
libepoxy 1.5.10
libgpg-error 1.47
libgcrypt 1.10.3
libxml2 2.10.4
zlib 1.3.1
libpng 1.6.43
sqlite 3.45.3
libwebp 1.3.2
libwebpdemux 1.3.2
libwpe 1.14.1
libxkbcommon 1.4.0
libpsl 0.21.5
libsoup 2.74.3
libtasn1 4.19.0
```

Important QNX/GCC9 patches proven during `libwpe`:

- Use `-idirafter /bbndk-target/usr/include` for BB10 NDK EGL headers so GCC
  9.3 C++ `<cstring>`/`<cwchar>` does not collide with stock BB10 NDK C
  headers.
- Patch libxkbcommon's internal `eof()` scanner helper to avoid QNX
  `unistd.h`'s `eof(int)` declaration.
- Define missing QNX integer limit macros needed by libxkbcommon.

## Current GLib/LibSoup Pre-Gate

LibSoup is the next required WPE dependency. The lower GLib/GIO stack is now
proven enough to start the libsoup2 probe.

The GLib probe was:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File tools\wpe\Run-WPEGLibBuildProbe.ps1 -Jobs 4
```

Observed status on 2026-07-03:

```text
libffi 3.4.6: QNX ARM shared build/install succeeded
GLib 2.74.7: Meson configure succeeded
pcre2 10.40 fallback: QNX ARM compile progressed past UINT*_MAX blockers
GLib/GObject/GIO 2.74.7: QNX ARM shared build/install succeeded
pkg-config: glib-2.0, gobject-2.0, gio-2.0 all report 2.74.7
readelf: libglib-2.0.so, libgobject-2.0.so, libgio-2.0.so SONAME/NEEDED checked
```

The QNX-specific GLib fixes proven in this pass are:

- keep GCC9 `-Wformat` diagnostics non-fatal for GLib sentinel call sites;
- keep GCC9 `-Wnonnull` diagnostics non-fatal for the `g_alloca0()`/HMAC path;
- avoid QNX `spawn.h` pulling `sys/part.h` enum constants into GLib when
  `posix_spawn` is already unavailable;
- do not use Meson `sys_root` for the local WPE dependency prefix, otherwise
  pkg-config include paths are incorrectly rooted under the QNX sysroot.

The first Gate 3C compile blocker was `WTF/wtf/linux/RealTimeThreads.cpp`.
For the minimal BB10 browser gate, Linux RealtimeKit scheduling is patched to a
QNX no-op because BB10/QNX does not provide that Linux DBus/thread-id path and
realtime promotion is not required for local HTML/CSS/JS rendering.

The next blocker was `WTF/wtf/unix/MemoryPressureHandlerUnix.cpp`. QNX is not
covered by the Linux/FreeBSD memory-pressure backend declarations, so the
minimal gate patches the Unix backend to a QNX no-op and defers exact BB10
memory-pressure integration to product tuning.

After `WTF` passed, the next Gate 3C blocker was the
`LLIntSettingsExtractor` link step. WPE's generated link line used GLib/GIO but
did not expose the local dependency prefix through `-rpath-link`, so QNX `ld`
could not resolve `libintl`, `libgmodule`, `libffi`, and `libpcre2-8`. The
minimal build probe now patches `build.ninja`, and future configure runs pass
the same QNX exe linker flags and standard libraries.

The current libsoup2 probe is:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File tools\wpe\Run-WPESoupBuildProbe.ps1 -Jobs 4
```

Gate 3B success requires:

- `libsoup-2.4.pc`
- `libsoup-2.4.so`
- `pkg-config --modversion libsoup-2.4`
- WPE configure moving past the previous `LibSoup >= 2.54.0` blocker

## Boundary

This gate still does not use Chromium or BerryBrowser binaries/resources.
Chromium/BerryBrowser remain reference material only for QNX-specific HTTPS,
cert, socket, path, process, and thread issues after WPE reaches network
loading.
