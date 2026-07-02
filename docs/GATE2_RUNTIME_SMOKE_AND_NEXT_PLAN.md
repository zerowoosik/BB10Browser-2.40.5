# Gate 2 Runtime Smoke Report and Next Plan

Date: 2026-07-03

This note records Gate 2 runtime smoke status and the Gate 3 handoff. The
initial direct copied-ELF smoke was blocked by BB10 execution policy, but the
follow-up app-packaged runtime smoke has now passed.

## Scope

Requested scope:

- Run only the Gate 2 JavaScriptCore runtime smoke on the connected BB10 device.
- Report the result.
- Stop before Gate 3.
- Leave a handoff document for the next plan covering Gate 3, Gate 4, and Gate 5.

## Current Gate 2 Result

Gate 2 is passed.

The build half remains valid: the project produced QNX ARM32 JavaScriptCore
artifacts from WPE WebKit 2.40.5 with GCC 9.3.

The runtime half is now proven through the installed Core Native app package.
The app loads the packaged `libJavaScriptCore.so.1`, resolves the JSC C API,
creates a JavaScript context, evaluates modern JavaScript syntax, and receives
the expected result.

Verified device log:

```text
jsc dlopen candidate=libJavaScriptCore.so.1
jsc dlopen ok candidate=libJavaScriptCore.so.1
jsc symbols resolved
jsc evaluate returned result=11135568 exception=0
JSC_SMOKE_OK: JSC_SMOKE_OK values=6 bigint=42
jsc smoke end ok=1
```

The app-packaged proof is the valid Gate 2 runtime proof. The copied-ELF proof
below remains useful only as evidence of BB10 writable-path execution policy.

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

## Gate 2 Closeout

The required follow-up was completed by packaging the smoke into the existing
Core Native app. Gate 3 may resume from the GLib/GIO pre-gate.

The app UI should keep Gate 2 fixed instead of cycling porting gates on touch;
touch events are only diagnostic input evidence.

Follow-up package status on 2026-07-03:

```text
BB10Browser-Device-Debug.bar built successfully with buildId 3.
Rooted reinstall was attempted, but Windows could not reach root@169.254.0.1:22.
PLINK/PSCP result: Network error: Connection timed out.
Test-NetConnection result: TCP connect to 169.254.0.1:22 failed.
```

This does not revoke the earlier Gate 2 pass. It only means the latest UI
cleanup package was not reinstalled during this checkpoint because the rooted
device SSH path was unavailable.

## Gate 3 Recommendation

Continue from the current GLib/GIO pre-gate:

1. Patch or configure GLib 2.74.7 so QNX GCC 9.3 does not treat the sentinel
   format warnings as fatal.
2. Re-run only:

   ```powershell
   powershell -NoProfile -ExecutionPolicy Bypass -File `
     C:\bb10dev\BB10Browser\tools\wpe\Run-WPEGLibBuildProbe.ps1 -Jobs 4
   ```

3. Stop and report when GLib/GIO passes or reaches the next clear blocker.
4. Only after GLib/GIO passes, move to libsoup2.
5. After libsoup2, re-run the WPE WebKit 2.40.5 configure probe to expose the
   next real dependency.

The previous Gate 3 blocker was cleared:

```text
glib/gcharset.c: warning: missing sentinel in function call [-Wformat=]
glib/gbookmarkfile.c: warning: missing sentinel in function call [-Wformat=]
```

The current known Gate 3A blocker is:

```text
glib/ghmac.c:135:12: in expansion of macro 'g_alloca0'
glib/galloca.h:114:48: error: null argument where non-null required
cc1: some warnings being treated as errors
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

Work stops at the next Gate 3 checkpoint. The immediate command is:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File `
  C:\bb10dev\BB10Browser\tools\wpe\Run-WPEGLibBuildProbe.ps1 -Jobs 4
```
