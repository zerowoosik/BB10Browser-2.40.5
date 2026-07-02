# Gate 2 Runtime Smoke Report and Next Plan

Date: 2026-07-02

This note records the Gate 2 runtime smoke attempt only. No Gate 3 GLib,
LibSoup, WPE, or WebCore build was continued after this check.

## Scope

Requested scope:

- Run only the Gate 2 JavaScriptCore runtime smoke on the connected BB10 device.
- Report the result.
- Stop before Gate 3.
- Leave a handoff document for the next plan covering Gate 3, Gate 4, and Gate 5.

## Current Gate 2 Result

Gate 2 is split into two parts:

- Build half: passed.
- Device runtime smoke: blocked before `jsc` could execute.

The build half remains valid: the project has produced QNX ARM32
JavaScriptCore artifacts from WPE WebKit 2.40.5 with GCC 9.3.

The device runtime smoke did not prove JavaScriptCore runtime execution. The
connected device accepted SSH and file copy, but BB10 refused to execute copied
ELF files from writable locations with `Operation not permitted`.

## Runtime Smoke Evidence

The first direct smoke command was:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File `
  C:\bb10dev\BB10Browser\tools\jsc\Run-JSCDeviceSmoke.ps1
```

Observed result:

```text
Checking BB10 device SSH: root@169.254.0.1
DEVICE_SSH_OK
QNX BLACKBERRY-2DEB 8.0.0 2018/02/21-10:54:19EST MSM8960_V3.2.1.1_N_CLASSICROW_Rev:11 armle
Copying runtime bundle ... qnx-arm-jsc-smoke.tar.gz ... 100%
Running JSC smoke on BB10...
tar (child): gzip: Cannot exec: No such file or directory
JSC device smoke failed with exit code 2
```

Interpretation: the device does not provide a usable `gzip` executable for
`tar -xzf`, so the gzip-compressed bundle path is not portable enough for this
device.

A plain tar fallback was then tried without touching Gate 3. The plain tar
copied successfully:

```text
qnx-arm-jsc-smoke.tar ... 42265 kB ... 100%
```

The first plain tar extraction attempt reached the bundle but failed at script
execution:

```text
sh: ./run-jsc-smoke.sh: cannot execute - Permission denied
```

After chmod and extraction under `/var/tmp`, direct script and direct binary
execution were both rejected:

```text
sh: ./run-jsc-smoke.sh: Operation not permitted
sh: ./bin/jsc: Operation not permitted
```

To isolate this from JSC, `/bin/echo` was copied to writable paths and executed:

```text
EXEC_POLICY_CHECK
sh: /var/tmp/echo_test: Operation not permitted
VAR_TMP_RC=
sh: /root/echo_test: Operation not permitted
ROOT_RC=
```

Interpretation: this is not a JavaScriptCore crash and not an ELF architecture
error. The rooted BB10 environment is blocking execution of copied ELF files
from writable locations. A runtime smoke that uses root SCP into shared or temp
folders is therefore not a valid proof path for native ELF execution.

## Artifacts

Windows build artifacts:

```text
C:\bb10dev\BB10Browser\.bb10-build\jsc-gcc9\configure-wpe-2.40.5\bin\jsc
C:\bb10dev\BB10Browser\.bb10-build\jsc-gcc9\configure-wpe-2.40.5\lib\libJavaScriptCore.so.1.0.0
C:\bb10dev\BB10Browser\.bb10-build\icu\qnx-arm-icu-66_1
```

Runtime bundle artifacts:

```text
C:\bb10dev\BB10Browser\.bb10-build\jsc-runtime\qnx-arm-jsc-smoke
C:\bb10dev\BB10Browser\.bb10-build\jsc-runtime\qnx-arm-jsc-smoke.tar.gz
C:\bb10dev\BB10Browser\.bb10-build\jsc-runtime\qnx-arm-jsc-smoke.tar
```

Device-side copied files:

```text
/accounts/1000/shared/misc/BB10Browser/qnx-arm-jsc-smoke.tar.gz
/accounts/1000/shared/misc/BB10Browser/qnx-arm-jsc-smoke.tar
/var/tmp/BB10Browser-jsc-smoke/qnx-arm-jsc-smoke
```

The copied device files are useful for inspection, but not for final runtime
proof because the device refuses to execute copied ELF files from those paths.

## Required Gate 2 Follow-Up

Before treating Gate 2 as fully passed, change the runtime proof strategy:

1. Package the JSC smoke as a Core Native BAR or as a helper inside the existing
   BB10Browser native app package.
2. Install it through the normal BB10/rooted BAR install flow so the executable
   lands under the application package/native execution context.
3. Run `jsc` from that installed app/native context, not from `/accounts`,
   `/var/tmp`, or `/root`.
4. Capture stdout, exit code, and device logs.
5. Then decide whether Gate 2 is pass, fail, or needs another packaging fix.

This should be the next small plan before returning to Gate 3. It is still
Gate 2 work, not WPE/WebCore work.

## Gate 3 Recommendation

Gate 3 should not resume until the Gate 2 runtime proof is resolved or the user
explicitly accepts build-only JSC evidence as enough to continue.

When Gate 3 resumes, continue from the current GLib/GIO pre-gate:

1. Patch or configure GLib 2.74.7 so QNX GCC 9.3 does not treat the sentinel
   format warnings as fatal.
2. Re-run only:

   ```powershell
   powershell -NoProfile -ExecutionPolicy Bypass -File `
     C:\bb10dev\BB10Browser\tools\wpe\Run-WPEGLibBuildProbe.ps1 -Jobs 4
   ```

3. Stop and report when GLib/GIO passes or reaches the next clear blocker.
4. Only after approval, move to libsoup2.
5. After libsoup2, re-run the WPE WebKit 2.40.5 configure probe to expose the
   next real dependency.

The current known Gate 3 blocker is:

```text
glib/gcharset.c: error: missing sentinel in function call [-Werror=format=]
glib/gbookmarkfile.c: error: missing sentinel in function call [-Werror=format=]
```

## Gate 4 Recommendation

Gate 4 should be network-only after local HTML rendering is proven:

1. Validate TLS/certificate store behavior with WPE/libsoup.
2. Compare QNX-specific socket, path, certificate, and thread/process issues
   against `sw7ft/chromium-for-bb10` and the local BerryBrowser analysis.
3. Do not copy Chromium/BerryBrowser binaries, resources, or packaged assets.
4. Treat Chromium only as evidence for QNX-specific HTTPS/cert integration.
5. Keep HTTP/2 optional until HTTPS page load works reliably.

Gate 4 should end at a clear pass/fail point: HTTPS page loaded, certificate
validated or explicitly bypassed for a controlled test, and failure mode logged.

## Gate 5 Recommendation

Gate 5 should be product shell work only after local render and HTTPS are both
working:

1. Single tab.
2. URL input.
3. Back, forward, reload.
4. Mobile user agent.
5. 720, 540, and 420 display profiles.
6. Cache limit.
7. Basic error page.

Media, WebAudio, video, and YouTube should remain outside the first Gate 5 pass.
They should be separate network/media gates after the minimal browser shell is
usable.

## Stop Point

Work stops here. The next recommended action is a new, narrow Gate 2 runtime
packaging plan:

```text
Build/install a Core Native JSC smoke BAR, run JSC from the installed app/native
context, capture output/logs, and then decide whether Gate 3 may resume.
```

