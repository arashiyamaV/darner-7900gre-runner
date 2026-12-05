# Darner runner for the AMD Radeon RX 7900 GRE

A launcher for [Darner](https://github.com/tyr0nsur/Darner) (the VIctory-based Xbox Series compatibility layer), tuned for the **RX 7900 GRE** (Navi 31, RDNA 3, 80 CUs, 16 GB GDDR6 on a 256-bit bus) on **Windows 11**. Its first target PC pairs the card with an **Intel Core i5-13400F** (6 P-cores and 4 E-cores) and **32 GB of DDR4-3600**.

It doesn't change darner.exe or your game files. It works out the right switches for the card, starts `darner.exe play` with them, reads the run's log afterwards, and adjusts the next start from what happened.

> **Your own game only.** This repository contains no game files, no game code and no dumping tools. You need your own dump of the Xbox Series build (v1.0.2.1), as Darner's [asset policy](https://github.com/tyr0nsur/Darner/blob/main/docs/asset-policy.md) says. Not affiliated with Darner, VIctory, AMD, Microsoft, Rockstar or Take-Two.

## XSEmu Launcher

To play through [XSEmu Launcher](https://github.com/zortos293/XSEmu) instead, use the runner in [`xsemu/`](xsemu/): **Darner (RX 7900 GRE)**. It brings the same tuning to the launcher's Runners page, next to its other runners. Close the launcher, run `xsemu\Use-XSEmu-Catalog.cmd`, then install the runner from **Runners → Refresh list**.

## What's in it

| File | What it does |
|---|---|
| `Play-7900GRE.cmd` | Double-click: checks the PC, then plays |
| `gre-runner.ps1` | The runner (Windows PowerShell 5.1 or 7) |
| `Build-Darner.cmd` | Builds `darner.exe` from source on your PC (optional) |
| `xsemu/` | The XSEmu Launcher runner and its catalog |

## Setup

1. Get `darner.exe` **v2026.12.03.02 or newer**. Earlier builds made no FSR frame generation frames on AMD in the safe mode. Download it from Darner's releases, or run `Build-Darner.cmd`, which needs Git, Rust (rustup.rs) and the VS 2022 C++ Build Tools.
2. Put `darner.exe` and these files next to `game_scarlett_master.exe` in your dump, or anywhere else: the runner asks for the game's path once.
3. In the BIOS, turn on **Above 4G Decoding** and **Re-Size BAR Support**. On an Intel board these are usually under PCI Subsystem settings. AMD Software then shows **Smart Access Memory: Enabled**. This is the single biggest speed factor on AMD here (see the guard ladder below).
4. Run Windows 11 **24H2 or later** (build 26080+) for GPU upload heaps.
5. Set a **48–64 GB page file** on an SSD (System > About > Advanced system settings > Performance > Advanced > Virtual memory).
6. Double-click `Play-7900GRE.cmd`. Or run `Play-7900GRE.cmd -Check` first: it shows every check and the exact command without starting anything.

The first start of a new `darner.exe` or driver builds shaders before play. That takes a while once.

## What other people found, and what the runner does with it

Darner and the VIctory forks change daily, and most numbers below are single players' reports. They're the best evidence available as of December 2026.

| Finding | Source | What the runner does |
|---|---|---|
| A 7900 GRE + Ryzen 5 7600X ran at 10–25 fps through the prologue with no crashes. The frame rate was the same from 640×480 to native 2560×1440, and the game used 25–28 GB of RAM. | [gamegpu](https://fr.gamegpu.com/news/igry/gta-vi-zarabotal-na-amd-ryzen-5-7600x-i-radeon-rx-7900-gre-so-skorostyu-ot-10-do-25-fps) | Default preset is **quality**: resolution costs little because the CPU and PCIe copies are the limit. Warns on 32 GB PCs to close other programs. Checks commit room. |
| Darner's relay lost the card for several AMD players (RX 6700 XT, RX 6800, RX 7900 GRE). Relay stage 0 played clean at about half the frame rate. With upload heaps, the split guard kept full speed for two players; one RX 7700 XT still lost the card. | [Darner settings](https://github.com/tyr0nsur/Darner), [release v2026.12.03.01](https://git.gtahub.st/TrustNo1/Darner/releases) | **Guard ladder**: starts on `split` when the card has upload heaps, and drops to `relay0` by itself after a lost card. |
| Before v2026.12.03.02, FSR frame generation on AMD made no frames at relay stage 0. That release also made AUTO pick FSR 4 on supported Radeons and skipped a glass shader that crashed AMD's compiler. | [Darner releases](https://git.gtahub.st/TrustNo1/Darner/releases) | Warns when the log shows an older build. |
| On RDNA 3, AMD's PC upscaler offers FSR 4.1 INT8 where available, otherwise FSR 3.1. | [Darner source](https://github.com/tyr0nsur/Darner), [VIctory-xmem #196](https://github.com/lobomfz/VIctory-xmem/issues/196) | `--fg-type fsr4`, frame generation 2x. |
| RX 7900 XT owners on Windows saw "device hung" (0x887A0006) 1–10 minutes into the world with the relay at stage 2. | [RAZDA4A-XEN #42](https://github.com/crossducking/RAZDA4A-XEN/issues/42) | Same ladder. Never forces the relay above Darner's AMD default. |
| VIctory-NVIDIA left the constants-heap port off on AMD only (a 7900 XTX went from 45 to 37 ms a frame). Darner's notes say it was far slower wherever it took effect. | [VIctory-NVIDIA #3859](https://github.com/trustno1-coder/VIctory-NVIDIA/pull/3859), Darner settings | `DARNER_PORT_CONSTANTS=0` on Radeon. |
| Adrenalin 26.6.2, the release that added FSR 4 for RDNA 3, lost the device at start with upscaling plus frame generation in other software. Going back to 26.6.1 fixed it. | [community-shaders #2549](https://github.com/community-shaders/skyrim-community-shaders/issues/2549) | Warns if AMD Software 26.6.2 is installed. |
| Other RDNA forks advise Series X with ray tracing off, a frame cap at half the refresh rate with frame generation, and closing apps that hold GPU memory (browsers, Discord hardware acceleration, recorders). | [Copperframe](https://github.com/XaviFortes/VIctory-RDNA), [ReVIctory](https://github.com/VGLALALA/ReVictory-RDNA3) | Ray tracing is never turned on. Use `-Fps 30` for a steadier 60 shown. |
| On hybrid Intel CPUs, Darner keeps its own frame-critical threads on the P-cores. Where the game's threads go is a setting (`DARNER_TITLE_AFFINITY`), and Darner's notes say `fast` helps on hybrid CPUs. Nobody has measured it on an i5-13400F. | Darner settings, `docs/rig-launcher.md` | **A/B tests it**: alternates `fast` and `free` until each has 3 runs of 5+ minutes, then keeps the faster one. |

Linux and Proton reports (RADV, vkd3d-proton) are left out on purpose. Their device losses come from a different driver stack.

## Presets (`-Preset`)

| Preset | Picture |
|---|---|
| `quality` (default) | Series X, 2560×1440 output, FSR Quality, frame gen 2x |
| `balanced` | Series X, 2560×1440 output, FSR Balanced, frame gen 2x |
| `performance` | Series X, 1080p scene shown at 1440p, FSR Performance, frame gen 2x |
| `safe` | Series S, 1280×720 scene, 1920×1080 picture, no frame gen |

## The guard ladder

- **fast** (`DARNER_AMD_LOSS_GUARD=split`): the relay keeps full speed and placed constants go instead. This needs GPU upload heaps (Resizable BAR plus 24H2).
- **safe** (`DARNER_AMD_LOSS_GUARD=relay0`): relay at stage 0. Stable for the players who reported losses, at about half the frame rate.

A lost card on **fast** moves the next start to **safe**. After 3 clean runs of 15 minutes or more, the runner suggests trying fast again with `-Rung fast`, for example after a driver update.

## Other switches it sets

| Switch | When | Why |
|---|---|---|
| `DARNER_AUTO_SWITCHES=1` | always | Darner's own per-start rules: texture room for frame generation on a 16 GB card (about 84 %), fewer shader workers when commit is tight |
| `DARNER_PORT_CONSTANTS=0` | Radeon | see above |
| `DARNER_TITLE_AFFINITY=fast/free` | Intel hybrid CPU | A/B tested, see above |
| `DARNER_ADAPTER=7900 GRE` | another display adapter present | keeps the game off an iGPU |
| `DARNER_RYZEN_PREP=1` | AMD Ryzen CPU | Darner's Ryzen copy shortcuts |

Darner turns on its RDNA shader paths on this card by itself: native wave64, RDNA float instructions, and the AMD compiler workarounds.

**In AMD Software, for darner.exe:** turn off AMD Fluid Motion Frames (it stacks on FSR frame generation), Radeon Super Resolution, Chill and Boost. Leave Anti-Lag on. Use stock clocks while testing stability: a lost card on an undervolted GRE proves nothing about the layer.

## Commands

```
Play-7900GRE.cmd                          check, then play
Play-7900GRE.cmd -Check                   checks + the exact darner.exe command, nothing starts
Play-7900GRE.cmd -Preset balanced         pick a preset (remembered)
Play-7900GRE.cmd -Rung fast               try the fast guard again; -Rung safe forces relay 0
Play-7900GRE.cmd -TitleCores fast         fix the game-thread placement instead of A/B testing it
Play-7900GRE.cmd -NoFrameGen              no frame generation
Play-7900GRE.cmd -Fps 30                  cap rendered frames (about 60 shown with 2x)
Play-7900GRE.cmd -Set DARNER_X=1          add or override any Darner switch
Play-7900GRE.cmd -Summary                 what the newest run's log says
Play-7900GRE.cmd -Compare                 fps by preset, guard and core placement over all runs
```

Rows you saved in Darner's in-game **F1** menu win over the runner's picture picks (Darner's rule). The runner's `--set` switches survive F1's SAVE AND RESTART. State and run history live in `%LOCALAPPDATA%\darner\gre-runner.json` and `gre-runs.csv`.

## Status

- Untested on hardware so far. The scripts were written against Darner's source of 2026-12-05 and checked statically, but not yet run on a 7900 GRE. Run `-Check` first and open an issue with its output if anything is off.
- Darner's maintainers test on NVIDIA. AMD support is community-reported.
- Base frame rates of about 10–30 fps before frame generation are normal for this layer on any card.
- When reporting a problem upstream, attach Darner's log zip (F1 > TOOLS > ZIP LOGS FOR A BUG REPORT) and say it was an RX 7900 GRE.

## Licence

GPL-3.0-or-later, like Darner. The log reading follows Darner's `scripts/play-rig.ps1`. AMD's FidelityFX files are AMD's, under AMD's licence; darner.exe fetches them from AMD.
