param(
    [string]$ProjectPath = 'C:\bb10dev\BB10Browser',
    [string]$Image = 'bb10browser-jsc-host:22.04-glib-tools',
    [string]$WorkspaceVolume = 'bb10browser-workspace',
    [string]$ToolchainVolume = 'bb10-gcc9-work',
    [int]$Jobs = 4,
    [string]$ContainerName = 'bb10browser-nettle-qnx-neon-build',
    [string]$LogRel = '.bb10-build\logs'
)

$ErrorActionPreference = 'Stop'
$docker = 'C:\Program Files\Docker\Docker\resources\bin\docker.exe'
$context = 'desktop-linux'

if (-not (Test-Path -LiteralPath $docker)) {
    throw "docker.exe was not found at $docker"
}
if (-not (Test-Path -LiteralPath $ProjectPath)) {
    throw "Project path does not exist: $ProjectPath"
}

$running = & $docker --context $context ps `
    --filter "name=^/$ContainerName$" --format '{{.Status}}'
if (-not [string]::IsNullOrWhiteSpace(($running | Out-String))) {
    throw "Nettle build container is already running: $ContainerName ($running)"
}

$existing = & $docker --context $context ps -a `
    --filter "name=^/$ContainerName$" --format '{{.Names}}'
if (-not [string]::IsNullOrWhiteSpace(($existing | Out-String))) {
    & $docker --context $context rm $ContainerName | Out-Host
}

$logDir = Join-Path $ProjectPath $LogRel
New-Item -ItemType Directory -Force -Path $logDir | Out-Null
$logPath = Join-Path $logDir ("nettle-qnx-neon-{0}.log" -f (Get-Date -Format 'yyyyMMdd-HHmmss'))

Write-Host 'Creating named-volume-only Nettle build container'
& $docker --context $context create `
    --name $ContainerName `
    -e "WPE_JOBS=$Jobs" `
    -v "${ToolchainVolume}:/work" `
    -v "${WorkspaceVolume}:/workspace" `
    -w /workspace `
    $Image `
    bash /workspace/tools/wpe/wpe-nettle-qnx-neon-rebuild.sh | Out-Host
if ($LASTEXITCODE -ne 0) {
    throw "docker create failed with exit code $LASTEXITCODE"
}

# Only tooling is copied in. WebKit, Nettle and the toolchain stay in named
# volumes; no host bind mount is used.
& $docker --context $context cp `
    (Join-Path $ProjectPath 'tools\.') `
    "${ContainerName}:/workspace/tools"
if ($LASTEXITCODE -ne 0) {
    throw "docker cp of project tools failed with exit code $LASTEXITCODE"
}

Write-Host "Starting Nettle build; log: $logPath"
$oldPreference = $ErrorActionPreference
$ErrorActionPreference = 'Continue'
& $docker --context $context start -a $ContainerName 2>&1 | Tee-Object -FilePath $logPath
$buildExit = $LASTEXITCODE
$ErrorActionPreference = $oldPreference
if ($buildExit -ne 0) {
    throw "Nettle QNX NEON build failed with exit code $buildExit. Log: $logPath"
}

$exportContainer = "$ContainerName-export"
$existingExport = & $docker --context $context ps -a `
    --filter "name=^/$exportContainer$" --format '{{.Names}}'
if (-not [string]::IsNullOrWhiteSpace(($existingExport | Out-String))) {
    & $docker --context $context rm -f $exportContainer | Out-Null
}
& $docker --context $context create `
    --name $exportContainer `
    -v "${WorkspaceVolume}:/workspace" `
    $Image true | Out-Null
if ($LASTEXITCODE -ne 0) {
    throw "export container creation failed with exit code $LASTEXITCODE"
}

$runtimeParent = Join-Path $ProjectPath '.bb10-build\wpe-runtime'
$runtimeDestination = Join-Path $runtimeParent 'qnx-arm-wpe-smoke'
if (Test-Path -LiteralPath $runtimeDestination) {
    Remove-Item -LiteralPath $runtimeDestination -Recurse -Force
}
New-Item -ItemType Directory -Force -Path $runtimeParent | Out-Null
& $docker --context $context cp `
    "${exportContainer}:/workspace/.bb10-build/wpe-runtime/qnx-arm-wpe-smoke" `
    $runtimeParent
$runtimeCopyExit = $LASTEXITCODE

$benchmarkParent = Join-Path $ProjectPath '.bb10-build'
$benchmarkDestination = Join-Path $benchmarkParent 'nettle-benchmark'
if (Test-Path -LiteralPath $benchmarkDestination) {
    Remove-Item -LiteralPath $benchmarkDestination -Recurse -Force
}
& $docker --context $context cp `
    "${exportContainer}:/workspace/.bb10-build/nettle-benchmark" `
    $benchmarkParent
$benchmarkCopyExit = $LASTEXITCODE
& $docker --context $context rm $exportContainer | Out-Null

if ($runtimeCopyExit -ne 0 -or $benchmarkCopyExit -ne 0) {
    throw "named-volume export failed: runtime=$runtimeCopyExit benchmark=$benchmarkCopyExit"
}

$nettleLib = Join-Path $runtimeDestination 'lib\libnettle.so.8'
$benchmark = Join-Path $benchmarkDestination 'nettle-benchmark'
if (-not (Test-Path -LiteralPath $nettleLib)) {
    throw "exported Nettle runtime is missing: $nettleLib"
}
if (-not (Test-Path -LiteralPath $benchmark)) {
    throw "exported Nettle benchmark is missing: $benchmark"
}

Write-Host "NETTLE_QNX_NEON_EXPORT_OK library=$nettleLib"
Write-Host "NETTLE_BENCHMARK_EXPORT_OK binary=$benchmark"
Write-Host "Nettle build log: $logPath"
