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

This uses the existing `sw7ft/bb10-gcc9:latest` Docker image and the
`bb10-gcc9-work` volume. It configures only the `JSCOnly` port with JIT disabled
first. The probe prefers Ninja when available and falls back to `Unix Makefiles`
when the GCC9 container does not include `ninja`:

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

## Why This Is Not Yet The Browser

Passing this gate means only that the WebKit source and GCC9/QNX CMake toolchain
can begin talking to each other. The browser still needs:

- QNX ARM32 `jsc` ELF build.
- `jsc` execution on a BB10 device.
- WebCore/WPE minimal rendering.
- QNX Screen/BPS/libscreen WPE backend or WPEPlatform adapter.
- HTTPS/cert/socket behavior, compared against Chromium/BerryBrowser evidence.
