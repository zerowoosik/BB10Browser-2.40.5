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
    [string]$WorkspaceVolumeName = 'bb10browser-workspace-2405-nobind',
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
$stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$containerLog = "/workspace/.bb10-build/logs/wpe-minimal-build-nobind-${stamp}.log"
$syncName = "${ContainerName}-sync"

function Invoke-DockerChecked {
    param([string[]]$DockerArgs)
    & $docker @DockerArgs
    if ($LASTEXITCODE -ne 0) {
        throw "docker command failed: $($DockerArgs -join ' ')"
    }
}

function Remove-ExactContainer {
    param([string]$Name)
    $existing = & $docker --context $context ps -a `
        --filter "name=^/$Name$" `
        --format '{{.Status}}'
    if (-not [string]::IsNullOrWhiteSpace(($existing | Out-String))) {
        & $docker --context $context rm -f $Name | Out-Host
        if ($LASTEXITCODE -ne 0) {
            throw "failed to remove container: $Name"
        }
    }
}

function Copy-DirectoryToContainer {
    param(
        [string]$Source,
        [string]$Destination
    )
    if (-not (Test-Path -LiteralPath $Source)) {
        throw "required source path is missing: $Source"
    }
    Invoke-DockerChecked -DockerArgs @('--context', $context, 'exec', $syncName, 'bash', '-lc', "mkdir -p '$Destination'")
    Invoke-DockerChecked -DockerArgs @('--context', $context, 'cp', '-L', $Source, "${syncName}:$Destination")
}

function Get-DockerSymlinkTarget {
    param([string]$Path)

    $output = & fsutil reparsepoint query $Path
    if ($LASTEXITCODE -ne 0) {
        throw "fsutil reparsepoint query failed: $Path"
    }

    $expectedLength = $null
    $bytes = New-Object System.Collections.Generic.List[byte]
    foreach ($line in $output) {
        if ($line -match ':\s*0x([0-9a-fA-F]+)\s*$') {
            $candidateLength = [Convert]::ToUInt32($matches[1], 16)
            if ($candidateLength -gt 0 -and $candidateLength -lt 65536) {
                $expectedLength = [int]$candidateLength
            }
        }
        if ($line -match '^\s*[0-9a-fA-F]{4}:\s+(.+)$') {
            foreach ($part in ($matches[1] -split '\s+')) {
                if ($part -match '^[0-9a-fA-F]{2}$') {
                    $bytes.Add([Convert]::ToByte($part, 16))
                }
            }
        }
    }

    if ($bytes.Count -le 4) {
        throw "could not parse Docker symlink reparse data: $Path"
    }

    $allBytes = $bytes.ToArray()
    if ($null -ne $expectedLength -and $allBytes.Length -gt $expectedLength) {
        $allBytes = $allBytes[0..($expectedLength - 1)]
    }

    if ($allBytes.Length -le 4) {
        throw "Docker symlink reparse data is too short: $Path"
    }

    $targetBytes = $allBytes[4..($allBytes.Length - 1)]
    $target = [System.Text.Encoding]::UTF8.GetString($targetBytes)
    if ([string]::IsNullOrWhiteSpace($target)) {
        throw "empty Docker symlink target: $Path"
    }
    return $target
}

