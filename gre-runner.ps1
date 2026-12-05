# Darner runner tuned for the AMD Radeon RX 7900 GRE (Navi 31, RDNA 3, 16 GB GDDR6, 256-bit, 80 CUs).
#
# A wrapper around `darner.exe play`. It changes nothing in darner.exe or in your game files. It:
#   1. checks this PC for the things that decide speed and stability on a 7900 GRE (Smart Access Memory /
#      Resizable BAR, GPU upload heaps, Windows build, GPU scheduling, RAM, page file, CPU, AMD's FSR files),
#   2. picks a picture profile (FSR 4 upscaling + FSR frame generation 2x, Series X) and the fastest
#      device-loss guard this card has been stable with,
#   3. runs the game, waits for it (and for darner.exe's own restarts) to end,
#   4. reads the play log: fps, stalls, and whether the card was lost (device removed). A loss on the fast
#      guard moves the next start down to the safe guard on its own.
#
#   Play-7900GRE.cmd                          double click: check, then play (asks once for the game exe)
#   gre-runner.ps1 -Check                     checks and the command only; nothing starts
#   gre-runner.ps1 -Preset balanced           quality (default) | balanced | performance | safe
#   gre-runner.ps1 -TitleCores fast           Intel hybrid CPUs: game threads on P-cores first (auto: A/B tests it)
#   gre-runner.ps1 -Rung fast                 force the fast device-loss guard (split) again; -Rung safe: relay 0
#   gre-runner.ps1 -Summary                   summary of the newest run's log
#   gre-runner.ps1 -Compare                   fps by preset, guard and core placement over all runs so far
#   gre-runner.ps1 -Set DARNER_X=1,DARNER_Y=2 add or override any Darner switch
#
# Windows PowerShell 5.1 or PowerShell 7. ASCII only on purpose (5.1 reads files without a BOM as ANSI).
[CmdletBinding()]
param(
    # The game's game_scarlett_master.exe (or its folder). Not given: DARNER_GAME_DIR, the last one used,
    # this folder, else asked.
    [string]$Game,
    # darner.exe. Not given: the last one used, the one beside this script, the one beside the game.
    [string]$Darner,
    [ValidateSet('quality', 'balanced', 'performance', 'safe')][string]$Preset = '',
    # auto: the remembered rung, else fast where the card has GPU upload heaps, else safe.
    [ValidateSet('auto', 'fast', 'safe')][string]$Rung = 'auto',
    # Rendered frames a second at most (0: no cap).
    [ValidateRange(0, 1000)][int]$Fps = 0,
    [switch]$NoFrameGen,
    # Leave out the Ryzen CPU shortcuts (DARNER_RYZEN_PREP).
    [switch]$NoCpuTweaks,
    # Intel hybrid CPUs (P- and E-cores): where the game's own threads run. auto: alternate free and fast
    # until each has 3 runs of 5 minutes or more, then keep the one with the higher median fps.
    [ValidateSet('auto', 'free', 'fast')][string]$TitleCores = 'auto',
    [switch]$Check,
    [switch]$Summary,
    [string]$Log,
    [switch]$Compare,
    [string[]]$Set = @(),
    # Take the default answer to every question.
    [switch]$Yes
)
$ErrorActionPreference = 'Continue'
$here = $PSScriptRoot
$vhome = if ($env:DARNER_HOME) { $env:DARNER_HOME } else { Join-Path $env:LOCALAPPDATA 'darner' }
New-Item -ItemType Directory -Force $vhome | Out-Null
$stateFile = Join-Path $vhome 'gre-runner.json'
$runsFile = Join-Path $vhome 'gre-runs.csv'
$interactive = [Environment]::UserInteractive -and -not [Console]::IsInputRedirected -and -not $Yes

# ---- What the numbers below rest on -------------------------------------------------------------------
# RX 7900 GRE: PCI 1002:744C revision CE (the 7900 XT / XTX share 744C with revisions CC / C8), 16 GB.
$GreDevice = 'VEN_1002&DEV_744C'
$GreRevision = 'REV_CE'
# Windows build with GPU upload heaps (Agility SDK 1.613): the fast guard needs them (Darner's own rule).
$UploadHeapBuild = 26080
# Commit room Darner's own launcher wants free (scripts\play-rig.ps1): 32 GB comfortable, under 26 GB tight.
$CommitComfortGB = 32
$CommitTightGB = 26
# A run counts toward "stable" when it lasted this long without a device loss.
$CleanRunMinutes = 15
# After this many clean runs on the safe guard, the runner suggests trying the fast one again.
$CleanRunsBeforeRetry = 3
# Oldest Darner build whose FSR frame generation works at relay stage 0 on AMD (v2026.12.03.02 release notes:
# "FSR 4 frame generation on AMD produced no frames at relay stage 0", fixed there).
$MinDarnerBuild = '2026.12.03.02'
# AMD driver to avoid on RDNA 3: 26.6.2 (the release adding FSR 4 on RDNA 3) had upscaling + frame generation
# lose the device at start in other software; 26.6.1 did not. Darner also logged shader-compiler crashes on it.
$BadAmdDrivers = @('26.6.2')
# A/B rule for -TitleCores auto.
$CoresRunsEach = 3
$CoresRunMinutes = 5
# Lines in Darner's logs that mean the card was lost (device removed / hung / reset).
$LossPattern = 'device removed|DEVICE_REMOVED|DEVICE_HUNG|DEVICE_RESET|0x887A0005|0x887A0006|0x887A0007|0x887A0020'

