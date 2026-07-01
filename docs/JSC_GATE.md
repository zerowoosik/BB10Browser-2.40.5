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

## JSC Build Defaults

Use these defaults for the first real JavaScriptCore attempt:

- Disable JIT first; target LLInt/no-JIT.
- Use GCC 9.3 Docker for C++17 and libstdc++.
- Keep the stock BB10 NDK path for the small Core Native BAR shell.
- Treat QNX ARM `std::string::find*` behavior as suspicious; prefer explicit
  loops in platform glue until proven safe.
- Do not copy Chromium or BerryBrowser binaries/resources into this project.

## First Real JSC Source Attempt

When WebKit source is available, add a project-local build wrapper that points
to that checkout rather than vendoring WebKit into this repository. The wrapper
should build only JavaScriptCore first and run:

```text
tools/jsc_smoke/es_smoke.js
```

Passing this smoke does not complete the browser. It only allows the project to
advance to WebCore/WPE minimal rendering.
