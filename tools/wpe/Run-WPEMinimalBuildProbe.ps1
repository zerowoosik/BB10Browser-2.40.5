param(
    [string]$ProjectPath = 'C:\bb10dev\BB10Browser',
    [string]$Image = 'bb10browser-jsc-host:22.04-glib-tools',
    [string]$ToolchainRoot = '/work/tgxbb10-gcc9/root/qnx800',
    [string]$WebKitSourceRel = '.bb10-build\wpewebkit\wpewebkit-2.40.5',
    [string]$BuildRel = '.bb10-build\wpe-gcc9\configure-wpe-2.40.5-minimal',
    [string]$ICUPrefixRel = '.bb10-build\icu\qnx-arm-icu-66_1',
    [string]$WPEDepsPrefixRel = '.bb10-build\wpe-deps\qnx-arm',
    [int]$Jobs = 4,
    [string]$ContainerName = 'bb10browser-wpe-minimal-build',
    [string]$WorkspaceVolume = 'bb10browser-workspace',
    [switch]$UseHostWorkspace,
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

$buildContainer = '/workspace/' + ($BuildRel -replace '\\', '/')
$webkitSourceContainer = '/workspace/' + ($WebKitSourceRel -replace '\\', '/')
$icuPrefixContainer = '/workspace/' + ($ICUPrefixRel -replace '\\', '/')
$wpeDepsPrefixContainer = '/workspace/' + ($WPEDepsPrefixRel -replace '\\', '/')
$logDir = Join-Path $ProjectPath $LogRel
New-Item -ItemType Directory -Force -Path $logDir | Out-Null
$logPath = Join-Path $logDir ("wpe-minimal-build-{0}.log" -f (Get-Date -Format 'yyyyMMdd-HHmmss'))
Write-Host "WPE minimal build log: $logPath"

$existingContainer = & $docker --context $context ps -a `
    --filter "name=^/$ContainerName$" `
    --format '{{.Status}}'

if (-not [string]::IsNullOrWhiteSpace(($existingContainer | Out-String))) {
    $status = ($existingContainer | Select-Object -First 1)
    if ($status -like 'Up*') {
        throw "WPE minimal build container is already running: $ContainerName ($status)"
    }

    $previousLog = Join-Path $logDir ("wpe-minimal-build-previous-container-{0}.log" -f (Get-Date -Format 'yyyyMMdd-HHmmss'))
    try {
        & $docker --context $context logs $ContainerName *> $previousLog
        if ($LASTEXITCODE -eq 0) {
            Write-Host "Saved previous container log: $previousLog"
        } else {
            Write-Warning "Could not save previous container log for $ContainerName (docker logs exit code $LASTEXITCODE); continuing."
            Remove-Item -LiteralPath $previousLog -ErrorAction SilentlyContinue
        }
    } catch {
        Write-Warning "Could not save previous container log for $ContainerName; continuing. $($_.Exception.Message)"
        Remove-Item -LiteralPath $previousLog -ErrorAction SilentlyContinue
    }
    & $docker --context $context rm $ContainerName | Out-Host
}

$workspaceMount = "${WorkspaceVolume}:/workspace"
$scriptPath = '/host-project/tools/wpe/wpe-minimal-build-probe.sh'
$hostProjectMount = "${ProjectPath}:/host-project"

if ($UseHostWorkspace) {
    $workspaceMount = "${ProjectPath}:/workspace"
    $scriptPath = '/workspace/tools/wpe/wpe-minimal-build-probe.sh'
    $hostProjectMount = $null
}

Write-Host "WPE workspace mount: $workspaceMount"
Write-Host "WPE probe script: $scriptPath"

$dockerArgs = @(
    '--context', $context,
    'run',
    '--pull=never',
    '--name', $ContainerName,
    '-e', "BB10_GCC9_ROOT=$ToolchainRoot",
    '-e', "WEBKIT_SOURCE=$webkitSourceContainer",
    '-e', "WPE_BUILD_DIR=$buildContainer",
    '-e', "WPE_ICU_PREFIX=$icuPrefixContainer",
    '-e', "WPE_DEPS_PREFIX=$wpeDepsPrefixContainer",
    '-e', "WPE_JOBS=$Jobs",
    '-v', 'bb10-gcc9-work:/work',
    '-v', $workspaceMount
)

if (-not [string]::IsNullOrWhiteSpace($hostProjectMount)) {
    $dockerArgs += @('-v', $hostProjectMount)
}

$dockerArgs += @(
    '-w', '/workspace',
    $Image,
    'bash',
    $scriptPath
)

& $docker @dockerArgs 2>&1 | Tee-Object -FilePath $logPath
$dockerExitCode = $LASTEXITCODE

if ($dockerExitCode -ne 0) {
    Write-Host "Container preserved for inspection: $ContainerName"
    throw "WPE minimal build probe failed with exit code $dockerExitCode. Log: $logPath"
}

Write-Host "Container preserved for inspection: $ContainerName"
Write-Host "WPE minimal build log saved: $logPath"
