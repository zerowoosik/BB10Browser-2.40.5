param(
    [string]$ProjectPath = 'C:\bb10dev\BB10Browser',
    [string]$Remote = 'https://github.com/WebKit/WebKit.git',
    [string]$Ref = 'main',
    [string]$CheckoutName = 'WebKit',
    [switch]$FullCheckout,
    [switch]$Update
)

$ErrorActionPreference = 'Stop'

if (-not (Test-Path -LiteralPath $ProjectPath)) {
    throw "Project path does not exist: $ProjectPath"
}

$sourceRoot = Join-Path $ProjectPath '.bb10-build\webkit'
$checkoutPath = Join-Path $sourceRoot $CheckoutName
$git = 'git'

New-Item -ItemType Directory -Force $sourceRoot | Out-Null

function Invoke-Git {
    param([Parameter(ValueFromRemainingArguments = $true)][string[]]$Args)

    & $git @Args
    if ($LASTEXITCODE -ne 0) {
        throw "git $($Args -join ' ') failed with exit code $LASTEXITCODE"
    }
}

if (-not (Test-Path -LiteralPath (Join-Path $checkoutPath '.git'))) {
    Write-Host "Cloning WebKit source into $checkoutPath"
    Invoke-Git clone --filter=blob:none --no-checkout --single-branch --branch $Ref $Remote $checkoutPath

    if (-not $FullCheckout) {
        Push-Location $checkoutPath
        try {
            Invoke-Git sparse-checkout init --no-cone
            Invoke-Git sparse-checkout set `
                '/CMakeLists.txt' `
                '/Source/JavaScriptCore/' `
                '/Source/WTF/' `
                '/Source/bmalloc/' `
                '/Source/cmake/' `
                '/Tools/Scripts/' `
                '/Tools/jsc/' `
                '/JSTests/stress/'
        } finally {
            Pop-Location
        }
    }

    Invoke-Git -C $checkoutPath checkout $Ref
} else {
    Write-Host "Using existing WebKit checkout at $checkoutPath"
    if ($Update) {
        Invoke-Git -C $checkoutPath fetch --filter=blob:none origin $Ref
        Invoke-Git -C $checkoutPath checkout $Ref
        Invoke-Git -C $checkoutPath pull --ff-only origin $Ref
    }
}

$head = (& $git -C $checkoutPath rev-parse HEAD).Trim()
$short = (& $git -C $checkoutPath rev-parse --short HEAD).Trim()
$branch = (& $git -C $checkoutPath rev-parse --abbrev-ref HEAD).Trim()

Write-Host "WebKit checkout:"
Write-Host "  path:   $checkoutPath"
Write-Host "  remote: $Remote"
Write-Host "  ref:    $branch"
Write-Host "  head:   $head"

$required = @(
    'CMakeLists.txt',
    'Source\JavaScriptCore',
    'Source\WTF',
    'Source\bmalloc',
    'Source\cmake'
)

$missing = @()
foreach ($entry in $required) {
    $candidate = Join-Path $checkoutPath $entry
    if (-not (Test-Path -LiteralPath $candidate)) {
        $missing += $entry
    }
}

if ($missing.Count -gt 0) {
    Write-Host 'Missing expected source entries:'
    foreach ($entry in $missing) {
        Write-Host "  $entry"
    }
    throw 'WebKit checkout is incomplete for the JSC source gate.'
}

Write-Host "WebKit JSC source gate OK: $short"
