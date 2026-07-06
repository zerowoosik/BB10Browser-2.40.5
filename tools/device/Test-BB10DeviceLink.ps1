param(
    [string[]]$DeviceHosts = @('169.254.0.1', '169.254.0.2', '169.254.93.11'),
    [string]$PuttyDir = 'C:\bb10dev\bb10ssh\putty',
    [string]$KeyPath = 'C:\bb10dev\bb10ssh\private.ppk',
    [string]$OpenSshKeyPath = 'C:\bb10dev\bb10ssh\private.pem',
    [string]$DeviceUser = 'root',
    [int]$OpenSshTimeoutSeconds = 6
)

$ErrorActionPreference = 'Continue'

$plink = Join-Path $PuttyDir 'PLINK.EXE'

Write-Host '--- IPv4 link-local / likely USB interfaces ---'
Get-NetIPAddress -AddressFamily IPv4 |
    Where-Object {
        $_.IPAddress -like '169.254.*' -or
        $_.InterfaceAlias -match 'BlackBerry|RNDIS|USB|Ethernet'
    } |
    Select-Object InterfaceAlias, InterfaceIndex, IPAddress, PrefixLength, SkipAsSource, AddressState |
    Format-Table -AutoSize

Write-Host '--- 169.254 routes ---'
Get-NetRoute -AddressFamily IPv4 |
    Where-Object { $_.DestinationPrefix -like '169.254*' -or $_.NextHop -like '169.254*' } |
    Sort-Object DestinationPrefix, RouteMetric |
    Select-Object DestinationPrefix, NextHop, InterfaceAlias, InterfaceIndex, RouteMetric |
    Format-Table -AutoSize

Write-Host '--- neighbors ---'
Get-NetNeighbor -AddressFamily IPv4 |
    Where-Object { $_.IPAddress -like '169.254.*' } |
    Select-Object IPAddress, InterfaceAlias, InterfaceIndex, LinkLayerAddress, State |
    Format-Table -AutoSize

$neighborHosts = Get-NetNeighbor -AddressFamily IPv4 |
    Where-Object { $_.IPAddress -like '169.254.*' } |
    Select-Object -ExpandProperty IPAddress
$allHosts = @($DeviceHosts + $neighborHosts) | Select-Object -Unique

Write-Host '--- selected routes ---'
foreach ($hostName in $allHosts) {
    Write-Host "### $hostName"
    Find-NetRoute -RemoteIPAddress $hostName -ErrorAction SilentlyContinue |
        Select-Object InterfaceAlias, InterfaceIndex, IPAddress, DestinationPrefix, RouteMetric |
        Format-List
}

Write-Host '--- TCP port 22 scan ---'
foreach ($hostName in $allHosts) {
    $ok = Test-NetConnection $hostName -Port 22 -InformationLevel Quiet -WarningAction SilentlyContinue
    Write-Host "$hostName port22=$ok"
}

if ((Test-Path -LiteralPath $plink) -and (Test-Path -LiteralPath $KeyPath)) {
    Write-Host "--- PuTTY PLINK check: $DeviceUser@$($DeviceHosts[0]) ---"
    & $plink -batch -ssh "$DeviceUser@$($DeviceHosts[0])" -i $KeyPath "echo DEVICE_PLINK_OK; date"
    Write-Host "PLINK_EXIT=$LASTEXITCODE"
}

$usbSource = Get-NetIPAddress -AddressFamily IPv4 |
    Where-Object {
        $_.IPAddress -like '169.254.*' -and
        $_.InterfaceAlias -ne 'Tailscale' -and
        $_.AddressState -eq 'Preferred'
    } |
    Sort-Object InterfaceMetric |
    Select-Object -First 1

if ($usbSource -and (Test-Path -LiteralPath $OpenSshKeyPath)) {
    Write-Host "--- OpenSSH source-bound check from $($usbSource.IPAddress) ---"
    & C:\Windows\System32\OpenSSH\ssh.exe `
        -b $usbSource.IPAddress `
        -i $OpenSshKeyPath `
        -o IdentitiesOnly=yes `
        -o StrictHostKeyChecking=no `
        -o UserKnownHostsFile=NUL `
        -o ConnectTimeout=$OpenSshTimeoutSeconds `
        -o HostKeyAlgorithms=+ssh-rsa `
        -o PubkeyAcceptedAlgorithms=+ssh-rsa `
        "$DeviceUser@$($DeviceHosts[0])" `
        "echo DEVICE_OPENSSH_OK; date"
    Write-Host "OPENSSH_EXIT=$LASTEXITCODE"
}
