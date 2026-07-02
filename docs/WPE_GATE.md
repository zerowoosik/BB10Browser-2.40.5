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

The first real WPE dependency failure is Cairo:

```text
Could NOT find Cairo (missing: Cairo_LIBRARY Cairo_INCLUDE_DIR)
Required is at least version "1.14.0"
```

This means the next gate is a target dependency prefix, not another WebKit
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

After Cairo succeeds, rerun:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File tools\wpe\Run-WPEConfigureProbe.ps1
```

The expected next result is either:

- CMake finds Cairo and stops at the next missing WPE dependency, likely
  Fontconfig/Freetype/HarfBuzz/PNG/SQLite/GLib/LibSoup/WPE/libepoxy; or
- Cairo builds but WPE later requires a Cairo feature that the minimal probe
  disabled, in which case the Cairo feature set must be expanded deliberately.

## Boundary

This gate still does not use Chromium or BerryBrowser binaries/resources.
Chromium/BerryBrowser remain reference material only for QNX-specific HTTPS,
cert, socket, path, process, and thread issues after WPE reaches network
loading.
