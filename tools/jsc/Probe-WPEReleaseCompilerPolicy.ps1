param(
    [string]$ProjectPath = 'C:\bb10dev\BB10Browser',
    [string[]]$Versions = @('2.52.4', '2.50.6', '2.48.7', '2.46.7', '2.44.4', '2.42.5'),
    [string]$BaseUrl = 'https://wpewebkit.org/releases',
    [string]$ExtractImage = 'bb10browser-jsc-host:22.04'
)

$ErrorActionPreference = 'Stop'

if (-not (Test-Path -LiteralPath $ProjectPath)) {
    throw "Project path does not exist: $ProjectPath"
}

$releaseRoot = Join-Path $ProjectPath '.bb10-build\wpewebkit'
New-Item -ItemType Directory -Force $releaseRoot | Out-Null

$docker = 'C:\Program Files\Docker\Docker\resources\bin\docker.exe'
if (-not (Test-Path -LiteralPath $docker)) {
    throw "docker.exe was not found at $docker"
}

function Test-DockerReady {
    $check = '"' + $docker + '" --context desktop-linux info >NUL 2>NUL'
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

$versionList = @()
foreach ($versionArg in $Versions) {
    $versionList += ($versionArg -split ',')
}
$versionList = $versionList | ForEach-Object { $_.Trim() } | Where-Object { $_ }

foreach ($version in $versionList) {
    $archiveName = "wpewebkit-$version.tar.xz"
    $archivePath = Join-Path $releaseRoot $archiveName
    $url = "$BaseUrl/$archiveName"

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
    }

    $archiveContainer = "/workspace/.bb10-build/wpewebkit/$archiveName"
    $prefix = "wpewebkit-$version"
    $probe = @"
set -euo pipefail
echo '## wpewebkit-$version'
echo '# CMakeLists'
tar -xJf '$archiveContainer' -O '$prefix/CMakeLists.txt' | sed -n '1,28p'
echo '# WebKitCommon compiler policy'
tar -xJf '$archiveContainer' -O '$prefix/Source/cmake/WebKitCommon.cmake' | grep -n -E 'GCC|Clang|CMAKE_(C|CXX)_COMPILER|compiler|VERSION' | sed -n '1,80p'
"@

    $probe = $probe -replace "`r`n", "`n"

    & $docker --context desktop-linux run --rm --pull=never `
        -v "${ProjectPath}:/workspace" `
        -w /workspace `
        $ExtractImage `
        bash -lc $probe

    if ($LASTEXITCODE -ne 0) {
        throw "Compiler policy probe failed for WPE WebKit $version with exit code $LASTEXITCODE"
    }
}
