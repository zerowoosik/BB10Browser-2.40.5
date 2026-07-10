param(
    [string]$ProjectPath = 'C:\bb10dev\BB10Browser',
    [string]$BarRel = 'BB10Browser-Device-Debug.bar',
    [string]$PuttyDir = 'C:\bb10dev\bb10ssh\putty',
    [string]$KeyPath = 'C:\bb10dev\bb10ssh\private.ppk',
    [string]$DeviceHost = '169.254.0.1',
    [string]$DeviceUser = 'root',
    [string]$RemoteBarDir = '/var/android',
    [string]$SharedLogDir = '/accounts/1000/shared/misc/BB10browser',
    [string]$DebugLog = '/accounts/1000/shared/misc/BB10browser/debug.log',
    [int]$WaitForLogSeconds = 0,
    [switch]$CheckOnly,
    [switch]$SkipCopy,
    [switch]$SkipInstall,
    [switch]$TailLogOnly,
    [switch]$ClearLogBeforeInstall
)

$ErrorActionPreference = 'Stop'

$plink = Join-Path $PuttyDir 'PLINK.EXE'
$pscp = Join-Path $PuttyDir 'PSCP.EXE'

foreach ($path in @($ProjectPath, $plink, $pscp, $KeyPath)) {
    if (-not (Test-Path -LiteralPath $path)) {
        throw "Missing required path: $path"
    }
}

$bar = Join-Path $ProjectPath $BarRel
if (-not (Test-Path -LiteralPath $bar)) {
    throw "BAR not found: $bar. Build it with: make.exe package-wpe-smoke"
}

$barName = Split-Path $bar -Leaf
$target = "$DeviceUser@$DeviceHost"
$remoteBar = "$RemoteBarDir/$barName"
$jobPath = "/pps/system/installer/upd/current/job.$barName"

function Invoke-Device {
    param(
        [Parameter(Mandatory=$true)]
        [string]$Command,
        [string]$Label = 'device command'
    )

    Write-Host "--- $Label ---"
    & $plink -batch -ssh $target -i $KeyPath $Command
    if ($LASTEXITCODE -ne 0) {
        throw "$Label failed with exit code $LASTEXITCODE"
    }
}

function Show-DebugLog {
    param([int]$TailLines = 160)

    Invoke-Device -Label 'debug log tail' -Command "if [ -f $DebugLog ]; then tail -n $TailLines $DebugLog; else echo DEBUG_LOG_MISSING:$DebugLog; fi"
}

Write-Host "Checking BB10 root SSH: $target"
Invoke-Device -Label 'ssh check' -Command "echo DEVICE_SSH_OK; date; uname -a"

if ($CheckOnly) {
    Write-Host 'Device SSH check OK'
    exit 0
}

if ($TailLogOnly) {
    Show-DebugLog
    exit 0
}

# b80: root mkdir plus umask 022 produced mode 2755 on Q5, preventing the
# access_shared app user from creating debug.log. Normalize the directory on
# every install while keeping ownership narrow; never chmod -R 777.
Invoke-Device -Label 'prepare shared runtime log directory' -Command (
    "mkdir -p $SharedLogDir; " +
    "chown root:1000_shared $SharedLogDir; chmod 2775 $SharedLogDir; " +
    "if [ -f $SharedLogDir/debug.log ]; then chmod 0664 $SharedLogDir/debug.log; fi; " +
    "if [ -f $SharedLogDir/touch.log ]; then chmod 0664 $SharedLogDir/touch.log; fi; " +
    "ls -ld $SharedLogDir"
)

if ($ClearLogBeforeInstall) {
    Invoke-Device -Label 'clear debug log' -Command "rm -f $DebugLog"
}

if (-not $SkipCopy) {
    Write-Host "--- copy BAR ---"
    Write-Host "$bar -> ${target}:$remoteBar"
    & $pscp -batch -scp -i $KeyPath $bar "$($target):$remoteBar"
    if ($LASTEXITCODE -ne 0) {
        throw "BAR copy failed with exit code $LASTEXITCODE"
    }
}

if (-not $SkipInstall) {
    $install = ". /base/scripts/sudtools.sh; " +
        "sud_install_package_2 -T 120 $remoteBar; " +
        "rc=`$?; echo SUD_RC:`$rc; " +
        "cat $jobPath 2>/dev/null; " +
        "exit `$rc"
    Invoke-Device -Label 'rooted BAR install' -Command $install
}

if ($WaitForLogSeconds -gt 0) {
    Write-Host "--- waiting for app log for up to $WaitForLogSeconds seconds ---"
    $deadline = (Get-Date).AddSeconds($WaitForLogSeconds)
    while ((Get-Date) -lt $deadline) {
        & $plink -batch -ssh $target -i $KeyPath "if [ -f $DebugLog ]; then tail -n 160 $DebugLog; fi" | Tee-Object -Variable logOutput
        if (($logOutput -join "`n") -match 'WPE_LOAD_(OK|FAIL)|JSC_SMOKE_(OK|FAIL)') {
            break
        }
        Start-Sleep -Seconds 3
    }
}

Show-DebugLog
Write-Host 'WPE rooted install/log smoke script completed'
