param(
    [string]$ProjectPath = 'C:\bb10dev\BB10Browser',
    [string]$Image = 'bb10browser-jsc-host:22.04-glib-tools',
    [string]$WorkspaceVolume = 'bb10browser-workspace',
    [string]$ToolchainVolume = 'bb10-gcc9-work',
    [int]$Jobs = 8,
    [switch]$Resume,
    [string]$ContainerName = 'bb10browser-wpe-2405-soup3-opt',
    [string]$LogRel = '.bb10-build\logs'
)

$ErrorActionPreference = 'Stop'
$docker = 'C:\Program Files\Docker\Docker\resources\bin\docker.exe'
$context = 'desktop-linux'

if (-not (Test-Path -LiteralPath $docker)) { throw "docker.exe was not found at $docker" }
if (-not (Test-Path -LiteralPath $ProjectPath)) { throw "Project path does not exist: $ProjectPath" }

$running = & $docker --context $context ps --filter "name=^/$ContainerName$" --format '{{.Status}}'
if (-not [string]::IsNullOrWhiteSpace(($running | Out-String))) {
    throw "Soup3 WPE build container is already running: $ContainerName ($running)"
}
$existing = & $docker --context $context ps -a --filter "name=^/$ContainerName$" --format '{{.Names}}'
if (-not [string]::IsNullOrWhiteSpace(($existing | Out-String))) {
    & $docker --context $context rm $ContainerName | Out-Host
}

$logDir = Join-Path $ProjectPath $LogRel
New-Item -ItemType Directory -Force -Path $logDir | Out-Null
$logPath = Join-Path $logDir ("wpe-2405-soup3-opt-{0}.log" -f (Get-Date -Format 'yyyyMMdd-HHmmss'))
$resumeValue = if ($Resume) { '1' } else { '0' }

& $docker --context $context create `
    --name $ContainerName `
    -e "WPE_JOBS=$Jobs" `
    -e "WPE_RESUME=$resumeValue" `
    -v "${ToolchainVolume}:/work" `
    -v "${WorkspaceVolume}:/workspace" `
    -w /workspace `
    $Image bash /workspace/tools/wpe/wpe-2405-soup3-opt-build.sh | Out-Host
if ($LASTEXITCODE -ne 0) { throw "docker create failed with exit code $LASTEXITCODE" }

& $docker --context $context cp (Join-Path $ProjectPath 'tools\.') "${ContainerName}:/workspace/tools"
if ($LASTEXITCODE -ne 0) { throw "docker cp of project tools failed with exit code $LASTEXITCODE" }

$oldPreference = $ErrorActionPreference
$ErrorActionPreference = 'Continue'
& $docker --context $context start -a $ContainerName 2>&1 | Tee-Object -FilePath $logPath
$buildExit = $LASTEXITCODE
$ErrorActionPreference = $oldPreference
if ($buildExit -ne 0) { throw "WPE Soup3 optimized build failed with exit code $buildExit. Log: $logPath" }

$exportContainer = "$ContainerName-export"
$existingExport = & $docker --context $context ps -a --filter "name=^/$exportContainer$" --format '{{.Names}}'
if (-not [string]::IsNullOrWhiteSpace(($existingExport | Out-String))) {
    & $docker --context $context rm -f $exportContainer | Out-Null
}
& $docker --context $context create --name $exportContainer -v "${WorkspaceVolume}:/workspace" $Image true | Out-Null
if ($LASTEXITCODE -ne 0) { throw "export container creation failed with exit code $LASTEXITCODE" }

$destination = Join-Path $ProjectPath '.bb10-build\wpe-soup3-opt'
if (Test-Path -LiteralPath $destination) { Remove-Item -LiteralPath $destination -Recurse -Force }
New-Item -ItemType Directory -Force -Path $destination | Out-Null
& $docker --context $context cp "${exportContainer}:/workspace/.bb10-build/wpe-gcc9/configure-wpe-2.40.5-soup3-opt/lib/." $destination
$copyExit = $LASTEXITCODE
if ($copyExit -ne 0) { throw "Soup3 WPE library export failed with exit code $copyExit" }

$bundleLib = Get-ChildItem -LiteralPath $destination -Filter 'libWPEWebKit-2.0.so.*' -File | Sort-Object Name | Select-Object -Last 1
if ($null -eq $bundleLib) { throw "exported WPE API 2.0 library is missing in $destination" }

$runtimeDestination = Join-Path $ProjectPath '.bb10-build\wpe-runtime\qnx-arm-wpe-soup3-opt'
if (Test-Path -LiteralPath $runtimeDestination) { Remove-Item -LiteralPath $runtimeDestination -Recurse -Force }
New-Item -ItemType Directory -Force -Path $runtimeDestination | Out-Null
& $docker --context $context cp "${exportContainer}:/workspace/.bb10-build/wpe-runtime/qnx-arm-wpe-soup3-opt/." $runtimeDestination
$runtimeCopyExit = $LASTEXITCODE
if ($runtimeCopyExit -ne 0) { throw "Soup3 WPE runtime export failed with exit code $runtimeCopyExit" }

$backendDestination = Join-Path $ProjectPath '.bb10-build\wpe-backend-bb10-soup3-opt'
if (Test-Path -LiteralPath $backendDestination) { Remove-Item -LiteralPath $backendDestination -Recurse -Force }
New-Item -ItemType Directory -Force -Path $backendDestination | Out-Null
& $docker --context $context cp "${exportContainer}:/workspace/.bb10-build/wpe-backend-bb10-soup3-opt/." $backendDestination
$backendCopyExit = $LASTEXITCODE
& $docker --context $context rm $exportContainer | Out-Null
if ($backendCopyExit -ne 0) { throw "Soup3 optimized WPE backend export failed with exit code $backendCopyExit" }

Write-Host "WPE_2405_SOUP3_OPT_EXPORT_OK library=$($bundleLib.FullName)"
Write-Host "WPE_2405_SOUP3_RUNTIME_EXPORT_OK root=$runtimeDestination"
Write-Host "WPE_2405_SOUP3_BACKEND_EXPORT_OK root=$backendDestination"
Write-Host "Soup3 WPE build log: $logPath"
