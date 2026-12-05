# Points XSEmu Launcher at this repository's runner catalog (XSEmu's own list plus "Darner (RX 7900 GRE)"),
# or back at XSEmu's own list with -Undo. It sets one line in the launcher's settings.ini:
#   [runners]
#   catalogUrl=https://raw.githubusercontent.com/arashiyamaV/darner-7900gre-runner/main/xsemu/catalog.json
# The launcher reads that address alone in place of XSEmu's, and this repository rebuilds it from XSEmu's
# daily, so every other runner stays listed and pinned as XSEmu pins it.
#
#   Use-XSEmu-Catalog.cmd            switch to this catalog
#   Use-XSEmu-Catalog.cmd -Undo      back to XSEmu's own catalog
#
# Windows PowerShell 5.1 or PowerShell 7. ASCII only.
[CmdletBinding()]
param(
    [switch]$Undo,
    [string]$Url = 'https://raw.githubusercontent.com/arashiyamaV/darner-7900gre-runner/main/xsemu/catalog.json'
)
$ErrorActionPreference = 'Stop'

# The launcher's data folder: XSEMU_LAUNCHER_DATA, else Qt's AppLocalDataLocation for XSEmu/XSEmuLauncher.
$dir = if ($env:XSEMU_LAUNCHER_DATA) { $env:XSEMU_LAUNCHER_DATA } else { Join-Path $env:LOCALAPPDATA 'XSEmu\XSEmuLauncher' }
$ini = Join-Path $dir 'settings.ini'

if (Get-Process -Name 'XSEmuLauncher' -ErrorAction SilentlyContinue) {
    Write-Host 'XSEmu Launcher is open. Close it first (it writes settings.ini when it closes), then run this again.' -ForegroundColor Yellow
    exit 1
}
New-Item -ItemType Directory -Force $dir | Out-Null
$lines = New-Object System.Collections.Generic.List[string]
if (Test-Path -LiteralPath $ini) {
    foreach ($l in [IO.File]::ReadAllLines($ini)) { $lines.Add($l) }
    Copy-Item -LiteralPath $ini -Destination "$ini.bak" -Force
    Write-Host "Backup: $ini.bak"
}

# Find [runners] and any catalogUrl line in it.
$section = -1; $end = $lines.Count; $at = -1
for ($i = 0; $i -lt $lines.Count; $i++) {
    $t = $lines[$i].Trim()
    if ($t -match '^\[(.+)\]$') {
        if ($section -ge 0 -and $end -eq $lines.Count) { $end = $i }
        if ($Matches[1] -eq 'runners') { $section = $i; $end = $lines.Count }
        continue
    }
    if ($section -ge 0 -and $i -gt $section -and $i -lt $end -and $t -match '^catalogUrl\s*=') { $at = $i }
}

if ($Undo) {
    if ($at -ge 0) { $lines.RemoveAt($at); Write-Host 'Removed runners/catalogUrl: the launcher uses XSEmu''s own catalog again.' }
    else { Write-Host 'No runners/catalogUrl was set: the launcher already uses XSEmu''s own catalog.' }
} else {
    if ($Url -notmatch '^https://') { Write-Host 'The address must be https.' -ForegroundColor Red; exit 1 }
    $line = "catalogUrl=$Url"
    if ($at -ge 0) { $lines[$at] = $line }
    elseif ($section -ge 0) { $lines.Insert($end, $line) }
    else {
        if ($lines.Count -gt 0 -and $lines[$lines.Count - 1].Trim() -ne '') { $lines.Add('') }
        $lines.Add('[runners]'); $lines.Add($line)
    }
    Write-Host "Set runners/catalogUrl to $Url"
}
[IO.File]::WriteAllLines($ini, $lines)
Write-Host ''
Write-Host 'Open XSEmu Launcher, go to Runners and press Refresh list.'
if (-not $Undo) { Write-Host '"Darner (RX 7900 GRE)" is listed there: install it, then pick it under Runs with on the game.' }
