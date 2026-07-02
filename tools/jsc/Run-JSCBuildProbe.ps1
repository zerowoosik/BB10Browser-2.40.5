param(
    [string]$ProjectPath = 'C:\bb10dev\BB10Browser',
    [string]$Image = 'bb10browser-jsc-host:22.04',
    [string]$ToolchainRoot = '/work/tgxbb10-gcc9/root/qnx800',
    [string]$BuildRel = '.bb10-build\jsc-gcc9\configure-wpe-2.40.5',
    [string]$Target = 'jsc',
    [int]$Jobs = 2,
    [string]$ICUPrefixRel = '',
    [string]$ContainerName = 'bb10browser-jsc-build'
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
    throw "JSC build directory not found: $buildPath. Run tools\jsc\Run-JSCConfigureProbe.ps1 first."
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

$buildContainer = '/workspace/' + ($BuildRel -replace '\\', '/')
$icuPrefixContainer = ''
if (-not [string]::IsNullOrWhiteSpace($ICUPrefixRel)) {
    $icuPrefixContainer = '/workspace/' + ($ICUPrefixRel -replace '\\', '/')
}

$existingContainer = & $docker --context $context ps -a `
    --filter "name=^/$ContainerName$" `
    --format '{{.Status}}'

if (-not [string]::IsNullOrWhiteSpace(($existingContainer | Out-String))) {
    $status = ($existingContainer | Select-Object -First 1)
    if ($status -like 'Up*') {
        throw "JSC build container is already running: $ContainerName ($status)"
    }

    & $docker --context $context rm $ContainerName | Out-Host
}

& $docker --context $context run --rm --pull=never `
    --name $ContainerName `
    -e "BB10_GCC9_ROOT=$ToolchainRoot" `
    -e "JSC_BUILD_DIR=$buildContainer" `
    -e "JSC_BUILD_TARGET=$Target" `
    -e "JSC_BUILD_JOBS=$Jobs" `
    -e "JSC_ICU_PREFIX=$icuPrefixContainer" `
    -v bb10-gcc9-work:/work `
    -v "${ProjectPath}:/workspace" `
    -w /workspace `
    $Image `
    bash /workspace/tools/jsc/jsc-build-probe.sh

if ($LASTEXITCODE -ne 0) {
    throw "JSC build probe failed with exit code $LASTEXITCODE"
}
