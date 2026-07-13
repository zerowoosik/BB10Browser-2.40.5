# b119 control / Brotli A/B

## Measurement correction

`GATE6_WATERFALL.gapMs` is the time inside the resource span when no
`PerformanceResourceTiming` request was in flight. It is not CPU time. It may
contain JavaScript, parsing, style/layout/paint, GC, timers, dependency gaps and
IPC/scheduler waits.

b119 adds an explicitly named event-loop-delay probe. It samples at 250ms for
30 seconds, keeps only aggregate counters in the page, and emits summaries at
load-finished and load+10 seconds. The fields are:

- `eventLoopWindowMs`
- `eventLoopSamples`
- `eventLoopDelayed`
- `eventLoopDelayMs`
- `eventLoopMaxDelayMs`

These values show main-thread unresponsiveness, not process CPU utilization.
Actual UI/Web/Network process CPU still has to be sampled from QNX externally.

## Runtime configuration

The compiled profile name is `production-v1`. The app works with no external
configuration file. An optional file can be placed at:

```text
/accounts/1000/shared/misc/BB10browser/runtime.env
```

The parser is not a shell and never executes the file. It accepts only
`UPPERCASE_KEY=value` entries that correspond to configuration keys already
read by the app. For example:

```text
PROFILE=production-v1
SAFE_MODE=0
JSC_JIT=dfg
JSC_CONCURRENT_JIT=on
MAX_CONNECTIONS_PER_HOST=8
MAX_CONNECTIONS_TOTAL=32
MEMORY_RESOURCE_CACHE_MB=64
PAGE_CACHE=on
PERFORMANCE_PROBE=on
```

Precedence is: built-in safe profile when `SAFE_MODE=1`, shared `runtime.env`,
legacy shared `*.txt`, packaged `runtime.env`, packaged legacy `*.txt`, then
compiled defaults. Missing or malformed files therefore do not prevent launch.

The production defaults promote the current non-GPU control values: DFG and
concurrent JIT, network 8/32, 64MB memory resource cache, Page Cache on, WebKit
default UA, Korean preference, 150% page zoom, content/webfont filters on and
network/IPC trace off.

The GPU safety defaults remain conservative in code:

```text
upload band       128KB
upload drain      1MB
texture budget    64MB
minimum frame     50ms
GPU fence         4
```

Existing device overrides such as `512KB/64MB/160MB/33ms/fence4` remain valid
for continued soak testing, but are not promoted to recovery defaults yet.

## Startup and A/B packaging

With startup diagnostics off, b119 skips the temporary renderer/backend
create-destroy preflight. The real WebView creation remains the mandatory
backend validation.

The Brotli experiment rebuilds only Google Brotli 1.1.0 and libsoup 3.4.2. It
keeps the stable WebKit/JSC DSO byte-identical and verifies that HTTP/2
`libnghttp2` plus `libbrotlidec`/`libbrotlicommon` are all present. The build
uses a dedicated Docker named volume and mounts the 2.40.5 stable workspace
read-only; it must not access or stop any 2.44.4 container or volume.

Keep two artifacts for comparison:

```text
BB10Browser-b119-control-Device-Debug.bar
BB10Browser-b119-brotli-Device-Debug.bar
```

## Verified build artifacts (2026-07-13)

Both debug BARs were built on the Windows node with the stock BB10 packaging
toolchain. The Brotli runtime was built with `-j4` in the dedicated
`bb10browser-workspace-soup3-brotli-ab` named volume. No bind mount or 2.44.4
container/volume was used or modified.

```text
C:\bb10dev\BB10Browser\BB10Browser-b119-control-Device-Debug.bar
  size    42,687,701 bytes
  SHA-256 3AC0AA05EBFC6F637144EB556DB76F1EC138C57C867C9AAE53A48670DA38A892

C:\bb10dev\BB10Browser\BB10Browser-b119-brotli-Device-Debug.bar
  size    42,778,420 bytes
  SHA-256 0BE1932A31DDB33F1FA3E17CD72F7544FEA1F889A6B44F7E1EFA7F4259F77DB6
```

The packaged app binary and stripped WebKit DSO are byte-identical across the
two BARs:

```text
app binary SHA-256      D0DA2DF05FB6EAA65E314695316A096C688A8853AA018DDA87293C37CF670B08
libWPEWebKit SHA-256    DD0DB08786B273F49517368D7F87B0E42D5F1F72430B12BFC0A3BEBDB5C35A4F
```

Only the experimental runtime changes Soup and adds the Brotli decoder:

```text
control libsoup SHA-256 940AB33672F085DCB3AFB1CBB93C2F13E850E1BF0047BEF4B7161646E1919115
Brotli  libsoup SHA-256 28AA4C6F81F770A86D4AD247AB0F401C19FF21FAFA66083716B3269C7F90699C
added DSOs                libbrotlidec.so.1, libbrotlicommon.so.1
```

This makes the pair a controlled Brotli A/B: the application, JSC/WebKit and
all app settings are identical. Install and test only one BAR at a time.
