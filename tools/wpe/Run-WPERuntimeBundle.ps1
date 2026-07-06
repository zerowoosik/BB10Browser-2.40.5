param(
    [string]$ProjectPath = 'C:\bb10dev\BB10Browser',
    [string]$Image = 'bb10browser-jsc-host:22.04-glib-tools',
    [string]$ToolchainRoot = '/work/tgxbb10-gcc9/root/qnx800',
    [string]$BuildDir = '/workspace/.bb10-build/wpe-gcc9/configure-wpe-2.40.5-minimal',
    [string]$DepsPrefix = '/workspace/.bb10-build/wpe-deps/qnx-arm',
    [string]$ICUPrefix = '/workspace/.bb10-build/icu/qnx-arm-icu-66_1',
    [string]$BundleRel = '.bb10-build\wpe-runtime\qnx-arm-wpe-smoke',
    [string]$WorkspaceVolume = 'bb10browser-workspace',
    [string]$ToolchainVolume = 'bb10-gcc9-work',
    [string]$ContainerName = 'bb10browser-wpe-runtime-bundle',
    [string]$LogRel = '.bb10-build\logs'
)

$ErrorActionPreference = 'Stop'

$docker = 'C:\Program Files\Docker\Docker\resources\bin\docker.exe'
if (-not (Test-Path -LiteralPath $docker)) {
    throw "docker.exe was not found at $docker"
}

if (-not (Test-Path -LiteralPath $ProjectPath)) {
    throw "Project path does not exist: $ProjectPath"
}

$context = 'desktop-linux'
$bundleContainer = '/host-project/' + ($BundleRel -replace '\\', '/')
$logDir = Join-Path $ProjectPath $LogRel
New-Item -ItemType Directory -Force -Path $logDir | Out-Null
$logPath = Join-Path $logDir ("wpe-runtime-bundle-{0}.log" -f (Get-Date -Format 'yyyyMMdd-HHmmss'))
Write-Host "WPE runtime bundle log: $logPath"

$oldErrorActionPreference = $ErrorActionPreference
$ErrorActionPreference = 'Continue'
& $docker desktop start 2>&1 | Write-Host
$ErrorActionPreference = $oldErrorActionPreference

for ($i = 0; $i -lt 90; $i++) {
    $oldErrorActionPreference = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    & $docker --context $context info 2>&1 | Out-Null
    $dockerExitCode = $LASTEXITCODE
    $ErrorActionPreference = $oldErrorActionPreference
    if ($dockerExitCode -eq 0) {
        Write-Host 'DOCKER_READY_FOR_RUNTIME_BUNDLE'
        break
    }
    if ($i -eq 89) {
        throw 'Docker did not become ready for runtime bundle'
    }
    Start-Sleep -Seconds 5
    Write-Host ("WAIT_DOCKER_FOR_RUNTIME_BUNDLE:{0}" -f ($i + 1))
}

$existingContainer = & $docker --context $context ps -a `
    --filter "name=^/$ContainerName$" `
    --format '{{.Status}}'

if (-not [string]::IsNullOrWhiteSpace(($existingContainer | Out-String))) {
    $status = ($existingContainer | Select-Object -First 1)
    if ($status -like 'Up*') {
        throw "WPE runtime bundle container is already running: $ContainerName ($status)"
    }

    $previousLog = Join-Path $logDir ("wpe-runtime-bundle-previous-container-{0}.log" -f (Get-Date -Format 'yyyyMMdd-HHmmss'))
    $oldErrorActionPreference = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    & $docker --context $context logs $ContainerName 2>&1 | Set-Content -Path $previousLog -Encoding UTF8
    $ErrorActionPreference = $oldErrorActionPreference
    Write-Host "Saved previous container log: $previousLog"
    & $docker --context $context rm $ContainerName | Out-Host
}

$oldErrorActionPreference = $ErrorActionPreference
$ErrorActionPreference = 'Continue'
& $docker --context $context run --pull=never `
    --name $ContainerName `
    -e "BB10_GCC9_ROOT=$ToolchainRoot" `
    -e "WPE_BUILD_DIR=$BuildDir" `
    -e "WPE_DEPS_PREFIX=$DepsPrefix" `
    -e "WPE_ICU_PREFIX=$ICUPrefix" `
    -e "WPE_BUNDLE_ROOT=$bundleContainer" `
    -v "${WorkspaceVolume}:/workspace" `
    -v "${ToolchainVolume}:/work" `
    -v "${ProjectPath}:/host-project" `
    -w /workspace `
    $Image `
    bash /host-project/tools/wpe/wpe-runtime-bundle.sh 2>&1 | Tee-Object -FilePath $logPath

$dockerExitCode = $LASTEXITCODE
$ErrorActionPreference = $oldErrorActionPreference

if ($dockerExitCode -ne 0) {
    Write-Host "Container preserved for inspection: $ContainerName"
    throw "WPE runtime bundle failed with exit code $dockerExitCode. Log: $logPath"
}

Write-Host "Container preserved for inspection: $ContainerName"
Write-Host "WPE runtime bundle log saved: $logPath"
