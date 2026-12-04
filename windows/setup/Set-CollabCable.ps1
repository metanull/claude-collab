<#
    .SYNOPSIS
        Fixed IPv4 address on this PC's end of the direct cable, and the name <Alias>.cable for the Ubuntu machine's end.
        Run in an administrator PowerShell. Safe to run again.
    .DESCRIPTION
        Takes its values from <SkillDir>\collab.config.json (Install-Collab.ps1 -CableNetwork ... -WindowsAdapter ...):
        1. The adapter <WindowsAdapter> gets the first address of <CableNetwork>, with DHCP off and no gateway or DNS
           server (the cable only carries traffic between the two machines; the internet stays on the other adapter).
           Any other IPv4 address on that adapter (such as a link-local 169.254.x.x one) is removed.
        2. The hosts file gets '<second address> <Alias>.cable' (a copy of the file is kept as hosts.collab-bak, once).
           The home-network name <Alias> is not added: it resolves by itself (mDNS), and keeps working if DHCP changes it.
        3. The DNS cache is flushed.
        The Ubuntu side takes the second address with ubuntu/setup/setup-cable.sh (same network).
        -Undo removes the address, turns DHCP back on and deletes the hosts line. -WhatIf shows what it would do.
    .EXAMPLE
        .\Set-CollabCable.ps1 -WhatIf
#>
[CmdletBinding(SupportsShouldProcess)]
param(
    [switch]$Undo,
    [string]$SkillDir = "$env:USERPROFILE\.claude\skills\collab"
)
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\Expand-CollabTemplate.ps1"

$configPath = Join-Path $SkillDir 'collab.config.json'
if (-not (Test-Path $configPath)) { throw "No settings file ${configPath}: run Install-Collab.ps1 first." }
$s = Get-Content $configPath -Raw | ConvertFrom-Json
if (-not $s.CableNetwork) { throw "No CableNetwork in ${configPath}: run Install-Collab.ps1 -CableNetwork <network>/30 first." }
$adapter = if ($s.WindowsAdapter) { $s.WindowsAdapter } else { 'Ethernet' }
$prefix = [int]($s.CableNetwork -split '/')[1]
$mine = Get-CollabCableAddress $s.CableNetwork 1
$peer = Get-CollabCableAddress $s.CableNetwork 2
$name = "$($s.Alias).cable"
$null = Get-NetAdapter -Name $adapter   # throws if there is no such adapter

$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin -and -not $WhatIfPreference) { throw 'Run this in an administrator PowerShell (or add -WhatIf).' }

$hosts = "$env:SystemRoot\System32\drivers\etc\hosts"
$lines = [IO.File]::ReadAllLines($hosts)
$pattern = "^\s*\S+\s+$([regex]::Escape($name))(\s|$)"
$entry = "$peer $name"
function Write-Hosts([string[]]$NewLines, [string]$What) {
    if ($PSCmdlet.ShouldProcess($hosts, $What)) {
        if (-not (Test-Path "$hosts.collab-bak")) { Copy-Item $hosts "$hosts.collab-bak" }
        [IO.File]::WriteAllText($hosts, (($NewLines -join "`r`n") + "`r`n"), [Text.Encoding]::ASCII)
        "hosts    $What"
    }
}

if ($Undo) {
    if (Get-NetIPAddress -InterfaceAlias $adapter -IPAddress $mine -ErrorAction SilentlyContinue) {
        if ($PSCmdlet.ShouldProcess($adapter, "remove $mine and turn DHCP back on")) {
            Remove-NetIPAddress -InterfaceAlias $adapter -IPAddress $mine -Confirm:$false
            Set-NetIPInterface -InterfaceAlias $adapter -AddressFamily IPv4 -Dhcp Enabled
            "adapter  $adapter back to DHCP (with no DHCP server on the cable it takes a link-local address)"
        }
    } else { "adapter  $adapter does not have ${mine}: left as it is" }
    if ($lines -match $pattern) { Write-Hosts ($lines -notmatch $pattern) "removed the $name line" } else { "hosts    no $name line" }
    if (-not $WhatIfPreference) { ipconfig /flushdns | Out-Null }
    return
}

# 1. address
$current = @(Get-NetIPAddress -InterfaceAlias $adapter -AddressFamily IPv4 -ErrorAction SilentlyContinue)
$ok = $current | Where-Object { $_.IPAddress -eq $mine -and $_.PrefixLength -eq $prefix }
$others = $current | Where-Object { $_.IPAddress -ne $mine -or $_.PrefixLength -ne $prefix }
if ($ok -and -not $others -and (Get-NetIPInterface -InterfaceAlias $adapter -AddressFamily IPv4).Dhcp -eq 'Disabled') {
    "adapter  $adapter already has $mine/$prefix only, DHCP off"
} elseif ($PSCmdlet.ShouldProcess($adapter, "set $mine/$prefix, DHCP off, no gateway; remove $(@($others).Count) other IPv4 address(es)")) {
    Set-NetIPInterface -InterfaceAlias $adapter -AddressFamily IPv4 -Dhcp Disabled
    $others | Remove-NetIPAddress -Confirm:$false -ErrorAction SilentlyContinue
    if (-not $ok) { New-NetIPAddress -InterfaceAlias $adapter -IPAddress $mine -PrefixLength $prefix -AddressFamily IPv4 | Out-Null }
    "adapter  $adapter set to $mine/$prefix"
}

# 2. hosts entry
$present = @($lines -match $pattern)
if ($present.Count -eq 1 -and ($present[0].Trim() -split '\s+')[0] -eq $peer) { "hosts    $name -> $peer already present" }
else { Write-Hosts (@($lines -notmatch $pattern) + $entry) "set $name -> $peer" }

# 3.
if (-not $WhatIfPreference) { ipconfig /flushdns | Out-Null; "dns      cache flushed" }
''
"On the Ubuntu machine: sudo bash setup-cable.sh --cable $($s.CableNetwork)   (it takes $peer). Then: ping $name"
