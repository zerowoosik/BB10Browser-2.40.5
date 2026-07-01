param(
    [string]$ProjectPath = 'C:\bb10dev\BB10Browser',
    [string]$Image = 'sw7ft/bb10-gcc9:latest'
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

& $docker --context $context run --rm --pull=never `
    -v "${ProjectPath}:/workspace" `
    -w /workspace `
    $Image `
    bash /workspace/tools/jsc/jsc-host-tools-probe.sh

if ($LASTEXITCODE -ne 0) {
    throw "JSC host tools probe failed with exit code $LASTEXITCODE"
}
