# Gate 3A GLib Checkpoint

Date: 2026-07-03

## Scope

This checkpoint resumed Gate 3 after the installed-app JavaScriptCore smoke
passed. It did not start libsoup2, WPE/WebCore, network, media, or product
shell work.

Command:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File `
  C:\bb10dev\BB10Browser\tools\wpe\Run-WPEGLibBuildProbe.ps1 -Jobs 4
```

## Changes Applied

- The Core Native shell no longer cycles the displayed porting gate on touch.
  Touch events remain logged only as input diagnostics.
- The debug package build id was bumped to `3`.
- The GLib probe now applies a QNX-only warning policy relaxation for
  `-Werror=format`.
- The GLib warning patch search is restricted to build helper files so broken
  links or documentation files inside the GLib source tree do not fail the
  probe before Meson starts.

## Gate 2 Package Regression

The updated debug BAR built successfully:

```text
BB10Browser-Device-Debug.bar
Package created
Build completed successfully
```

Rooted reinstall was attempted but not completed because the Windows build node
could not connect to the device SSH endpoint:

```text
PSCP: Network error: Connection timed out
PLINK: Network error: Connection timed out
Test-NetConnection: TCP connect to 169.254.0.1:22 failed
```

The earlier installed-app JSC smoke result remains the Gate 2 pass evidence:

```text
JSC_SMOKE_OK: JSC_SMOKE_OK values=6 bigint=42
```

## GLib Result

The previous GLib blocker was cleared. The old fatal errors are now warnings:

```text
glib/gcharset.c: warning: missing sentinel in function call [-Wformat=]
glib/gbookmarkfile.c: warning: missing sentinel in function call [-Wformat=]
```

The build reached Ninja target `131/566` and stopped at a new clear blocker:

```text
FAILED: glib/libglib-2.0.so.0.7400.7.p/ghmac.c.o
glib/galloca.h:114:48: error: null argument where non-null required
glib/ghmac.c:135:12: note: in expansion of macro 'g_alloca0'
cc1: some warnings being treated as errors
```

The failed expression is:

```c
buffer = g_alloca0 (block_size);
```

QNX GCC9 sees the `g_alloca0()` macro's zero-size branch as a possible null
argument to `memset()` and promotes the diagnostic through GLib's warning
policy.

## Current Decision

Gate 3A remains blocked in GLib. Do not start libsoup2 yet.

The next candidate patch should be one of:

1. Add QNX-only `-Wno-error=nonnull` to the GLib cross-file compiler flags.
2. Patch the specific GLib allocation macro or `ghmac.c` callsite so GCC9 no
   longer sees a possible null argument to `memset()`.

The first option is smaller and keeps source changes lower. The second option
is more precise but risks changing GLib internals. Either way, rerun only the
GLib probe and stop again at pass or the next clear blocker.
