param(
    [int]$WaitSeconds = 120,
    [switch]$Hard
)

$ErrorActionPreference = 'Stop'

$docker = 'C:\Program Files\Docker\Docker\resources\bin\docker.exe'
$desktop = 'C:\Program Files\Docker\Docker\Docker Desktop.exe'
$context = 'desktop-linux'

if (-not (Test-Path -LiteralPath $docker)) {
    throw "docker.exe was not found at $docker"
}

if (-not (Test-Path -LiteralPath $desktop)) {
    throw "Docker Desktop.exe was not found at $desktop"
}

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

Write-Host 'Stopping Docker Desktop processes...'
$names = @(
    'Docker Desktop',
    'com.docker.backend',
    'com.docker.build',
    'docker',
    'docker-desktop'
)

foreach ($name in $names) {
    Get-Process -Name $name -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
}

$wsl = Join-Path $env:SystemRoot 'System32\wsl.exe'
if (Test-Path -LiteralPath $wsl) {
    & $wsl --terminate docker-desktop 2>$null
    & $wsl --terminate docker-desktop-data 2>$null
    if ($Hard) {
        Write-Host 'Shutting down WSL...'
        & $wsl --shutdown
    }
}

Start-Sleep -Seconds 8

Write-Host 'Starting Docker Desktop...'
Start-Process -FilePath $desktop

$attempts = [Math]::Max(1, [Math]::Ceiling($WaitSeconds / 5))
for ($i = 0; $i -lt $attempts; $i++) {
    Start-Sleep -Seconds 5
    if (Test-DockerReady) {
        $version = (& $docker --context $context info --format '{{.ServerVersion}}').Trim()
        Write-Host "Docker Desktop engine ready: $version"
        exit 0
    }
    Write-Host ("Waiting for Docker Desktop engine... {0}/{1}" -f ($i + 1), $attempts)
}

throw 'Docker Desktop engine did not become ready after restart.'