function Restore-DockerSymlinks {
    param(
        [string]$SourceRoot,
        [string]$DestinationRoot
    )

    $resolvedRoot = (Resolve-Path -LiteralPath $SourceRoot).Path.TrimEnd('\')
    $links = Get-ChildItem -LiteralPath $SourceRoot -Recurse -Force -Attributes ReparsePoint
    foreach ($link in $links) {
        $relative = $link.FullName.Substring($resolvedRoot.Length).TrimStart('\') -replace '\\', '/'
        $target = Get-DockerSymlinkTarget $link.FullName
        $linkPath = "${DestinationRoot}/${relative}"
        $parent = Split-Path -Parent $linkPath
        Write-Host "Restoring symlink in volume: $linkPath -> $target"
        Invoke-DockerChecked -DockerArgs @('--context', $context, 'exec', $syncName, 'mkdir', '-p', $parent)
        Invoke-DockerChecked -DockerArgs @('--context', $context, 'exec', $syncName, 'rm', '-rf', $linkPath)
        Invoke-DockerChecked -DockerArgs @('--context', $context, 'exec', $syncName, 'ln', '-s', $target, $linkPath)
    }
}

Remove-ExactContainer $syncName
Remove-ExactContainer $ContainerName

Invoke-DockerChecked -DockerArgs @('--context', $context, 'volume', 'create', $WorkspaceVolumeName)

Write-Host "Starting no-bind sync container for volume ${WorkspaceVolumeName}..."
$syncId = & $docker --context $context run `
    --pull=never `
    -d `
    --name $syncName `
    -v "${WorkspaceVolumeName}:/workspace" `
    $Image `
    bash -lc 'sleep infinity'
if ($LASTEXITCODE -ne 0 -or [string]::IsNullOrWhiteSpace(($syncId | Out-String))) {
    throw "failed to start no-bind sync container"
}

try {
    Invoke-DockerChecked -DockerArgs @('--context', $context, 'exec', $syncName, 'bash', '-lc', 'mkdir -p /workspace/.bb10-build/wpewebkit /workspace/.bb10-build/wpe-gcc9 /workspace/.bb10-build/icu /workspace/.bb10-build/wpe-deps /workspace/.bb10-build/logs')

    Copy-DirectoryToContainer (Join-Path $ProjectPath 'tools') '/workspace'
    $webkitSourceHost = Join-Path $ProjectPath $WebKitSourceRel
    $buildHost = Join-Path $ProjectPath $BuildRel
    $icuHost = Join-Path $ProjectPath $ICUPrefixRel
    $wpeDepsHost = Join-Path $ProjectPath $WPEDepsPrefixRel
    Copy-DirectoryToContainer $webkitSourceHost '/workspace/.bb10-build/wpewebkit'
    Copy-DirectoryToContainer $buildHost '/workspace/.bb10-build/wpe-gcc9'
    Copy-DirectoryToContainer $icuHost '/workspace/.bb10-build/icu'
    Copy-DirectoryToContainer $wpeDepsHost '/workspace/.bb10-build/wpe-deps'

    Restore-DockerSymlinks $webkitSourceHost $webkitSourceContainer
    Restore-DockerSymlinks $buildHost $buildContainer
    Restore-DockerSymlinks $icuHost $icuPrefixContainer
    Restore-DockerSymlinks $wpeDepsHost $wpeDepsPrefixContainer

    Invoke-DockerChecked -DockerArgs @('--context', $context, 'exec', $syncName, 'bash', '-lc', "test -x /workspace/tools/wpe/wpe-minimal-build-probe.sh; test -d '$webkitSourceContainer'; test -d '$buildContainer'; selected_count=`$(find /workspace/.bb10-build -mindepth 1 | wc -l); selected_kb=`$(du -sk /workspace/.bb10-build | awk '{print `$1}'); echo SYNC_SELECTED_COUNT:`${selected_count}; echo SYNC_SELECTED_KB:`${selected_kb}")
}
finally {
    & $docker --context $context rm -f $syncName | Out-Host
}

$bashCommand = "mkdir -p /workspace/.bb10-build/logs; set -o pipefail; /workspace/tools/wpe/wpe-minimal-build-probe.sh 2>&1 | tee $containerLog"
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
Write-Host "DETACHED_WPE_MINIMAL_LOG:$containerLog"
Write-Host "DETACHED_WPE_MINIMAL_WEBKIT:$webkitSourceContainer"
Write-Host "DETACHED_WPE_MINIMAL_BUILD:$buildContainer"
