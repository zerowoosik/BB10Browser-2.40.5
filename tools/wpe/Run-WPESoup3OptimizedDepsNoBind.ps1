param(
    [string]$ProjectPath = 'C:\bb10dev\BB10Browser',
    [string]$Image = 'bb10browser-jsc-host:22.04-glib-tools',
    [string]$WorkspaceVolume = 'bb10browser-workspace',
    [string]$ToolchainVolume = 'bb10-gcc9-work',
    [int]$Jobs = 8,
    [switch]$SkipBaseOptimizedDeps,
    [string]$ContainerName = 'bb10browser-wpe-soup3-opt-deps',
    [string]$LogRel = '.bb10-build\logs'
)

$ErrorActionPreference = 'Stop'
$docker = 'C:\Program Files\Docker\Docker\resources\bin\docker.exe'
$context = 'desktop-linux'

if (-not (Test-Path -LiteralPath $docker)) { throw "docker.exe was not found at $docker" }
if (-not (Test-Path -LiteralPath $ProjectPath)) { throw "Project path does not exist: $ProjectPath" }

$running = & $docker --context $context ps --filter "name=^/$ContainerName$" --format '{{.Status}}'
if (-not [string]::IsNullOrWhiteSpace(($running | Out-String))) {
    throw "Soup3 dependency container is already running: $ContainerName ($running)"
}
$existing = & $docker --context $context ps -a --filter "name=^/$ContainerName$" --format '{{.Names}}'
if (-not [string]::IsNullOrWhiteSpace(($existing | Out-String))) {
    & $docker --context $context rm $ContainerName | Out-Host
}

$logDir = Join-Path $ProjectPath $LogRel
New-Item -ItemType Directory -Force -Path $logDir | Out-Null
$logPath = Join-Path $logDir ("wpe-soup3-opt-deps-{0}.log" -f (Get-Date -Format 'yyyyMMdd-HHmmss'))
$rebuildBase = if ($SkipBaseOptimizedDeps) { '0' } else { '1' }

& $docker --context $context create `
    --name $ContainerName `
    -e "WPE_DEPS_JOBS=$Jobs" `
    -e "WPE_REBUILD_BASE_OPT_DEPS=$rebuildBase" `
    -v "${ToolchainVolume}:/work" `
    -v "${WorkspaceVolume}:/workspace" `
    -w /workspace `
    $Image bash /workspace/tools/wpe/wpe-soup3-opt-deps-build.sh | Out-Host
if ($LASTEXITCODE -ne 0) { throw "docker create failed with exit code $LASTEXITCODE" }

& $docker --context $context cp (Join-Path $ProjectPath 'tools\.') "${ContainerName}:/workspace/tools"
if ($LASTEXITCODE -ne 0) { throw "docker cp of project tools failed with exit code $LASTEXITCODE" }

$oldPreference = $ErrorActionPreference
$ErrorActionPreference = 'Continue'
& $docker --context $context start -a $ContainerName 2>&1 | Tee-Object -FilePath $logPath
$buildExit = $LASTEXITCODE
$ErrorActionPreference = $oldPreference
if ($buildExit -ne 0) { throw "Soup3 optimized dependency build failed with exit code $buildExit. Log: $logPath" }

$exportContainer = "$ContainerName-export"
$existingExport = & $docker --context $context ps -a --filter "name=^/$exportContainer$" --format '{{.Names}}'
if (-not [string]::IsNullOrWhiteSpace(($existingExport | Out-String))) {
    & $docker --context $context rm -f $exportContainer | Out-Null
}
& $docker --context $context create --name $exportContainer -v "${WorkspaceVolume}:/workspace" $Image true | Out-Null
if ($LASTEXITCODE -ne 0) { throw "export container creation failed with exit code $LASTEXITCODE" }

$depsDestination = Join-Path $ProjectPath '.bb10-build\wpe-deps-soup3-opt'
$smokeDestination = Join-Path $ProjectPath '.bb10-build\armv7-opt-smoke'
if (Test-Path -LiteralPath $depsDestination) { Remove-Item -LiteralPath $depsDestination -Recurse -Force }
if (Test-Path -LiteralPath $smokeDestination) { Remove-Item -LiteralPath $smokeDestination -Recurse -Force }
& $docker --context $context cp "${exportContainer}:/workspace/.bb10-build/wpe-deps-soup3-opt" (Join-Path $ProjectPath '.bb10-build')
$depsCopyExit = $LASTEXITCODE
& $docker --context $context cp "${exportContainer}:/workspace/.bb10-build/armv7-opt-smoke" (Join-Path $ProjectPath '.bb10-build')
$smokeCopyExit = $LASTEXITCODE
& $docker --context $context rm $exportContainer | Out-Null
if ($depsCopyExit -ne 0 -or $smokeCopyExit -ne 0) {
    throw "Soup3 dependency export failed: deps=$depsCopyExit smoke=$smokeCopyExit"
}

$soup = Join-Path $depsDestination 'qnx-arm\lib\libsoup-3.0.so'
$nghttp2 = Join-Path $depsDestination 'qnx-arm\lib\libnghttp2.so'
$smoke = Join-Path $smokeDestination 'armv7-opt-smoke-neon'
foreach ($path in @($soup, $nghttp2, $smoke)) {
    if (-not (Test-Path -LiteralPath $path)) { throw "missing exported artifact: $path" }
}
Write-Host "SOUP3_OPT_DEPS_EXPORT_OK soup=$soup nghttp2=$nghttp2 smoke=$smoke"
Write-Host "Soup3 dependency log: $logPath"
