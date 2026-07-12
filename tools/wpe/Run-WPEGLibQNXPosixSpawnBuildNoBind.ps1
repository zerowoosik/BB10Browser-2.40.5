param(
    [string]$ProjectPath = 'C:\bb10dev\BB10Browser',
    [string]$Image = 'bb10browser-jsc-host:22.04-glib-tools',
    [string]$WorkspaceVolume = 'bb10browser-workspace',
    [string]$ToolchainVolume = 'bb10-gcc9-work',
    [int]$Jobs = 4,
    [string]$ContainerName = 'bb10browser-wpe-2405-glib-posix-spawn',
    [string]$LogRel = '.bb10-build\logs'
)

$ErrorActionPreference = 'Stop'
$docker = 'C:\Program Files\Docker\Docker\resources\bin\docker.exe'
$context = 'desktop-linux'

if (-not (Test-Path -LiteralPath $docker)) { throw "docker.exe was not found at $docker" }
if (-not (Test-Path -LiteralPath $ProjectPath)) { throw "Project path does not exist: $ProjectPath" }

$running = & $docker --context $context ps --filter "name=^/$ContainerName$" --format '{{.Status}}'
if (-not [string]::IsNullOrWhiteSpace(($running | Out-String))) {
    throw "GLib posix_spawn build container is already running: $ContainerName ($running)"
}
$existing = & $docker --context $context ps -a --filter "name=^/$ContainerName$" --format '{{.Names}}'
if (-not [string]::IsNullOrWhiteSpace(($existing | Out-String))) {
    & $docker --context $context rm $ContainerName | Out-Host
}

$logDir = Join-Path $ProjectPath $LogRel
New-Item -ItemType Directory -Force -Path $logDir | Out-Null
$logPath = Join-Path $logDir ("wpe-glib-posix-spawn-{0}.log" -f (Get-Date -Format 'yyyyMMdd-HHmmss'))

& $docker --context $context create `
    --name $ContainerName `
    -e "WPE_DEPS_JOBS=$Jobs" `
    -e 'WPE_GLIB_FORCE_REBUILD=1' `
    -v "${ToolchainVolume}:/work" `
    -v "${WorkspaceVolume}:/workspace" `
    -w /workspace `
    $Image bash /workspace/tools/wpe/wpe-glib-build-probe.sh | Out-Host
if ($LASTEXITCODE -ne 0) { throw "docker create failed with exit code $LASTEXITCODE" }

& $docker --context $context cp (Join-Path $ProjectPath 'tools\.') "${ContainerName}:/workspace/tools"
if ($LASTEXITCODE -ne 0) { throw "docker cp of project tools failed with exit code $LASTEXITCODE" }

$oldPreference = $ErrorActionPreference
$ErrorActionPreference = 'Continue'
& $docker --context $context start -a $ContainerName 2>&1 | Tee-Object -FilePath $logPath
$buildExit = $LASTEXITCODE
$ErrorActionPreference = $oldPreference
if ($buildExit -ne 0) { throw "GLib posix_spawn build failed with exit code $buildExit. Log: $logPath" }

$exportContainer = "$ContainerName-export"
$existingExport = & $docker --context $context ps -a --filter "name=^/$exportContainer$" --format '{{.Names}}'
if (-not [string]::IsNullOrWhiteSpace(($existingExport | Out-String))) {
    & $docker --context $context rm -f $exportContainer | Out-Null
}
& $docker --context $context create --name $exportContainer -v "${WorkspaceVolume}:/workspace" $Image true | Out-Null
if ($LASTEXITCODE -ne 0) { throw "export container creation failed with exit code $LASTEXITCODE" }

$runtimeDestination = Join-Path $ProjectPath '.bb10-build\wpe-runtime\qnx-arm-wpe-soup3-opt'
if (Test-Path -LiteralPath $runtimeDestination) { Remove-Item -LiteralPath $runtimeDestination -Recurse -Force }
New-Item -ItemType Directory -Force -Path $runtimeDestination | Out-Null
& $docker --context $context cp "${exportContainer}:/workspace/.bb10-build/wpe-runtime/qnx-arm-wpe-soup3-opt/." $runtimeDestination
$copyExit = $LASTEXITCODE
& $docker --context $context rm $exportContainer | Out-Null
if ($copyExit -ne 0) { throw "patched runtime export failed with exit code $copyExit" }

$glib = Join-Path $runtimeDestination 'lib\libglib-2.0.so.0'
$webkit = Join-Path $runtimeDestination 'lib\libWPEWebKit-2.0.so.1'
foreach ($path in @($glib, $webkit)) {
    if (-not (Test-Path -LiteralPath $path)) { throw "exported runtime file missing: $path" }
}

Write-Host "WPE_GLIB_POSIX_SPAWN_EXPORT_OK glib=$glib"
Write-Host "WPE_GLIB_POSIX_SPAWN_WEBKIT_PRESERVED webkit=$webkit"
Write-Host "GLib posix_spawn build log: $logPath"
