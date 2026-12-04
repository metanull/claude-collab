<#
    .SYNOPSIS
        Writes the remote desktop (.rdp) files for the Ubuntu machine's GNOME Remote Login. Safe to run again.
    .DESCRIPTION
        Takes its values from <SkillDir>\collab.config.json, so the files hold names, never addresses:
          <Alias>.rdp         the home network: HostName (default: Alias), resolved at each connection
          <Alias>.cable.rdp   the direct cable: <Alias>.cable (only when CableNetwork is set; Set-CollabCable.ps1)
        Each file sets:
          use redirection server name:i:1   needed: after the Ubuntu login, GNOME hands the connection over to the
                                            user's session; without it GNOME reports the handover as not secure
          username:s:<Owner>                the RDP user name, so mstsc does not offer the Windows account
          redirectclipboard:i:1             shared clipboard (text, and files through copy and paste)
          authentication level:i:2, prompt for credentials:i:1   check the server certificate, ask for the password
        No password is written: mstsc asks for it and can remember it in the Windows credential store.
        A file that already exists with the same content is left as it is; with other content it is replaced
        (a copy is kept as <name>.rdp.bak).
    .EXAMPLE
        .\New-CollabRdp.ps1                      # to the Desktop
        .\New-CollabRdp.ps1 -OutDir D:\rdp -WhatIf
#>
[CmdletBinding(SupportsShouldProcess)]
param(
    [string]$OutDir = [Environment]::GetFolderPath('Desktop'),
    [string]$SkillDir = "$env:USERPROFILE\.claude\skills\collab"
)
$ErrorActionPreference = 'Stop'
$configPath = Join-Path $SkillDir 'collab.config.json'
if (-not (Test-Path $configPath)) { throw "No settings file ${configPath}: run Install-Collab.ps1 first." }
$s = Get-Content $configPath -Raw | ConvertFrom-Json
if (-not $s.Alias -or -not $s.Owner) { throw "Alias and Owner must be set in $configPath." }
$hostName = if ($s.HostName) { $s.HostName } else { $s.Alias }

$targets = [ordered]@{ "$($s.Alias).rdp" = $hostName }
if ($s.CableNetwork) { $targets["$($s.Alias).cable.rdp"] = "$($s.Alias).cable" }

if (-not (Test-Path $OutDir)) { throw "Folder not found: $OutDir" }
foreach ($file in $targets.Keys) {
    $text = @(
        "full address:s:$($targets[$file])"
        'use redirection server name:i:1'
        'authentication level:i:2'
        'prompt for credentials:i:1'
        "username:s:$($s.Owner)"
        'redirectclipboard:i:1'
        'screen mode id:i:2'
    ) -join "`r`n"
    $text += "`r`n"
    $path = Join-Path $OutDir $file
    if ((Test-Path $path) -and [IO.File]::ReadAllText($path) -eq $text) { "rdp      same     $path"; continue }
    if ($PSCmdlet.ShouldProcess($path, "write remote desktop file for $($targets[$file])")) {
        if (Test-Path $path) { Copy-Item $path "$path.bak" -Force }
        [IO.File]::WriteAllText($path, $text, [Text.Encoding]::ASCII)
        "rdp      written  $path  ($($targets[$file]))"
    }
}
''
'Open a file, tick Clipboard in the security dialog Windows shows for unsigned .rdp files, enter the RDP password'
'(set on the Ubuntu machine with grdctl --system rdp set-credentials), then log in at the Ubuntu login screen.'
