param(
    [string]$ProjectPath = 'C:\bb10dev\BB10Browser',
    [string]$Image = 'bb10browser-jsc-host:22.04-glib-tools',
    [string]$WorkspaceVolume = 'bb10browser-workspace',
    [string]$ToolchainVolume = 'bb10-gcc9-work',
    [string]$ContainerName = 'bb10browser-soup3-runtime-verify'
)

$ErrorActionPreference = 'Stop'
$docker = 'C:\Program Files\Docker\Docker\resources\bin\docker.exe'
$context = 'desktop-linux'

if (-not (Test-Path -LiteralPath $docker)) { throw "docker.exe was not found at $docker" }
if (-not (Test-Path -LiteralPath $ProjectPath)) { throw "Project path does not exist: $ProjectPath" }

$existing = & $docker --context $context ps -a --filter "name=^/$ContainerName$" --format '{{.Names}}'
if (-not [string]::IsNullOrWhiteSpace(($existing | Out-String))) {
    & $docker --context $context rm -f $ContainerName | Out-Null
}

try {
    & $docker --context $context create `
        --name $ContainerName `
        -v "${ToolchainVolume}:/work" `
        -v "${WorkspaceVolume}:/workspace" `
        -w /workspace `
        $Image bash /workspace/tools/wpe/wpe-soup3-runtime-verify.sh | Out-Host
    if ($LASTEXITCODE -ne 0) { throw "verification container creation failed: $LASTEXITCODE" }

    & $docker --context $context cp (Join-Path $ProjectPath 'tools\.') "${ContainerName}:/workspace/tools"
    if ($LASTEXITCODE -ne 0) { throw "tools copy failed: $LASTEXITCODE" }

    & $docker --context $context start -a $ContainerName
    if ($LASTEXITCODE -ne 0) { throw "Soup3 runtime verification failed: $LASTEXITCODE" }
} finally {
    & $docker --context $context rm -f $ContainerName | Out-Null
}
