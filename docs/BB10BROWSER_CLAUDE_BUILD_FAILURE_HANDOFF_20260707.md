# BB10Browser WPE 2.40.5 build failure handoff for Claude

Date: 2026-07-07

This document is a handoff for continuing BB10Browser WPE/WebKit work after a failed long Docker build attempt. It is written for another AI agent, so it includes the current state, why the problem was not solved, what not to repeat, and the safest next sequence.

## TL;DR

- The immediate blocker is not a confirmed WebKit source compile error. The build failed to reach a verifiable conclusion because Docker Desktop / WSL became unstable during a long WPE WebKit 2.40.5 build.
- The 2.40.5 build and the 2.42.5 build appear to have interfered at the Docker Desktop/WSL resource/control-plane level. Do not run both large WebKit builds concurrently.
- The previous build did not produce a new usable BAR. The latest observed `BB10Browser-Device-Debug.bar` on Windows was older, from `2026-07-07 17:53:50`.
- `WPE_MINIMAL_BUILD_OK` was not observed in the latest relevant logs.
- The 2.40.5 container was later removed as part of cleanup, but the named volumes and images were intentionally not removed.
- Remaining containers after cleanup were only the 2.42.5 ones:
  - `bb10browser-wpe-minimal-build-2425-codex`
  - `bb10browser-wpe-minimal-build-2425`
- Do not touch 2.42.5 containers or volumes unless the user explicitly asks.

## Project paths

Mac source:

```text
/Users/zerowoo6/blackberry/dev/BB10Browser
```

Windows build path:

```text
C:\bb10dev\BB10Browser
```

Windows SSH target currently used in this session:

```text
WOOSIK@192.168.0.9
```

SSH key:

```text
/Users/zerowoo6/blackberry/dev/bb10_build_ed25519
```

BB10 device USB root SSH path, when needed later:

```text
root@169.254.0.1
C:\bb10dev\bb10ssh\private.ppk
```

## What was being attempted

The active line of work was WPE WebKit `2.40.5` for BB10/QNX ARM using the GCC 9.3 Docker toolchain. The goal was to build patched WPE/WebKit, generate the runtime bundle, then package a BAR with:

```powershell
make package-wpe-smoke
```

The test app is currently not a full browser shell. It is a diagnostic local WebKit load smoke:

```text
main.c: APP_VERSION "0.1.11-local-file-uri-smoke"
main.c: WPE_LOCAL_FILE_URI_SMOKE_ONLY 1
bar-descriptor.xml: buildId 23
```

The runtime test target was local `file://` HTML first, not Naver. Do not jump back to `m.naver.com` until local WebKit page-load process launch is stable.

## WebKit/runtime issue that was being investigated

Before the Docker instability, the runtime evidence pointed to a WebKit process-launch path problem:

- WebView creation had reached the point where the app could create WPE/WebKit objects.
- Local HTML / local `file://` page load still crashed around page-load start.
- Logs previously showed local file URI load starting and then app aborting with `CRASH_SIGNAL signal=6`.
- The working hypothesis was that the BB10 libwpe backend exposed enough provider state for WebKit to try `ProcessProviderLibWPE`, but the BB10 backend did not implement a usable process-provider launch path.
- In WebKit 2.40.5, that path can hit `g_error()` when child process spawning fails, which aborts the UI process instead of leaving a recoverable diagnostic.

Patch already committed on the Mac side:

```text
da8f4f2 Disable libwpe process provider on QNX
```

Later commits visible on Mac at the time of this handoff:

```text
76ebefb Patch StyleProperties iterator comparison for GCC9
65dc829 Avoid retouching GCC9 shim headers
6233d11 Patch CSS value iterator comparison for GCC9
da8f4f2 Disable libwpe process provider on QNX
fdbfed5 Patch ScriptBuffer comparison for GCC9
f3f6b56 Add local file URI WebKit smoke
f0fa381 Add local HTML load smoke mode
```

Important: these patches still need to be proven by a successful WPE/WebKit build, runtime bundle, BAR package, install, and local file URI runtime test. The Docker failure happened before that proof.

## What went wrong during the build

The attempted 2.40.5 build used a named-volume/no-bind strategy:

```text
Container: bb10browser-wpe-minimal-build-2405
Workspace volume: bb10browser-workspace-2405-nobind
Toolchain volume: bb10-gcc9-work
```