# Picture profiles. quality is the default: a 7900 GRE + Ryzen 5 7600X run on VIctory showed the same 10-25 fps
# from 640x480 to native 2560x1440 (gamegpu, Dec 2026): the layer is bound by the CPU and by copying console
# memory over PCIe, so a larger render scale costs little. Darner reads --dlss as the FSR scale when --fg-type is fsr4 (AMD's PC FidelityFX
# upscaler: FSR 4.1 INT8 where the FidelityFX SDK offers it on RDNA 3, else FSR 3.1).
$Profiles = [ordered]@{
    quality     = @{ Args = @('--res', '1440', '--dlss', 'quality');           FrameGen = $true;  Text = 'Series X, 2560x1440 output, FSR Quality, FSR frame generation 2x' }
    balanced    = @{ Args = @('--res', '1440', '--dlss', 'balanced');          FrameGen = $true;  Text = 'Series X, 2560x1440 output, FSR Balanced, FSR frame generation 2x' }
    performance = @{ Args = @('--res', '1080to1440', '--dlss', 'performance'); FrameGen = $true;  Text = 'Series X, 1080p scene to 1440p, FSR Performance, FSR frame generation 2x' }
    safe        = @{ Args = @('--series-s', '--dlss', 'off');                  FrameGen = $false; Text = 'Series S, 1280x720 scene, 1920x1080 picture, no frame generation' }
}

# ---- Small helpers ------------------------------------------------------------------------------------
function Write-Tag([string]$tag, [string]$text) {
    $color = switch ($tag) { 'OK' { 'Green' } 'WARN' { 'Yellow' } 'FIX' { 'Red' } default { 'Gray' } }
    Write-Host ('  [{0,-4}] ' -f $tag) -ForegroundColor $color -NoNewline
    Write-Host $text
}

function Read-YesNo([string]$question, [bool]$default) {
    if (-not $interactive) { return $default }
    $hint = if ($default) { '[Y/n]' } else { '[y/N]' }
    $answer = Read-Host "$question $hint"
    if ([string]::IsNullOrWhiteSpace($answer)) { return $default }
    return $answer.Trim().ToLower().StartsWith('y')
}

function Read-State {
    $state = @{}
    if (Test-Path $stateFile) {
        try {
            $json = Get-Content -Raw -LiteralPath $stateFile | ConvertFrom-Json
            foreach ($p in $json.PSObject.Properties) { $state[$p.Name] = $p.Value }
        } catch { Write-Tag 'WARN' "could not read $stateFile; starting fresh" }
    }
    return $state
}

function Save-State($state) {
    ($state | ConvertTo-Json -Depth 4) | Set-Content -LiteralPath $stateFile -Encoding ASCII
}

function Get-Number($value, [double]$default) {
    $n = 0.0
    if ([double]::TryParse("$value", [Globalization.NumberStyles]::Float, [Globalization.CultureInfo]::InvariantCulture, [ref]$n)) { return $n }
    return $default
}

function Get-Median([double[]]$values) {
    if (-not $values -or $values.Count -eq 0) { return $null }
    $s = @($values | Sort-Object)
    $m = [math]::Floor($s.Count / 2)
    if ($s.Count % 2) { return $s[$m] }
    return ($s[$m - 1] + $s[$m]) / 2
}

# ---- Finding the game and darner.exe ------------------------------------------------------------------
function Resolve-Game([string]$given, $state) {
    $candidates = New-Object System.Collections.Generic.List[string]
    if ($given) { $candidates.Add($given) }
    if ($env:DARNER_GAME_DIR) { $candidates.Add($env:DARNER_GAME_DIR) }
    if ($state['Game']) { $candidates.Add([string]$state['Game']) }
    $candidates.Add($here)
    foreach ($c in $candidates) {
        if (-not $c) { continue }
        $p = $c.Trim('"')
        if ((Test-Path -LiteralPath $p -PathType Container)) { $p = Join-Path $p 'game_scarlett_master.exe' }
        if (Test-Path -LiteralPath $p -PathType Leaf) { return (Resolve-Path -LiteralPath $p).Path }
    }
    if (-not $interactive) { return $null }
    Write-Host ''
    Write-Host 'Where is your own dump of the game? Paste the path of game_scarlett_master.exe (or its folder).'
    $answer = Read-Host 'Path'
    if (-not $answer) { return $null }
    $p = $answer.Trim().Trim('"')
    if (Test-Path -LiteralPath $p -PathType Container) { $p = Join-Path $p 'game_scarlett_master.exe' }
    if (Test-Path -LiteralPath $p -PathType Leaf) { return (Resolve-Path -LiteralPath $p).Path }
    return $null
}

function Resolve-Darner([string]$given, $state, [string]$gameExe) {
    $candidates = New-Object System.Collections.Generic.List[string]
    if ($given) { $candidates.Add($given) }
    if ($state['Darner']) { $candidates.Add([string]$state['Darner']) }
    $candidates.Add((Join-Path $here 'darner.exe'))
    if ($gameExe) { $candidates.Add((Join-Path (Split-Path $gameExe) 'darner.exe')) }
    foreach ($c in $candidates) {
        $p = $c.Trim('"')
        if (Test-Path -LiteralPath $p -PathType Container) { $p = Join-Path $p 'darner.exe' }
        if (Test-Path -LiteralPath $p -PathType Leaf) { return (Resolve-Path -LiteralPath $p).Path }
    }
    return $null
}

