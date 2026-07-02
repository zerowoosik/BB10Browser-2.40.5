# WPE/WebCore Gate

The WPE gate starts after the JavaScriptCore build gate. The current purpose is
not to build a full browser in one jump; it is to make WPE WebKit 2.40.5's
configure step classify the BB10/QNX ARM32 dependency surface.

## Gate Operation

As of 2026-07-03, dependency work is run as approval checkpoints:

- Finish the current probe or reach a clear blocker.
- Report the exact pass/fail point and next candidate patch.
- Do not start the next gate or large dependency probe until the user approves.

This avoids silently turning one dependency gate into a multi-day chain.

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
```

The current WPE configure blocker is:

```text
Could NOT find LibSoup: Found unsuitable version "", but required is at least "2.54.0"
CMake Error at Source/cmake/OptionsWPE.cmake:187 (message):
  libsoup is required.
```

This means the gate has moved from graphics/image/font dependencies into the
network stack dependency surface: GLib/GIO, libsoup2, and then TLS/certificate
support.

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
```

Important QNX/GCC9 patches proven during `libwpe`:

- Use `-idirafter /bbndk-target/usr/include` for BB10 NDK EGL headers so GCC
  9.3 C++ `<cstring>`/`<cwchar>` does not collide with stock BB10 NDK C
  headers.
- Patch libxkbcommon's internal `eof()` scanner helper to avoid QNX
  `unistd.h`'s `eof(int)` declaration.
- Define missing QNX integer limit macros needed by libxkbcommon.

## Current GLib/LibSoup Pre-Gate

LibSoup is the next required WPE dependency. Before building libsoup2, the
lower GLib/GIO stack must be proven.

The current probe is:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File tools\wpe\Run-WPEGLibBuildProbe.ps1 -Jobs 4
```

Observed status on 2026-07-03:

```text
libffi 3.4.6: QNX ARM shared build/install succeeded
GLib 2.74.7: Meson configure succeeded
pcre2 10.40 fallback: QNX ARM compile progressed past UINT*_MAX blockers
GLib build passed the previous -Werror=format sentinel stop
GLib build stopped at 131/566
```

Current GLib blocker:

```text
glib/ghmac.c:135:12: in expansion of macro 'g_alloca0'
glib/galloca.h:114:48: error: null argument where non-null required
cc1: some warnings being treated as errors
```

The previous blocker is now classified as cleared:

```text
glib/gcharset.c: warning: missing sentinel in function call [-Wformat=]
glib/gbookmarkfile.c: warning: missing sentinel in function call [-Wformat=]
```

This is not yet a LibSoup failure. Do not start libsoup2 until GLib/GIO
installs. The next candidate experiment is either:

- add QNX-only `-Wno-error=nonnull` beside the existing
  `-Wno-error=format`, or
- patch the specific GLib `g_alloca0()`/`ghmac.c` path so GCC9 no longer sees
  a possible null argument to `memset()`.

After choosing the next patch, rerun:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File tools\wpe\Run-WPEGLibBuildProbe.ps1 -Jobs 4
```

Stop and report if GLib/GIO passes or reaches the next clear blocker. Only
then move to libsoup2.

## Boundary

This gate still does not use Chromium or BerryBrowser binaries/resources.
Chromium/BerryBrowser remain reference material only for QNX-specific HTTPS,
cert, socket, path, process, and thread issues after WPE reaches network
loading.