The build initially progressed through WebCore compilation. One observed no-bind container log stream reached approximately:

```text
[267/525]
```

There was also a host-visible log:

```text
C:\bb10dev\BB10Browser\.bb10-build\logs\wpe-minimal-build-20260707-191829.log
```

That host log ended without success around:

```text
[85/561]
```

Neither stream showed:

```text
WPE_MINIMAL_BUILD_OK
```

The Docker/WSL failure symptoms were:

```text
request returned 500 Internal Server Error for ... /containers/json
request returned 500 Internal Server Error for ... /version
failed to connect to the docker API at npipe:////./pipe/dockerDesktopLinuxEngine
Wsl/Service/0x8007274c
```

During the bad state, Windows `vmmem` showed very high CPU, often around 600-700% processor time, while Docker API and WSL exec were unavailable or unstable. This made it impossible to know whether the build was genuinely compiling, stuck, or spinning in a bad Docker/WSL state.

Eventually Docker Desktop recovered enough to show both 2.40.5 and 2.42.5 build containers as `Exited`, including:

```text
bb10browser-wpe-minimal-build-2405        Exited (255)
bb10browser-wpe-minimal-build-2425-codex  Exited (255)
bb10browser-wpe-minimal-build-2425        Exited (1)
```

The 2.40.5 container and other stale non-2425 containers were removed later. The 2.42.5 containers were intentionally preserved because the user had previously said not to touch 2.42.5 work.

## Why this was not solved

The failure was not resolved because the execution environment lost reliable control while the build was still incomplete:

1. Docker API failed, so `docker logs`, `docker ps`, and `docker stop` became unreliable.
2. WSL exec failed, so the container could not be inspected from inside the Docker VM.
3. The build did not emit `WPE_MINIMAL_BUILD_OK`.
4. No new runtime bundle was produced.
5. No new BAR was produced after this build attempt.
6. The user had a separate 2.42.5 effort underway, so a global `wsl --shutdown` / Docker Desktop reset was not safe to do without explicit approval.

The correct conclusion is:

```text
The next WebKit runtime hypothesis is still unproven. The current blocker is build infrastructure instability, not a confirmed final WebKit source blocker.
```

## Bind mount warning

Do not put the WPE/WebKit source and build tree on a Docker Desktop host bind mount.

Bad pattern:

```powershell
-v C:\bb10dev\BB10Browser:/workspace
```

Why this is bad:

- Docker Desktop bind mounts on Windows/macOS are much slower for WebKit-scale builds.
- WebKit reads and writes a huge number of small files.
- Ninja dependency scanning and generated-source churn become painfully slow.
- Timestamp skew or retouching can make Ninja rebuild too much.
- Long bind-mounted builds increase the chance of Docker Desktop/WSL instability.

Required pattern:

```text
/workspace must be a Docker named volume
```

For 2.40.5, prefer:

```text
bb10browser-workspace-2405-nobind:/workspace
bb10-gcc9-work:/work
```

Host bind mounts may be used only for narrow purposes:

- initial source sync into the named volume,
- read-only project sync,
- optional host log mirroring,
- copying final artifacts out.

They must not be the actual WPE/WebKit build directory.

Also avoid `--rm` for long builds. Preserve the container until logs and status are captured. If the container must be removed later, make sure logs are already copied to:

```text
C:\bb10dev\BB10Browser\.bb10-build\logs
```

## Commands to start by checking

Check Docker health:

```powershell
$env:DOCKER_API_VERSION='1.43'
$d='C:\Program Files\Docker\Docker\resources\bin\docker.exe'
& $d --context desktop-linux ps -a --format 'table {{.ID}}\t{{.Names}}\t{{.Status}}\t{{.Image}}'
wsl.exe -l -v
```

If Docker client `1.54` gives API 500 errors, try:

```powershell
$env:DOCKER_API_VERSION='1.43'
```

Check Windows host artifacts:

```powershell
Get-ChildItem C:\bb10dev\BB10Browser -Filter '*.bar' |
  Sort-Object LastWriteTime -Descending |
  Select-Object -First 5 Name,Length,LastWriteTime

Get-ChildItem C:\bb10dev\BB10Browser\.bb10-build\logs -File |
  Sort-Object LastWriteTime -Descending |
  Select-Object -First 10 Name,Length,LastWriteTime
```

