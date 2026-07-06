param(
    [string]$ProjectPath = 'C:\bb10dev\BB10Browser',
    [string]$Image = 'bb10browser-jsc-host:22.04',
    [string]$ToolchainRoot = '/work/tgxbb10-gcc9/root/qnx800',
    [string]$WebKitSourceRel = '.bb10-build\wpewebkit\wpewebkit-2.40.5',
    [string]$BuildRel = '.bb10-build\wpe-gcc9\configure-wpe-2.40.5-minimal',
    [string]$ICUPrefixRel = '.bb10-build\icu\qnx-arm-icu-66_1',
    [string]$WPEDepsPrefixRel = '.bb10-build\wpe-deps\qnx-arm',
    [int]$Jobs = 4,
    [string]$ContainerName = 'bb10browser-wpe-minimal-build-2405',
    [string]$WorkspaceVolumeName = 'bb10browser-workspace-2405',
    [string]$LogRel = '.bb10-build\logs'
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
$buildContainer = '/workspace/' + ($BuildRel -replace '\\', '/')
$webkitSourceContainer = '/workspace/' + ($WebKitSourceRel -replace '\\', '/')
$icuPrefixContainer = '/workspace/' + ($ICUPrefixRel -replace '\\', '/')
$wpeDepsPrefixContainer = '/workspace/' + ($WPEDepsPrefixRel -replace '\\', '/')
$buildHostRel = $BuildRel -replace '\\', '/'
$webkitSourceHostRel = $WebKitSourceRel -replace '\\', '/'
$icuPrefixHostRel = $ICUPrefixRel -replace '\\', '/'
$wpeDepsPrefixHostRel = $WPEDepsPrefixRel -replace '\\', '/'
$logDir = Join-Path $ProjectPath $LogRel
New-Item -ItemType Directory -Force -Path $logDir | Out-Null
$stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$logPath = Join-Path $logDir ("wpe-minimal-build-volume-{0}.log" -f $stamp)
$containerLog = '/workspace/' + (($LogRel -replace '\\', '/') + "/wpe-minimal-build-volume-${stamp}.log").TrimStart('/')
$hostLog = '/host-workspace/' + (($LogRel -replace '\\', '/') + "/wpe-minimal-build-volume-${stamp}.log").TrimStart('/')
$syncScriptPath = Join-Path $logDir ("wpe-volume-sync-{0}.sh" -f $stamp)
$syncScriptContainer = '/host-workspace/' + (($LogRel -replace '\\', '/') + "/wpe-volume-sync-${stamp}.sh").TrimStart('/')

$existingContainer = & $docker --context $context ps -a `
    --filter "name=^/$ContainerName$" `
    --format '{{.Status}}'

if (-not [string]::IsNullOrWhiteSpace(($existingContainer | Out-String))) {
    $previousLog = Join-Path $logDir ("wpe-minimal-build-volume-previous-container-{0}.log" -f $stamp)
    $oldErrorActionPreference = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    & $docker --context $context logs $ContainerName 2>&1 | Set-Content -Path $previousLog -Encoding UTF8
    $ErrorActionPreference = $oldErrorActionPreference
    Write-Host "Saved previous container log: $previousLog"
    & $docker --context $context rm -f $ContainerName | Out-Host
}

& $docker --context $context volume create $WorkspaceVolumeName | Out-Host

$syncName = "${ContainerName}-sync"
$existingSync = & $docker --context $context ps -a `
    --filter "name=^/$syncName$" `
    --format '{{.Status}}'
if (-not [string]::IsNullOrWhiteSpace(($existingSync | Out-String))) {
    & $docker --context $context rm -f $syncName | Out-Host
}

$syncScript = @'
set -euo pipefail
mkdir -p /workspace
cd /host-workspace
tar --exclude='./.git' --exclude='./.bb10-build' -cpf - . | tar -xpf - -C /workspace
for p in "$SYNC_WEBKIT_SOURCE_REL" "$SYNC_BUILD_REL" "$SYNC_ICU_PREFIX_REL" "$SYNC_WPE_DEPS_PREFIX_REL"; do
    if [ ! -e "$p" ]; then
        echo "SYNC_MISSING:$p" >&2
        exit 31
    fi
    mkdir -p "/workspace/$(dirname "$p")"
    tar -cpf - "$p" | tar -xpf - -C /workspace
done
selected_count=$(find /workspace/.bb10-build -mindepth 1 | wc -l)
selected_kb=$(du -sk /workspace/.bb10-build | awk '{print $1}')
echo "SYNC_SELECTED_COUNT:${selected_count}"
echo "SYNC_SELECTED_KB:${selected_kb}"
test -e "/workspace/$SYNC_WEBKIT_SOURCE_REL"
test -e "/workspace/$SYNC_BUILD_REL"
'@
Set-Content -Path $syncScriptPath -Value $syncScript -Encoding ASCII
$syncCommand = "tr -d '\r' < $syncScriptContainer > /tmp/wpe-volume-sync.sh; bash /tmp/wpe-volume-sync.sh"

Write-Host "Syncing host project to volume ${WorkspaceVolumeName}..."
& $docker --context $context run `
    --pull=never `
    --rm `
    --name $syncName `
    -e "SYNC_WEBKIT_SOURCE_REL=$webkitSourceHostRel" `
    -e "SYNC_BUILD_REL=$buildHostRel" `
    -e "SYNC_ICU_PREFIX_REL=$icuPrefixHostRel" `
    -e "SYNC_WPE_DEPS_PREFIX_REL=$wpeDepsPrefixHostRel" `
    -v "${WorkspaceVolumeName}:/workspace" `
    -v "${ProjectPath}:/host-workspace:ro" `
    $Image `
    bash -lc $syncCommand
if ($LASTEXITCODE -ne 0) {
    throw "Workspace volume sync failed."
}

$bashCommand = "mkdir -p /workspace/.bb10-build/logs /host-workspace/.bb10-build/logs; set -o pipefail; /workspace/tools/wpe/wpe-minimal-build-probe.sh 2>&1 | tee $containerLog $hostLog"
$dockerArgs = @(
    '--context', $context,
    'run',
    '--pull=never',
    '-d',
    '--name', $ContainerName,
    '-e', "BB10_GCC9_ROOT=$ToolchainRoot",
    '-e', "WEBKIT_SOURCE=$webkitSourceContainer",
    '-e', "WPE_BUILD_DIR=$buildContainer",
    '-e', "WPE_ICU_PREFIX=$icuPrefixContainer",
    '-e', "WPE_DEPS_PREFIX=$wpeDepsPrefixContainer",
    '-e', "WPE_JOBS=$Jobs",
    '-v', 'bb10-gcc9-work:/work',
    '-v', "${WorkspaceVolumeName}:/workspace",
    '-v', "${ProjectPath}:/host-workspace",
    '-w', '/workspace',
    $Image,
    'bash',
    '-lc',
    $bashCommand
)

$containerId = & $docker @dockerArgs
if ($LASTEXITCODE -ne 0 -or [string]::IsNullOrWhiteSpace(($containerId | Out-String))) {
    throw "Detached WPE minimal build container failed to start."
}

Write-Host "DETACHED_WPE_MINIMAL_CONTAINER:$ContainerName"
Write-Host "DETACHED_WPE_MINIMAL_ID:$containerId"
Write-Host "DETACHED_WPE_MINIMAL_VOLUME:$WorkspaceVolumeName"
Write-Host "DETACHED_WPE_MINIMAL_LOG:$logPath"
Write-Host "DETACHED_WPE_MINIMAL_WEBKIT:$webkitSourceContainer"
Write-Host "DETACHED_WPE_MINIMAL_BUILD:$buildContainer"