# ---- Looking at the PC --------------------------------------------------------------------------------
function Get-Rig([string]$darnerExe) {
    $rig = [ordered]@{}
    $cards = @(Get-CimInstance Win32_VideoController -ErrorAction SilentlyContinue)
    $gre = $cards | Where-Object { "$($_.PNPDeviceID)" -match [regex]::Escape($GreDevice) -and ("$($_.PNPDeviceID)" -match $GreRevision -or "$($_.Name)" -match '7900 GRE') } | Select-Object -First 1
    $amd = $cards | Where-Object { "$($_.PNPDeviceID)" -match 'VEN_1002' -and "$($_.Name)" -match 'RX\s*\d{4}' } | Select-Object -First 1
    $card = if ($gre) { $gre } elseif ($amd) { $amd } else { $cards | Select-Object -First 1 }
    $rig.Cards = $cards
    $rig.Card = $card
    $rig.IsGre = [bool]$gre
    $rig.IsRdna3 = $card -and "$($card.PNPDeviceID)" -match 'VEN_1002&DEV_(744C|7448|747E|7480|7483|7489|7460|7470)'
    $rig.DriverVersion = if ($card) { "$($card.DriverVersion)" } else { '' }
    $rig.DriverDate = $null
    if ($card -and $card.DriverDate) { try { $rig.DriverDate = [datetime]$card.DriverDate } catch {} }
    $cardId = if ($card) { "$($card.PNPDeviceID)" } else { '' }
    $rig.OtherCards = @($cards | Where-Object { "$($_.PNPDeviceID)" -ne $cardId -and "$($_.Name)" -notmatch 'Basic Display|Remote' })

    $nt = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion' -ErrorAction SilentlyContinue
    $rig.WindowsBuild = [int](Get-Number $nt.CurrentBuildNumber 0)
    $rig.WindowsName = "$($nt.ProductName) $($nt.DisplayVersion)".Trim()
    $sched = Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\GraphicsDrivers' -Name HwSchMode -ErrorAction SilentlyContinue
    $rig.Hags = if ($sched) { $sched.HwSchMode -eq 2 } else { $null }

    $cs = Get-CimInstance Win32_ComputerSystem -ErrorAction SilentlyContinue
    $os = Get-CimInstance Win32_OperatingSystem -ErrorAction SilentlyContinue
    $rig.RamGB = if ($cs) { [math]::Round($cs.TotalPhysicalMemory / 1GB, 1) } else { 0 }
    # Win32_OperatingSystem's virtual memory figures are the commit limit and what is left of it, in KB.
    $rig.CommitLimitGB = if ($os) { [math]::Round($os.TotalVirtualMemorySize / 1MB, 1) } else { 0 }
    $rig.CommitFreeGB = if ($os) { [math]::Round($os.FreeVirtualMemory / 1MB, 1) } else { 0 }
    $rig.PagefileAuto = if ($cs) { [bool]$cs.AutomaticManagedPagefile } else { $null }
    $pf = @(Get-CimInstance Win32_PageFileUsage -ErrorAction SilentlyContinue)
    $rig.PagefileGB = [math]::Round((($pf | Measure-Object AllocatedBaseSize -Sum).Sum) / 1024, 1)

    $cpu = Get-CimInstance Win32_Processor -ErrorAction SilentlyContinue | Select-Object -First 1
    $rig.Cpu = if ($cpu) { "$($cpu.Name)".Trim() } else { 'unknown' }
    $rig.CpuAmd = $cpu -and "$($cpu.Manufacturer)" -eq 'AuthenticAMD'
    $rig.CpuX3d = $rig.Cpu -match 'X3D'
    $rig.Threads = if ($cpu) { [int]$cpu.NumberOfLogicalProcessors } else { 0 }
    $rig.Cores = if ($cpu) { [int]$cpu.NumberOfCores } else { 0 }
    # Intel P-cores have two threads and E-cores one, so fewer threads than twice the cores means a hybrid CPU
    # (i5-13400F: 10 cores, 16 threads).
    $rig.CpuHybrid = $cpu -and "$($cpu.Manufacturer)" -eq 'GenuineIntel' -and $rig.Cores -gt 0 -and $rig.Threads -gt $rig.Cores -and $rig.Threads -lt 2 * $rig.Cores

    # The AMD Software (Adrenalin) version, as AMD's driver writes it in the display adapter's class key.
    $rig.AmdSoftware = $null
    if ($card) {
        $class = 'HKLM:\SYSTEM\CurrentControlSet\Control\Class\{4d36e968-e325-11ce-bfc1-08002be10318}'
        foreach ($k in Get-ChildItem $class -ErrorAction SilentlyContinue) {
            $v = Get-ItemProperty $k.PSPath -ErrorAction SilentlyContinue
            if ($v -and "$($v.MatchingDeviceId)" -and "$($card.PNPDeviceID)" -like "$($v.MatchingDeviceId)*" -and $v.RadeonSoftwareVersion) {
                $rig.AmdSoftware = "$($v.RadeonSoftwareVersion)"
                break
            }
        }
    }

    # GPU upload heaps: asked of the card by darner.exe itself (it makes a D3D12 device and asks).
    $rig.UploadHeaps = $null
    $rig.Dxr = $null
    if ($darnerExe) {
        try {
            $out = @(& $darnerExe hardware-rt 2>$null | ForEach-Object { "$_".Trim() })
            if ($out -contains 'gpu upload heaps') { $rig.UploadHeaps = $true }
            elseif ($out -contains 'no gpu upload heaps') { $rig.UploadHeaps = $false }
            if ($out -contains 'dxr 1.1') { $rig.Dxr = $true }
        } catch {}
    }
    $fx = Join-Path $vhome 'amd-fidelityfx'
    $rig.FsrDir = $fx
    $rig.FsrFiles = (Test-Path (Join-Path $fx 'amd_fidelityfx_loader_dx12.dll')) -and
        (Test-Path (Join-Path $fx 'amd_fidelityfx_framegeneration_dx12.dll')) -and
        (Test-Path (Join-Path $fx 'amd_fidelityfx_upscaler_dx12.dll'))
    if (-not $rig.FsrFiles -and $darnerExe) {
        $beside = Join-Path (Split-Path $darnerExe) 'fidelityfx'
        if (Test-Path (Join-Path $beside 'amd_fidelityfx_upscaler_dx12.dll')) { $rig.FsrFiles = $true; $rig.FsrDir = $beside }
    }
    return $rig
}

