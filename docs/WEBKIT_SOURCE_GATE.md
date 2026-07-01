# WebKit Source Gate

This gate moves `BB10Browser` from a local GCC9 smoke binary toward a real
JavaScriptCore build attempt.

The WebKit checkout is intentionally kept outside Git:

```text
C:\bb10dev\BB10Browser\.bb10-build\webkit\WebKit
```

That keeps this project as BB10-specific glue and smoke tooling, not a forked
copy of WebKit.

## Official Source Shape

The first source target is the upstream WebKit tree. JavaScriptCore lives under:

```text
Source/JavaScriptCore
```

For this project the first useful WebKit port target is `JSCOnly`, because it
lets us test JavaScriptCore without pulling in WebCore, WPE, media, and
networking at the same time. WPE remains the next browser-engine target after
JSC compiles and runs.

## Fetch Source

From the Windows build node:

```powershell
cd C:\bb10dev\BB10Browser
powershell -NoProfile -ExecutionPolicy Bypass -File tools\jsc\Fetch-WebKitSource.ps1
```

The default fetch is a sparse, blobless checkout containing the JSC-oriented
paths needed for the first configure attempt:

```text
CMakeLists.txt
Source/JavaScriptCore
Source/WTF
Source/bmalloc
Source/cmake
Tools/Scripts
Tools/jsc
JSTests/stress
```

If the sparse checkout turns out to hide a required CMake dependency, rerun with
`-FullCheckout` or widen the sparse path list before judging WebKit too hard to
use.

For WPE feasibility, prefer official WPE WebKit release tarballs once upstream
`main` is proven too new for the available compiler:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File tools\jsc\Fetch-WPEWebKitRelease.ps1 -Version 2.52.4
powershell -NoProfile -ExecutionPolicy Bypass -File tools\jsc\Run-JSCConfigureProbe.ps1 `
  -WebKitSourceRel .bb10-build\wpewebkit\wpewebkit-2.52.4 `
  -BuildRel .bb10-build\jsc-gcc9\configure-wpe-2.52.4
```

Older WPE WebKit releases can be tested the same way by changing `-Version`.
To avoid extracting every large release tree just to check compiler policy, run:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File tools\jsc\Probe-WPEReleaseCompilerPolicy.ps1
```

Current result: WPE WebKit `2.40.5` is the newest checked release whose compiler
policy accepts GCC `9.3`. Newer checked releases require GCC `10.2`, `11.2`, or
`12.2`.

After `2.40.5` configure succeeds, build `jsc` with:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File tools\jsc\Run-JSCBuildProbe.ps1
```

## Configure Probe

After the source checkout exists, run:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File tools\jsc\Run-JSCConfigureProbe.ps1
```

If configure stops before WebKit logic because the GCC9 container lacks modern
host tools, inspect the container with:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File tools\jsc\Run-JSCHostToolsProbe.ps1
```

The raw `sw7ft/bb10-gcc9:latest` image is useful for the QNX GCC9 toolchain but
is based on Ubuntu 16.04 and has CMake `3.5.1`. Current WebKit requires CMake
`3.20` or newer. Build the project-local host-tools image before the real
configure attempt:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File tools\jsc\Build-JSCHostImage.ps1
```

The configure probe defaults to `bb10browser-jsc-host:22.04` and still mounts
the existing `bb10-gcc9-work` volume for the QNX compiler/sysroot. It configures
only the `JSCOnly` port with JIT disabled first:

```text
PORT=JSCOnly
ENABLE_JIT=OFF
ENABLE_FTL_JIT=OFF
ENABLE_C_LOOP=ON
ENABLE_WEBASSEMBLY=OFF
```

Expected outcome for the first run is either:

- CMake configure succeeds, which opens the next step: build the `jsc` target.
- CMake reports missing host tools or WebKit dependencies, which becomes the
  next patch list.
- CMake rejects QNX/compiler/platform assumptions, which identifies the first
  WebKit-side portability patch area.

If current WebKit rejects GCC 9.3, inspect whether a QNX Clang compiler is
already present before moving to an older WebKit baseline:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File tools\jsc\Run-QNXToolchainProbe.ps1
```

## Why This Is Not Yet The Browser

Passing this gate means only that the WebKit source and GCC9/QNX CMake toolchain
can begin talking to each other. The browser still needs:

- QNX ARM32 `jsc` ELF build.
- `jsc` execution on a BB10 device.
- WebCore/WPE minimal rendering.
- QNX Screen/BPS/libscreen WPE backend or WPEPlatform adapter.
- HTTPS/cert/socket behavior, compared against Chromium/BerryBrowser evidence.
