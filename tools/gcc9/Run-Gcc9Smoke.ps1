param(
    [string]$ProjectPath = 'C:\bb10dev\BB10Browser',
    [string]$Image = 'sw7ft/bb10-gcc9:latest',
    [string]$ToolchainRoot = '/work/tgxbb10-gcc9/root/qnx800'
)

$ErrorActionPreference = 'Stop'

$docker = 'C:\Program Files\Docker\Docker\resources\bin\docker.exe'
if (-not (Test-Path -LiteralPath $docker)) {
    throw "docker.exe was not found at $docker"
}

if (-not (Test-Path -LiteralPath $ProjectPath)) {
    throw "Project path does not exist: $ProjectPath"
}

$env:DOCKER_CONFIG = 'C:\bb10dev\.docker-codex'
$env:PATH = 'C:\Windows\System32;C:\Windows;C:\Windows\System32\Wbem;C:\Windows\System32\WindowsPowerShell\v1.0'

$previousErrorActionPreference = $ErrorActionPreference
$ErrorActionPreference = 'Continue'
$dockerInfo = & $docker info 2>&1
$dockerInfoExitCode = $LASTEXITCODE
$ErrorActionPreference = $previousErrorActionPreference

if ($dockerInfoExitCode -ne 0) {
    $message = ($dockerInfo | Out-String).Trim()
    if ($message.Length -gt 0) {
        Write-Host $message
    }
    throw 'Docker Desktop is not running or the Docker engine pipe is unavailable.'
}

& $docker run --rm `
    -e "BB10_GCC9_ROOT=$ToolchainRoot" `
    -v bb10-gcc9-work:/work `
    -v "${ProjectPath}:/workspace" `
    -w /workspace `
    $Image `
    bash /workspace/tools/gcc9/gcc9-smoke.sh

if ($LASTEXITCODE -ne 0) {
    throw "GCC9 smoke failed with exit code $LASTEXITCODE"
}
