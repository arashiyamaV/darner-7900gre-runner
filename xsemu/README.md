# Darner (RX 7900 GRE): a runner for XSEmu Launcher

[XSEmu Launcher](https://github.com/zortos293/XSEmu) plays each game with a *runner*, chosen from its runner catalog. Its own Darner entry is set up for NVIDIA RTX:
- it starts in Series S,
- it forces 32-wide shader translation,
- it's pinned to Darner v2026.12.01.02, which is older than Darner's AMD fixes.

This folder adds a second Darner runner, **Darner (RX 7900 GRE)**, tuned for an RX 7900 GRE + i5-13400F + 32 GB PC. It uses the same darner.exe with different arguments and defaults.

## Install it

1. Close XSEmu Launcher.
2. Run `Use-XSEmu-Catalog.cmd`. It points the launcher's `runners/catalogUrl` setting at [`catalog.json`](catalog.json) here, which is XSEmu's own list plus this runner. It backs up `settings.ini` first.
3. Open XSEmu Launcher, go to **Runners**, press **Refresh list**, and install **Darner (RX 7900 GRE)**.
4. On the game's page, set **Runs with** to it. Run **Warm-up** once: it's Darner's own preload.

`Use-XSEmu-Catalog.cmd -Undo` puts the launcher back on XSEmu's own list.

A daily GitHub workflow rebuilds `catalog.json` from XSEmu's catalog, so every other runner stays listed and pinned exactly as XSEmu has them. The workflow also moves this runner's pin to Darner's newest release that publishes a SHA-256 for darner.exe, and runs XSEmu's own catalog checker before committing.

## What it sets

| | Darner (XSEmu's entry) | Darner (RX 7900 GRE) |
|---|---|---|
| Console | Series S | Series X (Series S as a setting) |
| Picture | F1 menu's | 2560×1440 output, FSR Quality (settings: 1080p scene to 1440p, 4K; Balanced, Performance) |
| Upscaling / frame gen | DLSS (NVIDIA) | `--fg-type fsr4`: AMD's FidelityFX upscaler (FSR 4.1 INT8 where offered on RDNA 3, else 3.1) + FSR frame generation 2x |
| Device-loss guard | Darner's AMD default (relay 0, about half speed) | **Fast device-loss guard** on: `DARNER_AMD_LOSS_GUARD=split` (needs Resizable BAR + 24H2). Turn it off if the card is lost |
| Shader waves | `DARNER_HOST_WAVE=32` | the card's own (64 on RDNA) |
| Constants-heap port | on | `DARNER_PORT_CONSTANTS=0` |
| Per-start rules | off | `DARNER_AUTO_SWITCHES=1` (texture room for frame gen on 16 GB, shader workers by commit room) |
| P-cores | not set | **Game threads on P-cores first** switch (`DARNER_TITLE_AFFINITY=fast`), off by default: compare both on an i5-13400F |
| Pin | v2026.12.01.02 | v2026.12.03.02 (`907ce3ea…d973`), moved daily |

Rows saved in Darner's in-game F1 menu still win over the console, output, FSR and frame-generation picks; that's how Darner reads them. The `--set` switches win over F1.

The evidence behind each choice is in the [main README](../README.md#what-other-people-found-and-what-the-runner-does-with-it).

## Files

| File | What it is |
|---|---|
| `darner-7900gre.json` | The runner entry (XSEmu catalog schema 1) |
| `catalog.json` | XSEmu's catalog + the entry: what the launcher reads |
| `build_catalog.py` | Merges them, and with `--repin` moves the pin |
| `use-catalog.ps1`, `Use-XSEmu-Catalog.cmd` | Set or undo `runners/catalogUrl` in `%LOCALAPPDATA%\XSEmu\XSEmuLauncher\settings.ini` |
| `../.github/workflows/xsemu-catalog.yml` | The daily rebuild |

## Status

The catalog passes XSEmu's own `scripts/check_runner_catalog.py` and catalog tests. It hasn't been run in the launcher on a 7900 GRE yet. If the launcher names a problem with the entry on its Runners page, open an issue with that line.
