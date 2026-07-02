param(
    [string]$ProjectPath = 'C:\bb10dev\BB10Browser',
    [string]$Image = 'bb10browser-jsc-host:22.04',
    [string]$ToolchainRoot = '/work/tgxbb10-gcc9/root/qnx800',
    [string]$BB10NdkTarget = 'C:\bbndk_api\target_10_3_1_995\qnx6',
    [string]$DepsRoot = '.bb10-build\wpe-deps',
    [int]$Jobs = 4,
    [string]$ContainerName = 'bb10browser-wpe-libepoxy-build'
)

$ErrorActionPreference = 'Stop'

$docker = 'C:\Program Files\Docker\Docker\resources\bin\docker.exe'
if (-not (Test-Path -LiteralPath $docker)) {
    throw "docker.exe was not found at $docker"
}

if (-not (Test-Path -LiteralPath $ProjectPath)) {
    throw "Project path does not exist: $ProjectPath"
}

if (-not (Test-Path -LiteralPath $BB10NdkTarget)) {
    throw "BB10 NDK target path does not exist: $BB10NdkTarget"
}

$context = 'desktop-linux'

function Test-DockerReady {
    $job = Start-Job -ScriptBlock {
        param($DockerPath, $DockerContext)
        & $DockerPath --context $DockerContext info --format '{{.ServerVersion}}' 2>$null
    } -ArgumentList $docker, $context

    try {
        if (-not (Wait-Job -Job $job -Timeout 8)) {
            Stop-Job -Job $job -ErrorAction SilentlyContinue
            return $false
        }

        $output = Receive-Job -Job $job -ErrorAction SilentlyContinue
        return ($job.State -eq 'Completed' -and -not [string]::IsNullOrWhiteSpace(($output | Out-String)))
    } finally {
        Remove-Job -Job $job -Force -ErrorAction SilentlyContinue
    }
}

if (-not (Test-DockerReady)) {
    & $docker desktop start | Out-Host
    for ($i = 0; $i -lt 24; $i++) {
        Start-Sleep -Seconds 5
        if (Test-DockerReady) {
            break
        }
        Write-Host ("Waiting for Docker Desktop engine... {0}/24" -f ($i + 1))
    }
}

if (-not (Test-DockerReady)) {
    throw 'Docker Desktop is not running or the Docker engine pipe is unavailable.'
}

$depsRootContainer = '/workspace/' + ($DepsRoot -replace '\\', '/')
$depsPrefixContainer = "$depsRootContainer/qnx-arm"

$existingContainer = & $docker --context $context ps -a `
    --filter "name=^/$ContainerName$" `
    --format '{{.Status}}'

if (-not [string]::IsNullOrWhiteSpace(($existingContainer | Out-String))) {
    $status = ($existingContainer | Select-Object -First 1)
    if ($status -like 'Up*') {
        throw "WPE LibEpoxy dependency container is already running: $ContainerName ($status)"
    }

    & $docker --context $context rm $ContainerName | Out-Host
}

& $docker --context $context run --rm --pull=never `
    --name $ContainerName `
    -e "BB10_GCC9_ROOT=$ToolchainRoot" `
    -e 'BB10_NDK_TARGET=/bbndk-target' `
    -e "WPE_DEPS_ROOT=$depsRootContainer" `
    -e "WPE_DEPS_PREFIX=$depsPrefixContainer" `
    -e "WPE_DEPS_JOBS=$Jobs" `
    -v bb10-gcc9-work:/work `
    -v "${BB10NdkTarget}:/bbndk-target:ro" `
    -v "${ProjectPath}:/workspace" `
    -w /workspace `
    $Image `
    bash /workspace/tools/wpe/wpe-libepoxy-build-probe.sh

if ($LASTEXITCODE -ne 0) {
    throw "WPE LibEpoxy dependency probe failed with exit code $LASTEXITCODE"
}
