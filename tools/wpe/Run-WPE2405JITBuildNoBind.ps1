param(
    [string]$ProjectPath = 'C:\bb10dev\BB10Browser',
    [string]$Image = 'bb10browser-jsc-host:22.04-glib-tools',
    [string]$WorkspaceVolume = 'bb10browser-workspace',
    [string]$ToolchainVolume = 'bb10-gcc9-work',
    [int]$Jobs = 8,
    [string]$ContainerName = 'bb10browser-wpe-2405-jit-build',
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
    throw "JIT build container is already running: $ContainerName ($running)"
}

$existing = & $docker --context $context ps -a `
    --filter "name=^/$ContainerName$" --format '{{.Names}}'
if (-not [string]::IsNullOrWhiteSpace(($existing | Out-String))) {
    & $docker --context $context rm $ContainerName | Out-Host
}

$logDir = Join-Path $ProjectPath $LogRel
New-Item -ItemType Directory -Force -Path $logDir | Out-Null
$logPath = Join-Path $logDir ("wpe-2405-jit-build-{0}.log" -f (Get-Date -Format 'yyyyMMdd-HHmmss'))

Write-Host "Creating named-volume-only JIT build container"
& $docker --context $context create `
    --name $ContainerName `
    -e "WPE_JOBS=$Jobs" `
    -e 'WPE_BUNDLE_ROOT=/workspace/.bb10-build/wpe-runtime/qnx-arm-wpe-smoke' `
    -v "${ToolchainVolume}:/work" `
    -v "${WorkspaceVolume}:/workspace" `
    -w /workspace `
    $Image `
    bash /workspace/tools/wpe/wpe-2405-jit-rebuild.sh | Out-Host
if ($LASTEXITCODE -ne 0) {
    throw "docker create failed with exit code $LASTEXITCODE"
}

# Synchronize only project tooling into the named volume. This uses docker cp,
# not a host bind mount, so the large WebKit source tree remains volume-native.
& $docker --context $context cp `
    (Join-Path $ProjectPath 'tools\.') `
    "${ContainerName}:/workspace/tools"
if ($LASTEXITCODE -ne 0) {
    throw "docker cp of project tools failed with exit code $LASTEXITCODE"
}

Write-Host "Starting JIT build; log: $logPath"
$oldPreference = $ErrorActionPreference
$ErrorActionPreference = 'Continue'
& $docker --context $context start -a $ContainerName 2>&1 | Tee-Object -FilePath $logPath
$buildExit = $LASTEXITCODE
$ErrorActionPreference = $oldPreference
if ($buildExit -ne 0) {
    throw "WPE 2.40.5 JIT build failed with exit code $buildExit. Log: $logPath"
}

# Export the volume-built runtime to the Windows project staging directory
# without bind-mounting the project into the build container.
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
    throw "runtime export container creation failed with exit code $LASTEXITCODE"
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
$copyExit = $LASTEXITCODE
if ($copyExit -ne 0) {
    & $docker --context $context rm $exportContainer | Out-Null
    throw "runtime export failed with exit code $copyExit"
}

$bundleLib = Join-Path $runtimeDestination 'lib\libWPEWebKit-1.0.so.3'
if (-not (Test-Path -LiteralPath $bundleLib)) {
    throw "exported runtime library is missing: $bundleLib"
}

$backendDestination = Join-Path $ProjectPath '.bb10-build\wpe-backend-bb10'
if (Test-Path -LiteralPath $backendDestination) {
    Remove-Item -LiteralPath $backendDestination -Recurse -Force
}
& $docker --context $context cp `
    "${exportContainer}:/workspace/.bb10-build/wpe-backend-bb10" `
    (Join-Path $ProjectPath '.bb10-build')
$backendCopyExit = $LASTEXITCODE
if ($backendCopyExit -ne 0) {
    & $docker --context $context rm $exportContainer | Out-Null
    throw "backend export failed with exit code $backendCopyExit"
}
& $docker --context $context rm $exportContainer | Out-Null
$backendLib = Join-Path $backendDestination 'libWPEBackend-bb10.so'
if (-not (Test-Path -LiteralPath $backendLib)) {
    throw "exported backend library is missing: $backendLib"
}

Write-Host "WPE_2405_JIT_EXPORT_OK library=$bundleLib"
Write-Host "WPE_BACKEND_EXPORT_OK library=$backendLib"
Write-Host "JIT build log: $logPath"