Check whether any latest log actually reached success:

```powershell
Select-String -Path C:\bb10dev\BB10Browser\.bb10-build\logs\*.log -Pattern 'WPE_MINIMAL_BUILD_OK' |
  Select-Object -Last 20
```

## Recommended safe recovery sequence

1. Ensure no 2.42.5 work is active or get explicit user approval before touching it.
2. Do not remove volumes.
3. Confirm these important volumes exist:

```powershell
$env:DOCKER_API_VERSION='1.43'
$d='C:\Program Files\Docker\Docker\resources\bin\docker.exe'
& $d --context desktop-linux volume ls --format 'table {{.Name}}' |
  Select-String 'bb10browser|bb10-gcc9'
```

4. Use the 2.40.5 no-bind resume script:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass `
  -File C:\bb10dev\BB10Browser\tools\wpe\Run-WPEMinimalBuildProbeDetachedNoBindResume.ps1 `
  -ProjectPath C:\bb10dev\BB10Browser `
  -Jobs 4 `
  -ContainerName bb10browser-wpe-minimal-build-2405 `
  -WorkspaceVolumeName bb10browser-workspace-2405-nobind
```

Use `-Jobs 4` first. The previous `-Jobs 6` attempt pushed WSL/Docker hard and coincided with Docker Desktop instability. Only increase after the environment is stable.

5. Monitor with small log tails. Avoid huge `docker logs --tail 7000` calls:

```powershell
$env:DOCKER_API_VERSION='1.43'
$d='C:\Program Files\Docker\Docker\resources\bin\docker.exe'
& $d --context desktop-linux logs --tail 120 bb10browser-wpe-minimal-build-2405
```

6. If the build succeeds, prove it with:

```text
WPE_MINIMAL_BUILD_OK
```

7. Then generate the runtime bundle. Important: the default `Run-WPERuntimeBundle.ps1` volume is not the 2.40.5 no-bind volume. Pass the workspace volume explicitly:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass `
  -File C:\bb10dev\BB10Browser\tools\wpe\Run-WPERuntimeBundle.ps1 `
  -ProjectPath C:\bb10dev\BB10Browser `
  -WorkspaceVolume bb10browser-workspace-2405-nobind `
  -ContainerName bb10browser-wpe-runtime-bundle-2405
```

8. Then build the BAR:

```powershell
cd C:\bb10dev\BB10Browser
make package-wpe-smoke
```

9. Verify the BAR timestamp and size:

```powershell
Get-Item C:\bb10dev\BB10Browser\BB10Browser-Device-Debug.bar |
  Select-Object Name,Length,LastWriteTime
```

Only after that should the device install/runtime loop resume.

## Things not to do

- Do not use a bind mount as `/workspace` for WebKit builds.
- Do not run 2.40.5 and 2.42.5 large WebKit builds at the same time.
- Do not remove Docker volumes unless the user explicitly says to.
- Do not run `docker system prune -a`.
- Do not touch containers or volumes with `2425` in the name unless the user explicitly approves.
- Do not switch the app back to Naver testing before local `file://` WebKit load is stable.
- Do not treat an old BAR timestamp as success.
- Do not call the runtime patch solved until a newly built BAR proves local file URI load no longer aborts.

## Current cleanup state

After cleanup, 29 stopped non-2425 containers were removed.

Remaining containers were:

```text
bb10browser-wpe-minimal-build-2425-codex   Exited (255)
bb10browser-wpe-minimal-build-2425         Exited (1)
```

Volumes and images were not removed.

## Recommended Claude objective

The next agent should not try to debug Naver first. The correct objective is:

```text
Recover a stable Docker named-volume 2.40.5 build environment, complete WPE_MINIMAL_BUILD_OK, generate the WPE runtime bundle from the same 2.40.5 volume, build BB10Browser-Device-Debug.bar, and stop after reporting the BAR timestamp and build evidence.
```

Runtime test after BAR should be local file URI first:

```text
WPE_LOCAL_FILE_URI_START
WPE_LOCAL_FILE_URI_OK
```

If it still crashes, capture:

```text
/accounts/1000/shared/misc/BB10browser/debug.log
/accounts/1000/appdata/com.example.BB10Browser.testDev_BB10Browsera00de158/data/logs/debug.log
```

Then continue WebKit process-launch debugging from the new evidence.
