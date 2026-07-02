param(
    [string]$ProjectPath = 'C:\bb10dev\BB10Browser',
    [string]$Image = 'bb10browser-jsc-host:22.04',
    [string]$ToolchainRoot = '/work/tgxbb10-gcc9/root/qnx800',
    [string]$BuildRel = '.bb10-build\jsc-gcc9\configure-wpe-2.40.5',
    [string]$ICUPrefixRel = '.bb10-build\icu\qnx-arm-icu-66_1',
    [string]$BundleRel = '.bb10-build\jsc-runtime\qnx-arm-jsc-smoke',
    [string]$ContainerName = 'bb10browser-jsc-runtime-bundle'
)

$ErrorActionPreference = 'Stop'

$docker = 'C:\Program Files\Docker\Docker\resources\bin\docker.exe'
if (-not (Test-Path -LiteralPath $docker)) {
    throw "docker.exe was not found at $docker"
}

if (-not (Test-Path -LiteralPath $ProjectPath)) {
    throw "Project path does not exist: $ProjectPath"
}

$buildPath = Join-Path $ProjectPath $BuildRel
if (-not (Test-Path -LiteralPath $buildPath)) {
    throw "JSC build directory not found: $buildPath"
}

$context = 'desktop-linux'
$buildContainer = '/workspace/' + ($BuildRel -replace '\\', '/')
$icuPrefixContainer = '/workspace/' + ($ICUPrefixRel -replace '\\', '/')
$bundleContainer = '/workspace/' + ($BundleRel -replace '\\', '/')

$existingContainer = & $docker --context $context ps -a `
    --filter "name=^/$ContainerName$" `
    --format '{{.Status}}'

if (-not [string]::IsNullOrWhiteSpace(($existingContainer | Out-String))) {
    $status = ($existingContainer | Select-Object -First 1)
    if ($status -like 'Up*') {
        throw "JSC runtime bundle container is already running: $ContainerName ($status)"
    }

    & $docker --context $context rm $ContainerName | Out-Host
}

& $docker --context $context run --rm --pull=never `
    --name $ContainerName `
    -e "BB10_GCC9_ROOT=$ToolchainRoot" `
    -e "JSC_BUILD_DIR=$buildContainer" `
    -e "JSC_ICU_PREFIX=$icuPrefixContainer" `
    -e "JSC_BUNDLE_ROOT=$bundleContainer" `
    -v bb10-gcc9-work:/work `
    -v "${ProjectPath}:/workspace" `
    -w /workspace `
    $Image `
    bash /workspace/tools/jsc/jsc-runtime-bundle.sh

if ($LASTEXITCODE -ne 0) {
    throw "JSC runtime bundle failed with exit code $LASTEXITCODE"
}
