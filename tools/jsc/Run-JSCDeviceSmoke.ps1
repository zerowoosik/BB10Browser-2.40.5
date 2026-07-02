param(
    [string]$ProjectPath = 'C:\bb10dev\BB10Browser',
    [string]$BundleTarRel = '.bb10-build\jsc-runtime\qnx-arm-jsc-smoke.tar.gz',
    [string]$PuttyDir = 'C:\bb10dev\bb10ssh\putty',
    [string]$KeyPath = 'C:\bb10dev\bb10ssh\private.ppk',
    [string]$DeviceHost = '169.254.0.1',
    [string]$DeviceUser = 'root',
    [string]$RemoteBase = '/accounts/1000/shared/misc/BB10Browser',
    [switch]$CheckOnly,
    [switch]$SkipCopy
)

$ErrorActionPreference = 'Stop'

$plink = Join-Path $PuttyDir 'PLINK.EXE'
$pscp = Join-Path $PuttyDir 'PSCP.EXE'

foreach ($path in @($ProjectPath, $plink, $pscp, $KeyPath)) {
    if (-not (Test-Path -LiteralPath $path)) {
        throw "Missing required path: $path"
    }
}

$bundleTar = Join-Path $ProjectPath $BundleTarRel
if (-not (Test-Path -LiteralPath $bundleTar)) {
    throw "Runtime bundle tar not found: $bundleTar. Run tools\jsc\Run-JSCRuntimeBundle.ps1 first."
}

$target = "$DeviceUser@$DeviceHost"
$remoteTar = "$RemoteBase/qnx-arm-jsc-smoke.tar.gz"
$remoteBundle = "$RemoteBase/qnx-arm-jsc-smoke"

Write-Host "Checking BB10 device SSH: $target"
& $plink -batch -ssh $target -i $KeyPath "echo DEVICE_SSH_OK; uname -a; mkdir -p $RemoteBase"
if ($LASTEXITCODE -ne 0) {
    throw "BB10 device SSH check failed with exit code $LASTEXITCODE"
}

if ($CheckOnly) {
    Write-Host "Device check OK"
    exit 0
}

if (-not $SkipCopy) {
    Write-Host "Copying runtime bundle: $bundleTar -> ${target}:$remoteTar"
    & $pscp -batch -scp -i $KeyPath $bundleTar "$($target):$remoteTar"
    if ($LASTEXITCODE -ne 0) {
        throw "PSCP runtime bundle copy failed with exit code $LASTEXITCODE"
    }
}

$run = "cd $RemoteBase && rm -rf $remoteBundle && tar -xzf $remoteTar && cd $remoteBundle && ./run-jsc-smoke.sh"
Write-Host "Running JSC smoke on BB10..."
& $plink -batch -ssh $target -i $KeyPath $run
if ($LASTEXITCODE -ne 0) {
    throw "JSC device smoke failed with exit code $LASTEXITCODE"
}

Write-Host "JSC device smoke OK"