function Test-Rig($rig, [string]$gameExe) {
    $fix = 0
    Write-Host ''
    Write-Host 'This PC' -ForegroundColor Cyan
    if ($rig.IsGre) {
        Write-Tag 'OK' "$($rig.Card.Name) (Navi 31, 16 GB): the card this runner is tuned for"
    } elseif ($rig.IsRdna3) {
        Write-Tag 'WARN' "$($rig.Card.Name): an RDNA 3 card, not a 7900 GRE; the picks still apply, the numbers may not"
    } elseif ($rig.Card) {
        Write-Tag 'WARN' "$($rig.Card.Name): not an RX 7900 GRE. Darner's own launcher (Play-MyRig.cmd) fits this card better"
    } else {
        Write-Tag 'FIX' 'no graphics card found through Windows'
        $fix++
    }
    if ($rig.OtherCards.Count -gt 0) {
        Write-Tag 'INFO' ("other display adapters: {0}; the game is pinned to the 7900 GRE (DARNER_ADAPTER)" -f (($rig.OtherCards | ForEach-Object { $_.Name }) -join ', '))
    }
    if ($rig.AmdSoftware -and $BadAmdDrivers -contains $rig.AmdSoftware) {
        Write-Tag 'WARN' "AMD Software $($rig.AmdSoftware): on RDNA 3 this release lost the device with FSR upscaling + frame generation in other software; install a newer one"
    } elseif ($rig.AmdSoftware) {
        Write-Tag 'OK' "AMD Software $($rig.AmdSoftware)"
    }
    if ($rig.DriverVersion) {
        $age = if ($rig.DriverDate) { [int]((Get-Date) - $rig.DriverDate).TotalDays } else { -1 }
        if ($age -gt 180) { Write-Tag 'WARN' "driver $($rig.DriverVersion) is $age days old: install the current AMD Software: Adrenalin Edition" }
        else { Write-Tag 'OK' "driver $($rig.DriverVersion)$(if ($age -ge 0) { ", $age days old" })" }
    }

    if ($rig.WindowsBuild -ge $UploadHeapBuild) { Write-Tag 'OK' "$($rig.WindowsName), build $($rig.WindowsBuild)" }
    elseif ($rig.WindowsBuild -gt 0) { Write-Tag 'WARN' "Windows build $($rig.WindowsBuild): GPU upload heaps need $UploadHeapBuild or later (Windows 11 24H2), so only the safe guard (about half the frame rate) is used" }

    if ($rig.UploadHeaps -eq $true) {
        Write-Tag 'OK' 'GPU upload heaps (Smart Access Memory / Resizable BAR on): the fast device-loss guard can be used'
    } elseif ($rig.UploadHeaps -eq $false) {
        Write-Tag 'FIX' 'no GPU upload heaps: turn on Above 4G Decoding and Re-Size BAR (AMD: Smart Access Memory) in the BIOS, then check AMD Software > Performance > Tuning. Without it the safe guard runs at about half the frame rate'
        $fix++
    } else {
        Write-Tag 'WARN' 'GPU upload heaps not known (darner.exe hardware-rt did not answer): the runner starts on the safe guard'
    }
    if ($rig.Hags -eq $true) { Write-Tag 'OK' 'hardware-accelerated GPU scheduling on' }
    elseif ($rig.Hags -eq $false) { Write-Tag 'WARN' 'hardware-accelerated GPU scheduling off: Settings > System > Display > Graphics > Change default graphics settings (helps frame generation pacing), then restart' }

    if ($rig.RamGB -ge 31 -and $rig.RamGB -lt 40) { Write-Tag 'WARN' "$($rig.RamGB) GB of memory: enough, but a 7900 GRE run used 25-28 GB; close the browser, Discord and launchers before playing" }
    elseif ($rig.RamGB -ge 40) { Write-Tag 'OK' "$($rig.RamGB) GB of memory" }
    elseif ($rig.RamGB -gt 0) { Write-Tag 'WARN' "$($rig.RamGB) GB of memory: 16 GB PCs sat near 10 fps and crashed in the city (Darner player reports); 32 GB is the floor for Series X" }
    if ($rig.CommitLimitGB -gt 0) {
        $tag = if ($rig.CommitFreeGB -lt $CommitTightGB) { 'FIX' } elseif ($rig.CommitFreeGB -lt $CommitComfortGB) { 'WARN' } else { 'OK' }
        if ($tag -eq 'FIX') { $fix++ }
        Write-Tag $tag ("commit: {0} GB free of {1} GB (RAM + page file {2} GB{3}). The game and layer want about {4} GB free; a 48-64 GB page file on an SSD is what players use" -f $rig.CommitFreeGB, $rig.CommitLimitGB, $rig.PagefileGB, $(if ($rig.PagefileAuto) { ', system managed' } else { '' }), $CommitComfortGB)
    }
    $cpuNote = if ($rig.CpuAmd -and -not $NoCpuTweaks) { ': Ryzen shortcuts on (DARNER_RYZEN_PREP)' } elseif ($rig.CpuHybrid) { ': P- and E-cores, game thread placement A/B tested (-TitleCores)' } else { '' }
    Write-Tag 'INFO' "$($rig.Cpu), $($rig.Threads) threads$cpuNote. The layer is CPU-bound: a fast 8-core or better matters as much as the card"

    if ($rig.FsrFiles) { Write-Tag 'OK' "AMD FidelityFX files in $($rig.FsrDir)" }
    else { Write-Tag 'WARN' "AMD FidelityFX files (FSR upscaler + frame generation, about 85 MB from AMD's GitHub) not found: offered before the start" }

    if ($gameExe) {
        $root = [IO.Path]::GetPathRoot($gameExe)
        $drive = Get-CimInstance Win32_LogicalDisk -Filter ("DeviceID='{0}'" -f $root.TrimEnd('\')) -ErrorAction SilentlyContinue
        if ($drive) {
            $freeGB = [math]::Round($drive.FreeSpace / 1GB, 0)
            if ($freeGB -lt 30) { Write-Tag 'WARN' "$root has $freeGB GB free: the shader cache and logs grow; keep 30 GB or more" }
        }
    }
    Write-Host ''
    Write-Host 'In AMD Software for darner.exe (Gaming > Graphics, or a profile for darner.exe), turn off:' -ForegroundColor Cyan
    Write-Host '  AMD Fluid Motion Frames (it doubles up with FSR frame generation), Radeon Super Resolution,'
    Write-Host '  Radeon Chill and Radeon Boost. Leave Anti-Lag on. Keep the overlay (Alt+R) closed while playing.'
    return $fix
}

# ---- Reading a run's log ------------------------------------------------------------------------------
function Get-NewestLog([datetime]$after) {
    $dir = Join-Path $vhome 'logs'
    $logs = @(Get-ChildItem -LiteralPath $dir -Filter 'darner-play-*.log' -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending)
    if ($after -ne [datetime]::MinValue) { $logs = @($logs | Where-Object { $_.LastWriteTime -ge $after }) }
    return $logs
}

function Get-RunSummary([string]$path) {
    $lines = [IO.File]::ReadAllLines($path)
    $header = $lines | Select-Object -First 1
    $switches = @{}
    foreach ($m in [regex]::Matches([string]$header, '(DARNER_[A-Z0-9_]+)=(\S*)')) { $switches[$m.Groups[1].Value] = $m.Groups[2].Value }
    $build = if ([string]$header -match 'version=v?(\d{4}\.\d\d\.\d\d\.\d\d)') { $Matches[1] } else { $null }
    $fps = New-Object System.Collections.Generic.List[double]
    $first = $null; $last = $null; $losses = 0; $firstLoss = $null; $oom = 0; $ended = $false
    # Menus and loading screens draw far faster than the world: windows under 8 ms a frame are left out.
    $menuMs = 8.0
    foreach ($line in $lines) {
        if ($line -match '^(\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d)') {
            try {
                $t = [datetime]::ParseExact($Matches[1], "yyyy-MM-dd'T'HH:mm:ss", [Globalization.CultureInfo]::InvariantCulture)
                if (-not $first) { $first = $t }
                $last = $t
            } catch {}
        }
        if ($line -match 'frame times: (\d+) frames, median ([\d.]+) ms') {
            $ms = Get-Number $Matches[2] 0
            if ($ms -ge $menuMs) { $fps.Add(1000.0 / $ms) }
        }
        if ($line -match $LossPattern) { $losses++; if (-not $firstLoss) { $firstLoss = $line } }
        if ($line -match '0x8007000E') { $oom++ }
        if ($line -match 'title suspended; ending the title|window closed: suspending the title') { $ended = $true }
    }
    # The crash log of this run (by the process id in the log's name), as Darner's own launcher reads it.
    $crash = $null
    if ($path -match '-(\d+)\.log$') {
        $procId = $Matches[1]
        foreach ($file in Get-ChildItem (Join-Path $vhome 'data\*\crashes.log') -ErrorAction SilentlyContinue) {
            $text = @(Get-Content -LiteralPath $file.FullName)
            for ($i = 0; $i -lt $text.Count; $i++) {
                if ($text[$i] -match "^unix time \d+, process $procId\s*$" -and $i + 1 -lt $text.Count) { $crash = $text[$i + 1] }
            }
        }
    }
    if ($crash -and $crash -match $LossPattern) { $losses++; if (-not $firstLoss) { $firstLoss = $crash } }
    $sorted = @($fps | Sort-Object)
    $low = if ($sorted.Count) { $sorted[[math]::Min($sorted.Count - 1, [math]::Floor(0.05 * $sorted.Count))] } else { $null }
    [pscustomobject]@{
        Log         = Split-Path $path -Leaf
        Build       = $build
        Cores       = if ($switches['DARNER_TITLE_AFFINITY']) { $switches['DARNER_TITLE_AFFINITY'] } else { 'free' }
        Seconds     = if ($first -and $last) { [int]($last - $first).TotalSeconds } else { 0 }
        Console     = $switches['DARNER_MENU_CONSOLE']
        Guard       = if ($switches['DARNER_RELAY'] -eq '0') { 'safe (relay 0)' } elseif ($switches['DARNER_PLACED_CONSTANTS'] -eq '0') { 'fast (split)' } else { 'layer default' }
        Upscale     = if ($switches['DARNER_PC_FSR'] -eq '1') { "FSR $($switches['DARNER_DLSS_MODE'])" } else { 'off' }
        FrameGen    = if ($switches['DARNER_FSR_FRAMEGEN']) { "$($switches['DARNER_FRAMEGEN_X'])x" } else { 'off' }
        GameSeconds = $sorted.Count
        FpsMedian   = Get-Median $sorted
        FpsLow      = $low
        Stalls      = @($sorted | Where-Object { $_ -lt 10 }).Count
        Losses      = $losses
        FirstLoss   = $firstLoss
        OutOfMemory = $oom
        Ended       = if ($losses -gt 0) { 'device lost' } elseif ($crash -or $oom -gt 0) { 'crashed' } elseif ($ended) { 'closed' } else { 'unknown' }
        Crash       = $crash
    }
}

function Show-RunSummary($s) {
    Write-Host ''
    Write-Host "Run: $($s.Log)$(if ($s.Build) { ", Darner $($s.Build)" })" -ForegroundColor Cyan
    if ($s.Build -and ([string]::CompareOrdinal($s.Build, $MinDarnerBuild) -lt 0)) {
        Write-Tag 'FIX' "Darner $($s.Build) is older than $MinDarnerBuild, whose FSR frame generation works on AMD at relay stage 0: update darner.exe"
    }
    Write-Host ("  settings  {0}, upscaling {1}, frame generation {2}, guard {3}" -f $s.Console, $s.Upscale, $s.FrameGen, $s.Guard)
    Write-Host ("  length    {0}:{1:00}, of it {2} s in the world (not menus or loading)" -f [math]::Floor($s.Seconds / 60), ($s.Seconds % 60), $s.GameSeconds)
    if ($s.GameSeconds) {
        Write-Host ("  rendered  median {0:N1} fps, slowest 5 % {1:N1} fps, {2} s under 10 fps (frame generation shows about twice this)" -f $s.FpsMedian, $s.FpsLow, $s.Stalls)
    }
    switch ($s.Ended) {
        'device lost' { Write-Tag 'FIX' "the card was lost (device removed): $($s.FirstLoss.Substring(0, [math]::Min(180, $s.FirstLoss.Length)))" }
        'crashed' { Write-Tag 'FIX' "it crashed$(if ($s.Crash) { ": $($s.Crash)" })" }
        'closed' { Write-Tag 'OK' 'it was closed normally' }
        default { Write-Tag 'WARN' 'its end is not in the log' }
    }
    if ($s.OutOfMemory -gt 0) { Write-Host '         Out of memory: close other programs and give Windows a bigger page file (48-64 GB).' }
    if ($s.Stalls -gt 5) { Write-Host '         Many seconds under 10 fps: shaders were being built. The next starts are smoother; F1 > PRELOAD SHADERS builds them ahead.' }
}

function Add-RunRow($s, [string]$profileName, [string]$rungName) {
    $row = [pscustomobject]@{
        Date      = (Get-Date).ToString('yyyy-MM-dd HH:mm')
        Profile   = $profileName
        Rung      = $rungName
        Cores     = $s.Cores
        Minutes   = [math]::Round($s.Seconds / 60, 1)
        FpsMedian = if ($null -ne $s.FpsMedian) { [math]::Round($s.FpsMedian, 1) } else { '' }
        FpsLow    = if ($null -ne $s.FpsLow) { [math]::Round($s.FpsLow, 1) } else { '' }
        Stalls    = $s.Stalls
        Ended     = $s.Ended
        Log       = $s.Log
    }
    $row | Export-Csv -LiteralPath $runsFile -NoTypeInformation -Append -Force -Encoding ASCII
}

function Show-Compare {
    if (-not (Test-Path $runsFile)) { Write-Host 'No runs recorded yet.'; return }
    $rows = @(Import-Csv -LiteralPath $runsFile)
    Write-Host ''
    Write-Host "Runs so far ($runsFile)" -ForegroundColor Cyan
    $rows | Group-Object Profile, Rung, Cores | ForEach-Object {
        $long = @($_.Group | Where-Object { (Get-Number $_.Minutes 0) -ge 1 -and $_.FpsMedian })
        [pscustomobject]@{
            'Preset, guard, cores' = $_.Name
            Runs              = $_.Count
            'Device losses'   = @($_.Group | Where-Object { $_.Ended -eq 'device lost' }).Count
            'Fps median'      = if ($long.Count) { '{0:N1}' -f (Get-Median ($long | ForEach-Object { Get-Number $_.FpsMedian 0 })) } else { '-' }
            'Fps slowest 5%'  = if ($long.Count) { '{0:N1}' -f (Get-Median ($long | ForEach-Object { Get-Number $_.FpsLow 0 })) } else { '-' }
            'Minutes played'  = [math]::Round((($_.Group | ForEach-Object { Get-Number $_.Minutes 0 }) | Measure-Object -Sum).Sum, 0)
        }
    } | Format-Table -AutoSize
}

# ---- Game thread placement on Intel hybrid CPUs -------------------------------------------------------
# Darner keeps its own frame-critical threads on the fast cores either way; DARNER_TITLE_AFFINITY decides the
# game's threads: free (Darner's default in play: Windows decides) or fast (P-cores first; Darner's notes say
# it helps on hybrid CPUs). Not measured on an i5-13400F, so auto measures it here.
function Get-TitleCores([string]$asked, $rig) {
    if ($asked -ne 'auto') { return @($asked, "asked with -TitleCores $asked") }
    if (-not $rig.CpuHybrid) { return @($null, '') }
    $rows = @()
    if (Test-Path $runsFile) { $rows = @(Import-Csv -LiteralPath $runsFile) }
    $good = @($rows | Where-Object { $_.Cores -and (Get-Number $_.Minutes 0) -ge $CoresRunMinutes -and $_.FpsMedian -and $_.Ended -ne 'device lost' })
    $free = @($good | Where-Object { $_.Cores -eq 'free' })
    $fast = @($good | Where-Object { $_.Cores -eq 'fast' })
    if ($free.Count -ge $CoresRunsEach -and $fast.Count -ge $CoresRunsEach) {
        $mf = Get-Median ($free | ForEach-Object { Get-Number $_.FpsMedian 0 })
        $ms = Get-Median ($fast | ForEach-Object { Get-Number $_.FpsMedian 0 })
        $pick = if ($ms -ge $mf) { 'fast' } else { 'free' }
        return @($pick, ("measured: fast {0:N1} fps vs free {1:N1} fps median over {2}+{3} runs" -f $ms, $mf, $fast.Count, $free.Count))
    }
    $pick = if ($fast.Count -le $free.Count) { 'fast' } else { 'free' }
    return @($pick, ("A/B test: run {0} of {1} for each ('{2}' now; fast {3}, free {4} so far)" -f ([math]::Min($fast.Count, $free.Count) + 1), $CoresRunsEach, $pick, $fast.Count, $free.Count))
}

# ---- The guard ladder ---------------------------------------------------------------------------------
# fast: DARNER_AMD_LOSS_GUARD=split. Darner keeps its submission relay (full speed) and turns placed
#       constants off, but only where the card has GPU upload heaps; elsewhere it falls back to relay 0.
# safe: DARNER_AMD_LOSS_GUARD=relay0. Relay at stage 0: the setting RX 6700 XT, RX 6800 and RX 7900 GRE
#       players played clean on when the relay lost the card; about half the frame rate.
function Get-RungSwitches([string]$name) {
    if ($name -eq 'fast') { return @('DARNER_AMD_LOSS_GUARD=split') }
    return @('DARNER_AMD_LOSS_GUARD=relay0')
}

function Update-Ladder($state, $s, [string]$rungName, $uploadHeaps) {
    if ($s.Ended -eq 'device lost') {
        $state['CleanRuns'] = 0
        if ($rungName -eq 'fast') {
            $state['Rung'] = 'safe'
            $state['FastLosses'] = [int](Get-Number $state['FastLosses'] 0) + 1
            Write-Tag 'INFO' 'next start uses the safe guard (relay 0). Try the fast one again later with -Rung fast (after a driver update, say).'
        } else {
            Write-Tag 'INFO' 'the card was lost on the safe guard too. Try -Preset safe, update the AMD driver, and check the card is not overclocked or undervolted (reset in AMD Software > Performance > Tuning).'
        }
        return
    }
    if ($s.Seconds -ge $CleanRunMinutes * 60) {
        $state['CleanRuns'] = [int](Get-Number $state['CleanRuns'] 0) + 1
        if ($rungName -eq 'safe' -and $uploadHeaps -and [int]$state['CleanRuns'] -ge $CleanRunsBeforeRetry) {
            Write-Tag 'INFO' ("{0} clean runs on the safe guard. The fast guard is about twice the frame rate: try it again with -Rung fast." -f $state['CleanRuns'])
        }
    }
}

# ---- Main ---------------------------------------------------------------------------------------------
$state = Read-State

if ($Compare) { Show-Compare; return }
if ($Summary) {
    $path = if ($Log) { $Log } else { $l = @(Get-NewestLog ([datetime]::MinValue)); if ($l.Count) { $l[0].FullName } else { $null } }
    if (-not $path) { Write-Host "No play log in $(Join-Path $vhome 'logs')."; return }
    Show-RunSummary (Get-RunSummary $path)
    return
}

Write-Host ''
Write-Host 'Darner runner for the AMD Radeon RX 7900 GRE' -ForegroundColor Cyan

$gameExe = Resolve-Game $Game $state
if (-not $gameExe) { Write-Tag 'FIX' 'game_scarlett_master.exe not found. Pass -Game <path> or put this folder beside it.'; if ($interactive) { Read-Host 'Enter to close' | Out-Null }; exit 1 }
$darnerExe = Resolve-Darner $Darner $state $gameExe
if (-not $darnerExe) { Write-Tag 'FIX' 'darner.exe not found. Put it beside this script or beside the game (download a release, or run Build-Darner.cmd).'; if ($interactive) { Read-Host 'Enter to close' | Out-Null }; exit 1 }
Write-Tag 'INFO' "game:   $gameExe"
Write-Tag 'INFO' "darner: $darnerExe"
$state['Game'] = $gameExe
$state['Darner'] = $darnerExe

$rig = Get-Rig $darnerExe
$fixes = Test-Rig $rig $gameExe

# Preset: the one asked for, else the last one used, else quality.
$profileName = if ($Preset) { $Preset } elseif ($state['Profile'] -and $Profiles.Contains([string]$state['Profile'])) { [string]$state['Profile'] } else { 'quality' }
$p = $Profiles[$profileName]

# Rung: asked, else remembered, else fast with upload heaps.
$rungName = if ($Rung -ne 'auto') { $Rung } elseif ($state['Rung']) { [string]$state['Rung'] } elseif ($rig.UploadHeaps -eq $true) { 'fast' } else { 'safe' }
if ($rungName -eq 'fast' -and $rig.UploadHeaps -ne $true) {
    Write-Tag 'WARN' 'the fast guard needs GPU upload heaps; Darner falls back to relay 0 on its own without them'
}
if ($Rung -ne 'auto') { $state['Rung'] = $Rung; if ($Rung -eq 'fast') { $state['CleanRuns'] = 0 } }

$playArgs = New-Object System.Collections.Generic.List[string]
$playArgs.Add('play'); $playArgs.Add($gameExe)
foreach ($a in $p.Args) { $playArgs.Add($a) }
$playArgs.Add('--fg-type'); $playArgs.Add('fsr4')
if ($p.FrameGen -and -not $NoFrameGen) { $playArgs.Add('--framegen'); $playArgs.Add('2') }
$playArgs.Add('--fps'); $playArgs.Add($(if ($Fps -gt 0) { [string]$Fps } else { '1000' }))

$switches = New-Object System.Collections.Generic.List[string]
foreach ($sw in (Get-RungSwitches $rungName)) { $switches.Add($sw) }
# Texture room for frame generation and shader workers by commit room: Darner's own per-start rules.
$switches.Add('DARNER_AUTO_SWITCHES=1')
# Pin the game to the 7900 GRE where a Ryzen iGPU (or a second card) is also present.
if ($rig.IsGre -and $rig.OtherCards.Count -gt 0) { $switches.Add('DARNER_ADAPTER=7900 GRE') }
if ($rig.CpuAmd -and -not $NoCpuTweaks) { $switches.Add('DARNER_RYZEN_PREP=1') }
# The constants-heap port: VIctory-NVIDIA left it unset on AMD only (its PR #3859 measured a 7900 XTX at 45 to
# 37 ms a frame), and Darner's own notes say that where it took effect it was far slower. Off on this card.
if ($rig.Card -and "$($rig.Card.PNPDeviceID)" -match 'VEN_1002') { $switches.Add('DARNER_PORT_CONSTANTS=0') }
$cores = Get-TitleCores $TitleCores $rig
if ($cores[0]) { $switches.Add("DARNER_TITLE_AFFINITY=$($cores[0])") }
foreach ($entry in $Set) { foreach ($one in ($entry -split ',')) { if ($one -match '^\s*DARNER_[A-Z0-9_]+=') { $switches.Add($one.Trim()) } elseif ($one.Trim()) { Write-Tag 'WARN' "ignored -Set '$one' (expected DARNER_NAME=value)" } } }
foreach ($sw in $switches) { $playArgs.Add('--set'); $playArgs.Add($sw) }

Write-Host ''
Write-Host 'Picks' -ForegroundColor Cyan
Write-Tag 'INFO' "preset  $profileName : $($p.Text)$(if ($NoFrameGen -and $p.FrameGen) { ' (frame generation off: -NoFrameGen)' })"
Write-Tag 'INFO' "guard   $rungName : $(if ($rungName -eq 'fast') { 'relay kept, placed constants off (DARNER_AMD_LOSS_GUARD=split)' } else { 'relay at stage 0, about half the frame rate (DARNER_AMD_LOSS_GUARD=relay0)' })"
if ($cores[0]) { Write-Tag 'INFO' "cores   $($cores[0]) : game threads $(if ($cores[0] -eq 'fast') { 'on the P-cores first' } else { 'placed by Windows' }); $($cores[1])" }
Write-Tag 'INFO' 'upscaling: AMD FidelityFX on the PC (FSR 4.1 where offered on RDNA 3, else FSR 3.1); frame generation: AMD FSR, 2x'
Write-Tag 'INFO' 'rows you saved in the F1 menu win over these picks; F1 > PRESETS changes them in the game'
$shown = ($playArgs | ForEach-Object { if ($_ -match '\s') { '"' + $_ + '"' } else { $_ } }) -join ' '
Write-Host ''
Write-Host "Command: `"$darnerExe`" $shown"

if ($Check) { Save-State $state; return }
if ($fixes -gt 0 -and -not (Read-YesNo "$fixes check(s) above need fixing first. Start anyway?" $false)) { Save-State $state; exit 1 }

if (-not $rig.FsrFiles) {
    if (Read-YesNo "Download AMD's FidelityFX files now (about 85 MB, from AMD's GitHub; darner.exe checks them)?" $true) {
        & $darnerExe get-fsr
    }
}

$state['Profile'] = $profileName
Save-State $state

Write-Host ''
Write-Host 'Starting. The first start of a new darner.exe builds shaders before play; that can take a long while once.' -ForegroundColor Cyan
$started = Get-Date
$argv = $playArgs.ToArray()
& $darnerExe @argv
# darner.exe can start the title again itself (warm-up restart, F1 SAVE AND RESTART): wait for all of it.
while (@(Get-Process -Name 'darner' -ErrorAction SilentlyContinue).Count -gt 0) { Start-Sleep -Seconds 5 }

$logs = @(Get-NewestLog $started.AddSeconds(-5))
if (-not $logs.Count) { Write-Tag 'WARN' "no play log of this run in $(Join-Path $vhome 'logs')"; return }
# The last log of this session is the one that played (earlier ones are restarts).
$summary = Get-RunSummary $logs[0].FullName
if ($summary.Losses -eq 0) {
    foreach ($older in ($logs | Select-Object -Skip 1)) {
        $o = Get-RunSummary $older.FullName
        if ($o.Losses -gt 0) { $summary = $o; break }
    }
}
Show-RunSummary $summary
Add-RunRow $summary $profileName $rungName
Update-Ladder $state $summary $rungName $rig.UploadHeaps
Save-State $state
Write-Host ''
Write-Host "Runs are kept in $runsFile; -Compare shows fps by preset, guard and core placement."
