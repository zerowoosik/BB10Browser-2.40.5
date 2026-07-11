# BB10Browser

Native BlackBerry 10 single-tab browser using WPE WebKit 2.40.5 on QNX ARMv7.

Current product baseline is b88:

- real JavaScriptCore baseline+DFG JIT;
- 720x640 native WebKit surface on the 720x720 panel;
- QNX Screen/EGL/GLES2 compositor;
- touch scrolling and single-tab link routing;
- RAM child logs and buffered flash crash log;
- stability-oriented cache and GPU controls.

## Workspace

```text
Mac source:    /Users/zerowoo6/blackberry/dev/BB10Browser
Windows build: C:\bb10dev\BB10Browser
Device SSH:    root@169.254.0.1
```

The Mac is the source workspace. BB10 compilation, packaging, Docker and device
access run on the Windows node. WebKit builds use Docker named volumes; do not
bind-mount the WebKit source tree from Windows.

## Build

For an app-only change, reuse the exported WPE runtime on Windows:

```powershell
cd C:\bb10dev\BB10Browser
make.exe package-wpe-smoke
```

For a real WPE/JIT rebuild:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass `
  -File C:\bb10dev\BB10Browser\tools\wpe\Run-WPE2405JITBuildNoBind.ps1
```

The JIT pipeline must finish with:

```text
JIT_BINARY_VERIFY
CACHEFLUSH_SOURCE_VERIFY qnx_msync=present
WPE_2405_JIT_BUILD_OK
WPE_2405_JIT_EXPORT_OK
```

`package-debug` and `package-dev` both produce the WPE product BAR. Release
packaging also uses the WPE runtime; the obsolete standalone-JSC product path
has been removed.

## Documentation

- `docs/CODEX_HANDOFF_B88_20260711.md`: current version, settings, verified
  runtime results and next work.
- `docs/CODEX_HANDOFF.md`: full landmine map, folder map and base runbook.
- `docs/PORTING_GATES.md`: port-wide technical gates.
- `docs/JSC_GATE.md`, `docs/WPE_GATE.md`, `docs/WEBKIT_SOURCE_GATE.md`:
  retained low-level porting references.

Read the latest handoff before changing JIT, cache, texture upload, fence,
logging, process lifecycle or device operations.

## Safety

- Never use device address `169.254.0.2`; only `169.254.0.1` is valid.
- Do not remotely stop, launch or reboot the app/phone. Ask the user.
- Do not install while BB10Browser or WPE child processes are running.
- Do not restore Linux ARM cache-flush syscalls; QNX JIT requires the msync
  cache-flush patch.
- Do not use EGL fence sync or timestamp-query paths on Adreno 225.
