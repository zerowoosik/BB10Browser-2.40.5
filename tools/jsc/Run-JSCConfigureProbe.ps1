param(
    [string]$ProjectPath = 'C:\bb10dev\BB10Browser',
    [string]$Image = 'bb10browser-jsc-host:22.04',
    [string]$ToolchainRoot = '/work/tgxbb10-gcc9/root/qnx800',
    [string]$WebKitSourceRel = '.bb10-build\webkit\WebKit',
    [string]$BuildRel = '.bb10-build\jsc-gcc9\configure-probe',
    [string]$Generator = '',
    [string]$ICUPrefixRel = ''
)

$ErrorActionPreference = 'Stop'

$docker = 'C:\Program Files\Docker\Docker\resources\bin\docker.exe'
if (-not (Test-Path -LiteralPath $docker)) {
    throw "docker.exe was not found at $docker"
}

if (-not (Test-Path -LiteralPath $ProjectPath)) {
    throw "Project path does not exist: $ProjectPath"
}

$webkitSource = Join-Path $ProjectPath $WebKitSourceRel
if (-not (Test-Path -LiteralPath $webkitSource)) {
    throw "WebKit source checkout not found: $webkitSource. Run tools\jsc\Fetch-WebKitSource.ps1 first."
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

$webkitSourceContainer = '/workspace/' + ($WebKitSourceRel -replace '\\', '/')
$buildContainer = '/workspace/' + ($BuildRel -replace '\\', '/')
$icuPrefixContainer = ''
if (-not [string]::IsNullOrWhiteSpace($ICUPrefixRel)) {
    $icuPrefixContainer = '/workspace/' + ($ICUPrefixRel -replace '\\', '/')
}

& $docker --context $context run --rm --pull=never `
    -e "BB10_GCC9_ROOT=$ToolchainRoot" `
    -e "WEBKIT_SOURCE=$webkitSourceContainer" `
    -e "JSC_BUILD_DIR=$buildContainer" `
    -e "JSC_CMAKE_GENERATOR=$Generator" `
    -e "JSC_PATCH_ONLY=$($env:JSC_PATCH_ONLY)" `
    -e "JSC_ICU_PREFIX=$icuPrefixContainer" `
    -v bb10-gcc9-work:/work `
    -v "${ProjectPath}:/workspace" `
    -w /workspace `
    $Image `
    bash /workspace/tools/jsc/jsc-configure-probe.sh

if ($LASTEXITCODE -ne 0) {
    throw "JSC configure probe failed with exit code $LASTEXITCODE"
}
