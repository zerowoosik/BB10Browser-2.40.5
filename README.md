# BB10Browser

BB10Browser is the native BlackBerry 10 workbench for the WPE WebKit /
JavaScriptCore browser port.

The first product goal is not a full browser. The current app is a Core Native
Screen + EGL + OpenGL ES 2.0 smoke shell that proves the window, input, and
status-rendering path that WPE will eventually need.

## Porting Gates

1. Native shell: build and run a fullscreen BB10 Screen/EGL app.
2. JavaScriptCore: build a QNX ARM32 `jsc` command and pass ES smoke tests.
3. WebCore/WPE: render local HTML/CSS/JS.
4. Network: prove HTTPS/TLS/cert behavior, using `chromium-for-bb10` and the
   BerryBrowser artifact analysis only as QNX reference material.
5. Product shell: single tab, URL input, navigation, mobile UA, constrained
   cache, and 720/540/420 profiles.

Existing Chromium/BerryBrowser binaries or packaged resources must not be
copied into this project.

Gate execution is approval-based: after a gate/probe reaches a clear pass,
failure, or blocker, report the result and wait before starting the next large
gate.

## Build

This project is built on the Windows BB10 node from:

```text
C:\bb10dev\BB10Browser
```

Mac-side source lives at:

```text
/Users/zerowoo6/blackberry/dev/BB10Browser
```

Use the normal BB10 Windows build helper for `package-debug`.

## JavaScriptCore Source Gate

After the native shell and GCC9 smoke pass, fetch the upstream WebKit source for
the first `JSCOnly` configure attempt:

```powershell
cd C:\bb10dev\BB10Browser
powershell -NoProfile -ExecutionPolicy Bypass -File tools\jsc\Fetch-WebKitSource.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File tools\jsc\Build-JSCHostImage.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File tools\jsc\Run-JSCConfigureProbe.ps1
```

When upstream WebKit `main` is too new for GCC 9.3, fetch a WPE WebKit release
tarball and point the same configure probe at it:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File tools\jsc\Fetch-WPEWebKitRelease.ps1 -Version 2.52.4
powershell -NoProfile -ExecutionPolicy Bypass -File tools\jsc\Run-JSCConfigureProbe.ps1 -WebKitSourceRel .bb10-build\wpewebkit\wpewebkit-2.52.4 -BuildRel .bb10-build\jsc-gcc9\configure-wpe-2.52.4
```

The source checkout and configure output stay under `.bb10-build/` and are not
committed to this project.

## WPE/WebCore Configure Gate

After the JSC build artifact is available, start the WPE configure dependency
gate:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File tools\wpe\Run-WPEConfigureProbe.ps1
```

The first WPE configure result on 2026-07-02 reached the QNX ARM32 toolchain
and stopped at missing Cairo. Build the first target dependency prefix with:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File tools\wpe\Run-WPECairoBuildProbe.ps1 -Jobs 4
```

Then rerun the WPE configure probe to expose the next dependency gate. See
`docs/WPE_GATE.md`.

After Cairo is found, the next expected dependency gate is Fontconfig/Freetype:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File tools\wpe\Run-WPEFontsBuildProbe.ps1 -Jobs 4
```

After Fontconfig/Freetype are found, build HarfBuzz and HarfBuzz-ICU:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File tools\wpe\Run-WPEHarfBuzzBuildProbe.ps1 -Jobs 4
```

After HarfBuzz is found, build the first required image codec dependency:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File tools\wpe\Run-WPEJPEGBuildProbe.ps1 -Jobs 4
```

After JPEG is found, rebuild the host image once for Meson support and build
LibEpoxy against the stock BB10 NDK EGL/GLES headers:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File tools\jsc\Build-JSCHostImage.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File tools\wpe\Run-WPELibEpoxyBuildProbe.ps1 -Jobs 4
```

After LibEpoxy is found, build the LibGcrypt/libgpg-error crypto dependency:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File tools\wpe\Run-WPEGcryptBuildProbe.ps1 -Jobs 4
```

As of 2026-07-02, WPE configure has progressed past LibGcrypt, LibXml2,
ZLIB/PNG, SQLite, WebP, and libwpe. It now stops at required LibSoup >= 2.54.0.
The current pre-LibSoup GLib probe is:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File tools\wpe\Run-WPEGLibBuildProbe.ps1 -Jobs 4
```

Current GLib status: libffi builds and GLib configures, but GLib compile stops
at `-Werror=format` missing-sentinel errors. Do not continue that probe without
explicit approval.
