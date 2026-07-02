# BB10Browser Porting Gates

This project follows the WPE/JSC-first plan. The current app is the native
Screen/EGL smoke shell; it is not yet a browser.

Gate work is now approval-based. After a gate or probe reaches a clear
pass/fail point, stop and report before starting the next gate or large
dependency probe.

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

Current status:

- Passed on device through the installed Core Native app package.
- The app loaded `app/native/lib/libJavaScriptCore.so.1`, resolved the JSC C
  API, created a JS context, and evaluated the modern JS smoke.
- Device log evidence: `JSC_SMOKE_OK: JSC_SMOKE_OK values=6 bigint=42`.

## Gate 3: WebCore/WPE Minimal

Status target:

- Build enough WebCore/WPE to load local HTML/CSS/JS.
- Keep WPEBackend-fdo as architecture reference only.
- Implement a QNX Screen/BPS/libscreen backend or WPEPlatform adapter.

Current status:

- WPE WebKit 2.40.5 configure reaches the WPE CMake path with QNX GCC 9.3 and
  the QNX-built ICU 66.1 prefix.
- Cairo, Fontconfig, Freetype, HarfBuzz, JPEG, LibEpoxy, LibGcrypt, LibXml2,
  ZLIB, PNG, SQLite, WebP, Unifdef, and libwpe are cleared from
  `.bb10-build/wpe-deps/qnx-arm`.
- WPE configure now stops at LibSoup >= 2.54.0.
- The GLib pre-gate has partially progressed: libffi builds, GLib configure
  succeeds, pcre2 fallback compiles past the QNX `UINT*_MAX` blocker, and the
  QNX-only format warning relaxation moves the build past the old 118/566
  sentinel stop.
- Current Gate 3A checkpoint: GLib 2.74.7 now stops at 131/566 in
  `glib/ghmac.c` because QNX GCC9 treats `g_alloca0(block_size)` as
  `-Werror=nonnull`.
- The next approved action is to decide whether to relax `-Werror=nonnull` for
  QNX GLib or patch the specific GLib allocation macro/callsite.
- Do not start libsoup or the next large WPE probe until GLib/GIO reaches a
  clear pass or blocker and is reported.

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
