param(
    [string]$ProjectPath = 'C:\bb10dev\BB10Browser',
    [string]$Image = 'bb10browser-jsc-host:22.04'
)

$ErrorActionPreference = 'Stop'

$docker = 'C:\Program Files\Docker\Docker\resources\bin\docker.exe'
if (-not (Test-Path -LiteralPath $docker)) {
    throw "docker.exe was not found at $docker"
}

if (-not (Test-Path -LiteralPath $ProjectPath)) {
    throw "Project path does not exist: $ProjectPath"
}

$dockerfile = Join-Path $ProjectPath 'tools\jsc\Dockerfile.jsc-host'
if (-not (Test-Path -LiteralPath $dockerfile)) {
    throw "Dockerfile not found: $dockerfile"
}

$context = 'desktop-linux'

function Test-DockerReady {
    $check = '"' + $docker + '" --context ' + $context + ' info >NUL 2>NUL'
    & cmd.exe /d /c $check
    return $LASTEXITCODE -eq 0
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

& $docker --context $context build `
    --pull `
    -f $dockerfile `
    -t $Image `
    $ProjectPath

if ($LASTEXITCODE -ne 0) {
    throw "JSC host image build failed with exit code $LASTEXITCODE"
}

& $docker --context $context run --rm --pull=never $Image bash -lc 'cmake --version | head -n 1; ninja --version'

if ($LASTEXITCODE -ne 0) {
    throw "JSC host image verification failed with exit code $LASTEXITCODE"
}
