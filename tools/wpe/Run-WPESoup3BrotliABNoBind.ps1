param(
    [string]$ProjectPath = 'C:\bb10dev\BB10Browser',
    [string]$Image = 'bb10browser-jsc-host:22.04-glib-tools',
    [string]$StableWorkspaceVolume = 'bb10browser-workspace',
    [string]$ExperimentWorkspaceVolume = 'bb10browser-workspace-soup3-brotli-ab',
    [string]$ToolchainVolume = 'bb10-gcc9-work',
    [int]$Jobs = 4,
    [string]$ContainerName = 'bb10browser-wpe-soup3-brotli-ab',
    [string]$LogRel = '.bb10-build\logs'
)

$ErrorActionPreference = 'Stop'
$docker = 'C:\Program Files\Docker\Docker\resources\bin\docker.exe'
$context = 'desktop-linux'

if (-not (Test-Path -LiteralPath $docker)) { throw "docker.exe was not found at $docker" }
if (-not (Test-Path -LiteralPath $ProjectPath)) { throw "Project path does not exist: $ProjectPath" }
if ($StableWorkspaceVolume -eq $ExperimentWorkspaceVolume) {
    throw 'StableWorkspaceVolume and ExperimentWorkspaceVolume must be different.'
}
if ($Jobs -lt 1) { throw 'Jobs must be at least 1.' }

foreach ($requiredVolume in @($StableWorkspaceVolume, $ToolchainVolume)) {
    & $docker --context $context volume inspect $requiredVolume | Out-Null
    if ($LASTEXITCODE -ne 0) { throw "Required named volume does not exist: $requiredVolume" }
}
& $docker --context $context volume create $ExperimentWorkspaceVolume | Out-Null
if ($LASTEXITCODE -ne 0) { throw "Could not create experiment volume: $ExperimentWorkspaceVolume" }

$running = & $docker --context $context ps --filter "name=^/$ContainerName$" --format '{{.Status}}'
if (-not [string]::IsNullOrWhiteSpace(($running | Out-String))) {
    throw "Brotli A/B container is already running: $ContainerName ($running)"
}
$existing = & $docker --context $context ps -a --filter "name=^/$ContainerName$" --format '{{.Names}}'
if (-not [string]::IsNullOrWhiteSpace(($existing | Out-String))) {
    # Only this script's exact stopped container is removed. Other builds and
    # containers, including a concurrent WPE 2.44 build, are never stopped.
    & $docker --context $context rm $ContainerName | Out-Host
    if ($LASTEXITCODE -ne 0) { throw "Could not remove stopped A/B container: $ContainerName" }
}

$logDir = Join-Path $ProjectPath $LogRel
New-Item -ItemType Directory -Force -Path $logDir | Out-Null
$logPath = Join-Path $logDir ("wpe-soup3-brotli-ab-{0}.log" -f (Get-Date -Format 'yyyyMMdd-HHmmss'))

Write-Host "Creating isolated named-volume Brotli A/B container"
Write-Host "Stable volume (read-only): $StableWorkspaceVolume"
Write-Host "Experiment volume: $ExperimentWorkspaceVolume"

& $docker --context $context create `
    --name $ContainerName `
    -e "WPE_DEPS_JOBS=$Jobs" `
    -v "${StableWorkspaceVolume}:/stable:ro" `
    -v "${ExperimentWorkspaceVolume}:/workspace" `
    -v "${ToolchainVolume}:/work" `
    -w /workspace `
    $Image bash /workspace/tools/wpe/wpe-soup3-brotli-ab-build.sh | Out-Host
if ($LASTEXITCODE -ne 0) { throw "Brotli A/B docker create failed with exit code $LASTEXITCODE" }

# docker cp is intentionally used instead of a host bind mount. The large
# stable workspace remains volume-native and is mounted read-only.
& $docker --context $context cp (Join-Path $ProjectPath 'tools\.') "${ContainerName}:/workspace/tools"
if ($LASTEXITCODE -ne 0) { throw "docker cp of project tools failed with exit code $LASTEXITCODE" }

$oldPreference = $ErrorActionPreference
$ErrorActionPreference = 'Continue'
& $docker --context $context start -a $ContainerName 2>&1 | Tee-Object -FilePath $logPath
$buildExit = $LASTEXITCODE
$ErrorActionPreference = $oldPreference
if ($buildExit -ne 0) { throw "Soup3 Brotli A/B build failed with exit code $buildExit. Log: $logPath" }

$buildRoot = Join-Path $ProjectPath '.bb10-build'
$depsDestination = Join-Path $buildRoot 'wpe-deps-soup3-brotli-ab'
$runtimeDestination = Join-Path $buildRoot 'wpe-runtime\qnx-arm-wpe-soup3-brotli-ab'

foreach ($destination in @($depsDestination, $runtimeDestination)) {
    if (Test-Path -LiteralPath $destination) {
        Remove-Item -LiteralPath $destination -Recurse -Force
    }
}
New-Item -ItemType Directory -Force -Path (Split-Path -Parent $runtimeDestination) | Out-Null

& $docker --context $context cp `
    "${ContainerName}:/workspace/.bb10-build/wpe-deps-soup3-brotli-ab" `
    $buildRoot
$depsCopyExit = $LASTEXITCODE
& $docker --context $context cp `
    "${ContainerName}:/workspace/.bb10-build/wpe-runtime/qnx-arm-wpe-soup3-brotli-ab" `
    (Split-Path -Parent $runtimeDestination)
$runtimeCopyExit = $LASTEXITCODE

if ($depsCopyExit -ne 0 -or $runtimeCopyExit -ne 0) {
    throw "Brotli A/B export failed: deps=$depsCopyExit runtime=$runtimeCopyExit"
}

$soup = Join-Path $runtimeDestination 'lib\libsoup-3.0.so.0'
$decoder = Join-Path $runtimeDestination 'lib\libbrotlidec.so.1'
$common = Join-Path $runtimeDestination 'lib\libbrotlicommon.so.1'
$webkit = Join-Path $runtimeDestination 'lib\libWPEWebKit-2.0.so.1'
foreach ($path in @($soup, $decoder, $common, $webkit)) {
    if (-not (Test-Path -LiteralPath $path)) { throw "Missing exported Brotli runtime artifact: $path" }
}

Write-Host "SOUP3_BROTLI_AB_EXPORT_OK runtime=$runtimeDestination"
Write-Host "SOUP3_BROTLI_AB_LIBS_OK soup=$soup decoder=$decoder common=$common"
Write-Host "Stable workspace was mounted read-only and was not overwritten: $StableWorkspaceVolume"
Write-Host "Brotli A/B build log: $logPath"
