param(
    [string]$ProjectPath = 'C:\bb10dev\BB10Browser',
    [string]$Version = '2.52.4',
    [string]$BaseUrl = 'https://wpewebkit.org/releases'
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
        throw "tar failed with exit code $LASTEXITCODE"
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
