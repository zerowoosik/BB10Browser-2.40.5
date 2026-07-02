# BB10Browser Porting Gates

This project follows the WPE/JSC-first plan. The current app is the native
Screen/EGL smoke shell; it is not yet a browser.

## Gate 1: Native Shell

Status target:

- Build a BB10 Core Native app.
- Create a Screen window with EGL and OpenGL ES 2.0.
- Render status text.
- Receive touch, move, release, keyboard, and navigator exit events.
- Avoid requiring `WIDTH` and `HEIGHT`; use display size fallback.

## Gate 2: JavaScriptCore

Status target:

- Build a QNX ARM32 `jsc` executable.
- Prefer LLInt/no-JIT first.
- Run `tools/jsc_smoke/es_smoke.js`.
- Record memory use and crash logs.

## Gate 3: WebCore/WPE Minimal

Status target:

- Build enough WebCore/WPE to load local HTML/CSS/JS.
- Keep WPEBackend-fdo as architecture reference only.
- Implement a QNX Screen/BPS/libscreen backend or WPEPlatform adapter.

Current status:

- WPE WebKit 2.40.5 configure reaches the WPE CMake path with QNX GCC 9.3 and
  the QNX-built ICU 66.1 prefix.
- Cairo >= 1.14.0 is cleared with QNX ARM pixman/cairo libraries in
  `.bb10-build/wpe-deps/qnx-arm`.
- Fontconfig >= 2.8.0 and Freetype >= 2.4.2 are cleared with QNX ARM
  expat/freetype/fontconfig libraries in `.bb10-build/wpe-deps/qnx-arm`.
- HarfBuzz >= 0.9.18 and HarfBuzz-ICU are cleared with QNX ARM HarfBuzz 2.7.4
  libraries in `.bb10-build/wpe-deps/qnx-arm`.
- JPEG is cleared with QNX ARM libjpeg-turbo 2.1.5.1 in
  `.bb10-build/wpe-deps/qnx-arm`.
- LibEpoxy >= 1.4.0 is cleared with QNX ARM libepoxy 1.5.10 in
  `.bb10-build/wpe-deps/qnx-arm`.
- The current missing target dependency is LibGcrypt >= 1.6.0 plus
  libgpg-error.
- `tools/wpe/Run-WPEGcryptBuildProbe.ps1` is the next dependency probe.

## Gate 4: Network

Status target:

- Load HTTPS pages.
- Validate certificate store behavior.
- Compare TLS/socket/file-path issues against `sw7ft/chromium-for-bb10` and
  BerryBrowser analysis without copying their binaries or packaged resources.

## Gate 5: Product Shell

Status target:

- Single tab.
- URL entry.
- Back, forward, reload.
- Mobile user agent.
- 720, 540, and 420 profiles.
- Constrained cache.

Media, YouTube, WebAudio, and video are intentionally separate after HTML and
HTTPS rendering work.
