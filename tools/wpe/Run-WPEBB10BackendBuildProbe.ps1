param(
    [string]$ProjectPath = 'C:\bb10dev\BB10Browser',
    [string]$Image = 'bb10browser-jsc-host:22.04-glib-tools',
    [string]$ToolchainRoot = '/work/tgxbb10-gcc9/root/qnx800',
    [string]$DepsPrefix = '/workspace/.bb10-build/wpe-deps/qnx-arm',
    [string]$BBNDK = 'C:\bbndk_api',
    [string]$BB10NdkTarget = '/bbndk_api/target_10_3_1_995/qnx6',
    [string]$WorkspaceVolume = 'bb10browser-workspace',
    [string]$ToolchainVolume = 'bb10-gcc9-work',
    [string]$ContainerName = 'bb10browser-wpe-bb10-backend-build',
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

if (-not (Test-Path -LiteralPath $BBNDK)) {
    throw "BB10 NDK path does not exist: $BBNDK"
}

$context = 'desktop-linux'
$logDir = Join-Path $ProjectPath $LogRel
New-Item -ItemType Directory -Force -Path $logDir | Out-Null
$logPath = Join-Path $logDir ("wpe-bb10-backend-build-{0}.log" -f (Get-Date -Format 'yyyyMMdd-HHmmss'))
Write-Host "BB10 WPE backend build log: $logPath"

$existingContainer = & $docker --context $context ps -a `
    --filter "name=^/$ContainerName$" `
    --format '{{.Status}}'

if (-not [string]::IsNullOrWhiteSpace(($existingContainer | Out-String))) {
    $status = ($existingContainer | Select-Object -First 1)
    if ($status -like 'Up*') {
        throw "BB10 WPE backend build container is already running: $ContainerName ($status)"
    }

    $previousLog = Join-Path $logDir ("wpe-bb10-backend-build-previous-container-{0}.log" -f (Get-Date -Format 'yyyyMMdd-HHmmss'))
    $oldErrorActionPreference = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    & $docker --context $context logs $ContainerName 2>&1 | Set-Content -Path $previousLog -Encoding UTF8
    $ErrorActionPreference = $oldErrorActionPreference
    Write-Host "Saved previous container log: $previousLog"
    & $docker --context $context rm $ContainerName | Out-Host
}

$dockerArgs = @(
    '--context', $context,
    'run',
    '--pull=never',
    '--name', $ContainerName,
    '-e', "BB10_GCC9_ROOT=$ToolchainRoot",
    '-e', "WPE_DEPS_PREFIX=$DepsPrefix",
    '-e', "BB10_NDK_TARGET=$BB10NdkTarget",
    '-v', "${WorkspaceVolume}:/workspace",
    '-v', "${ToolchainVolume}:/work",
    '-v', "${BBNDK}:/bbndk_api:ro",
    '-v', "${ProjectPath}:/host-project",
    '-w', '/workspace',
    $Image,
    'bash',
    '/host-project/tools/wpe/wpe-bb10-backend-build-probe.sh'
)

$oldErrorActionPreference = $ErrorActionPreference
$ErrorActionPreference = 'Continue'
& $docker @dockerArgs 2>&1 | Tee-Object -FilePath $logPath
$dockerExitCode = $LASTEXITCODE
$ErrorActionPreference = $oldErrorActionPreference

if ($dockerExitCode -ne 0) {
    Write-Host "Container preserved for inspection: $ContainerName"
    throw "BB10 WPE backend build probe failed with exit code $dockerExitCode. Log: $logPath"
}

Write-Host "Container preserved for inspection: $ContainerName"
Write-Host "BB10 WPE backend build log saved: $logPath"
