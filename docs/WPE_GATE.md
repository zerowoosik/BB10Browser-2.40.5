# WPE/WebCore Gate

The WPE gate starts after the JavaScriptCore build gate. The current purpose is
not to build a full browser in one jump; it is to make WPE WebKit 2.40.5's
configure step classify the BB10/QNX ARM32 dependency surface.

## Current Configure Result

Verified on 2026-07-02 from the Windows build node:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File tools\wpe\Run-WPEConfigureProbe.ps1
```

The probe successfully reached WPE WebKit's CMake configure path with:

```text
arm-blackberry-qnx8eabi-g++ (GCC) 9.3.0
cmake version 3.22.1
QNX-built ICU prefix: .bb10-build\icu\qnx-arm-icu-66_1
```

The first real WPE dependency failure was Cairo:

```text
Could NOT find Cairo (missing: Cairo_LIBRARY Cairo_INCLUDE_DIR)
Required is at least version "1.14.0"
```

Cairo is now cleared by the Cairo/Pixman probe. After that, WPE configure found
Cairo and stopped at Fontconfig:

```text
Found Cairo: .bb10-build/wpe-deps/qnx-arm/lib/libcairo.so
found suitable version "1.16.0", minimum required is "1.14.0"

Could NOT find Fontconfig (missing: Fontconfig_INCLUDE_DIR)
Required is at least version "2.8.0"
```

This means the current gate is target dependency work, not another WebKit
compiler baseline downgrade.

## Dependency Prefix

WPE target libraries are staged under:

```text
C:\bb10dev\BB10Browser\.bb10-build\wpe-deps\qnx-arm
```

The configure probe exports this prefix through `PKG_CONFIG_LIBDIR`,
`CMAKE_PREFIX_PATH`, and `BB10_EXTRA_FIND_ROOTS`, so libraries built there can
be discovered without modifying the QNX GCC9 sysroot.

## Cairo/Pixman Probe

The first dependency build probe is:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File tools\wpe\Run-WPECairoBuildProbe.ps1 -Jobs 4
```

It builds:

```text
pixman 0.42.2
cairo 1.16.0
```

for QNX ARM32 into the WPE dependency prefix. This is intentionally a minimal
Cairo build first: image/pixman surface support only, with desktop backends,
OpenGL, PDF/SVG/PS, freetype/fontconfig, png, and gobject disabled until each
dependency is proven separately.

Verified on 2026-07-02:

```text
pixman 0.42.2
cairo 1.16.0
libpixman-1.so.42: QNX ARM shared library
libcairo.so.11602: QNX ARM shared library
```

## Fontconfig/Freetype Probe

The next dependency build probe is:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File tools\wpe\Run-WPEFontsBuildProbe.ps1 -Jobs 4
```

It builds:

```text
expat 2.6.2
freetype 2.13.2
fontconfig 2.14.2
```

into the same WPE dependency prefix. Freetype is kept minimal at first:
`bzip2`, `png`, `harfbuzz`, and `brotli` are disabled until those dependencies
are proven separately. Fontconfig cache generation is disabled during install
because target `fc-cache` cannot be executed inside the Linux build container.

Verified on 2026-07-02:

```text
expat 2.6.2
freetype 26.1.20
fontconfig 2.14.2
libexpat.so.10: QNX ARM shared library
libfreetype.so.26: QNX ARM shared library
libfontconfig.so.13: QNX ARM shared library
```

After this probe, WPE configure finds Cairo, Fontconfig, and Freetype, then
stops at HarfBuzz:

```text
Found Cairo: .bb10-build/wpe-deps/qnx-arm/lib/libcairo.so
Found Fontconfig: ...
Found Freetype: ...
Required version (0.9.18) is higher than found version ()
```

The configure probe now pins Fontconfig and Freetype library paths to the WPE
dependency prefix so CMake does not mix new headers with QNX sysroot libraries.

## HarfBuzz Probe

The next dependency build probe is:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File tools\wpe\Run-WPEHarfBuzzBuildProbe.ps1 -Jobs 4
```

It builds:

```text
harfbuzz 2.7.4
harfbuzz-icu
```

