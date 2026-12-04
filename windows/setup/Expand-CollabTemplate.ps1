# Dot-sourced by the setup scripts (Install-Collab.ps1, Test-Collab.ps1, Set-CollabCable.ps1, New-CollabRdp.ps1).
# Expand-CollabTemplate: text of a *.template.md file with every {{NAME}} replaced by the setting of that name.
# Get-CollabCableAddress: address N of the cable network (1 = this PC, 2 = the Ubuntu machine).
$script:CollabPlaceholders = [ordered]@{
    ALIAS = 'Alias'; HOST_NAME = 'HostName'; OWNER = 'Owner'; ADMIN = 'Admin'
    MAC = 'Mac'; WIRED_INTERFACE = 'WiredInterface'; WINDOWS_ADAPTER = 'WindowsAdapter'; CABLE_NETWORK = 'CableNetwork'
}
function Expand-CollabTemplate([string]$Path, $Settings) {
    $text = [IO.File]::ReadAllText($Path)   # UTF-8 in every PowerShell version
    foreach ($name in $script:CollabPlaceholders.Keys) {
        $value = $Settings.($script:CollabPlaceholders[$name])
        if (-not $value) { $value = '(not set)' }
        $text = $text.Replace("{{$name}}", [string]$value)
    }
    if ($text -match '\{\{[A-Z_]+\}\}') { throw "Unknown placeholder $($Matches[0]) in $Path" }
    $text
}
$script:CableNetworkPattern = '^(\d{1,3}\.){3}\d{1,3}/([12]\d|30)$'
function Get-CollabCableAddress([string]$Network, [int]$N) {
    if ($Network -notmatch $script:CableNetworkPattern) { throw "Cable network '$Network': one IPv4 network, /30 or wider." }
    $ip, $len = $Network -split '/'
    $bytes = ([Net.IPAddress]::Parse($ip)).GetAddressBytes(); [Array]::Reverse($bytes)
    $all = [uint64]4294967295   # 32 bits set (a 0xFFFFFFFF literal would be the Int32 -1)
    [uint64]$mask = ($all -shl (32 - [int]$len)) -band $all
    [uint64]$value = (([uint64][BitConverter]::ToUInt32($bytes, 0)) -band $mask) + $N
    $out = [BitConverter]::GetBytes([uint32]$value); [Array]::Reverse($out)
    ([Net.IPAddress]::new($out)).ToString()
}
