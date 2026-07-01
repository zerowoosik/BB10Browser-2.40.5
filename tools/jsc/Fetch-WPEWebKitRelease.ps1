param(
    [string]$ProjectPath = 'C:\bb10dev\BB10Browser',
    [string]$Version = '2.52.4',
    [string]$BaseUrl = 'https://wpewebkit.org/releases',
    [string]$ExtractImage = 'bb10browser-jsc-host:22.04'
)

$ErrorActionPreference = 'Stop'

if (-not (Test-Path -LiteralPath $ProjectPath)) {
    throw "Project path does not exist: $ProjectPath"
}

$releaseRoot = Join-Path $ProjectPath '.bb10-build\wpewebkit'
$archiveName = "wpewebkit-$Version.tar.xz"
$archivePath = Join-Path $releaseRoot $archiveName
$sourcePath = Join-Path $releaseRoot "wpewebkit-$Version"
$url = "$BaseUrl/$archiveName"

New-Item -ItemType Directory -Force $releaseRoot | Out-Null

function Test-DockerReady {
    param([string]$Docker)

    $check = '"' + $Docker + '" --context desktop-linux info >NUL 2>NUL'
    & cmd.exe /d /c $check
    return $LASTEXITCODE -eq 0
}

function Invoke-DockerExtract {
    $docker = 'C:\Program Files\Docker\Docker\resources\bin\docker.exe'
    if (-not (Test-Path -LiteralPath $docker)) {
        throw "docker.exe was not found at $docker"
    }

    if (-not (Test-DockerReady -Docker $docker)) {
        & $docker desktop start | Out-Host
        for ($i = 0; $i -lt 24; $i++) {
            Start-Sleep -Seconds 5
            if (Test-DockerReady -Docker $docker) {
                break
            }
            Write-Host ("Waiting for Docker Desktop engine... {0}/24" -f ($i + 1))
        }
    }

    if (-not (Test-DockerReady -Docker $docker)) {
        throw 'Docker Desktop is not running or the Docker engine pipe is unavailable.'
    }

    $archiveContainer = "/workspace/.bb10-build/wpewebkit/$archiveName"
    $releaseContainer = '/workspace/.bb10-build/wpewebkit'

    & $docker --context desktop-linux run --rm --pull=never `
        -v "${ProjectPath}:/workspace" `
        -w /workspace `
        $ExtractImage `
        tar -xJf $archiveContainer -C $releaseContainer

    if ($LASTEXITCODE -ne 0) {
        throw "Docker tar extraction failed with exit code $LASTEXITCODE"
    }
}

if (-not (Test-Path -LiteralPath $archivePath)) {
    Write-Host "Downloading $url"
    $curl = Join-Path $env:SystemRoot 'System32\curl.exe'
    if (Test-Path -LiteralPath $curl) {
        & $curl -L --fail --output $archivePath $url
        if ($LASTEXITCODE -ne 0) {
            throw "curl failed with exit code $LASTEXITCODE"
        }
    } else {
        Invoke-WebRequest -Uri $url -OutFile $archivePath
    }
} else {
    Write-Host "Using existing archive: $archivePath"
}

if (-not (Test-Path -LiteralPath $sourcePath)) {
    Write-Host "Extracting $archivePath"
    & tar -xf $archivePath -C $releaseRoot
    if ($LASTEXITCODE -ne 0) {
        Write-Host "Windows tar failed with exit code $LASTEXITCODE; retrying extraction in Docker."
        Invoke-DockerExtract
    }
} else {
    Write-Host "Using existing source directory: $sourcePath"
}

$required = @(
    'CMakeLists.txt',
    'Source\JavaScriptCore',
    'Source\WTF',
    'Source\bmalloc',
    'Source\cmake'
)

$missing = @()
foreach ($entry in $required) {
    $candidate = Join-Path $sourcePath $entry
    if (-not (Test-Path -LiteralPath $candidate)) {
        $missing += $entry
    }
}

if ($missing.Count -gt 0) {
    Write-Host 'Missing expected source entries:'
    foreach ($entry in $missing) {
        Write-Host "  $entry"
    }
    throw "WPE WebKit release $Version is incomplete for the JSC source gate."
}

Write-Host "WPE WebKit release source gate OK:"
Write-Host "  version: $Version"
Write-Host "  path:    $sourcePath"
Write-Host "  rel:     .bb10-build\wpewebkit\wpewebkit-$Version"