against the same WPE dependency prefix and the QNX-built ICU 66.1 prefix.
GLib/GObject/Cairo/Graphite2 integration is disabled at first; WebKit's WPE
configure needs HarfBuzz and HarfBuzz-ICU discovery before those optional pieces
matter.

After Cairo succeeds, rerun:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File tools\wpe\Run-WPEConfigureProbe.ps1
```

The expected next result after the HarfBuzz probe is either:

- CMake finds HarfBuzz and stops at PNG/JPEG/WebP/SQLite/GLib/LibSoup/WPE/
  libepoxy; or
- HarfBuzz builds but WPE later requires a shaping feature that the minimal
  probe disabled, in which case that feature set must be expanded deliberately.

Verified after reboot on 2026-07-02:

```text
harfbuzz 2.7.4
harfbuzz-icu 2.7.4
libharfbuzz.so.20704: QNX ARM shared library
libharfbuzz-icu.so.20704: QNX ARM shared library
```

After HarfBuzz, WPE configure reaches the next required image dependency:

```text
Found HarfBuzz: .bb10-build/wpe-deps/qnx-arm/include/harfbuzz
Could NOT find JPEG (missing: JPEG_INCLUDE_DIR)
```

The configure probe pins HarfBuzz library/include paths to the WPE dependency
prefix because CMake otherwise can mix the new HarfBuzz headers with the older
QNX sysroot HarfBuzz library.

## JPEG Probe

The next dependency build probe is:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File tools\wpe\Run-WPEJPEGBuildProbe.ps1 -Jobs 4
```

It builds:

```text
libjpeg-turbo 2.1.5.1
```

for QNX ARM32 into the WPE dependency prefix with SIMD and TurboJPEG disabled
for the first pass. WPE requires baseline `JPEG::JPEG` discovery before it can
continue to libepoxy/libgcrypt/libxml2/png/sqlite/webp/libwpe checks.

Verified on 2026-07-02:

```text
libjpeg-turbo 2.1.5.1
libjpeg.so.8: QNX ARM shared library
```

After JPEG, WPE configure reaches the next required GL dispatch dependency:

```text
Found JPEG: .bb10-build/wpe-deps/qnx-arm/lib/libjpeg.so
Could NOT find LibEpoxy: Found unsuitable version "", but required is at least "1.4.0"
```

## LibEpoxy Probe

The next dependency build probe is:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File tools\wpe\Run-WPELibEpoxyBuildProbe.ps1 -Jobs 4
```

It builds:

```text
libepoxy 1.5.10
```

for QNX ARM32 into the WPE dependency prefix. The GCC9 QNX sysroot does not
carry the BB10 EGL/GLES headers, so this probe mounts the stock BB10 NDK target
read-only at `/bbndk-target` and uses its `EGL`, `GLES2`, `KHR`, and `dlfcn`
headers during the libepoxy build.

Verified on 2026-07-02:

```text
libepoxy 1.5.10
libepoxy.so.0: QNX ARM shared library
```

After LibEpoxy, WPE configure reaches the next required crypto dependency:

```text
Found LibEpoxy: .bb10-build/wpe-deps/qnx-arm/include
Could NOT find LibGcrypt (missing: LibGcrypt_LIBRARY LibGcrypt_INCLUDE_DIR
LibGcrypt_GpgError_LIBRARY LibGcrypt_GpgError_INCLUDE_DIR)
```

## LibGcrypt Probe

The next dependency build probe is:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File tools\wpe\Run-WPEGcryptBuildProbe.ps1 -Jobs 4
```

It builds:

```text
libgpg-error 1.47
libgcrypt 1.10.3
```

for QNX ARM32 into the WPE dependency prefix. WebKit's `FindLibGcrypt.cmake`
requires both `gcrypt.h`/`libgcrypt` and `gpg-error.h`/`libgpg-error`.

## Boundary

This gate still does not use Chromium or BerryBrowser binaries/resources.
Chromium/BerryBrowser remain reference material only for QNX-specific HTTPS,
cert, socket, path, process, and thread issues after WPE reaches network
loading.
