# Larp secondary GPU offload

An experimental Windows add-on for LarpCity v1.3.0. The primary GPU renders the game. A second GPU can prepare streamed textures, freeing CPU time that Larp would otherwise spend rearranging tiled texture data. Intel, AMD and NVIDIA hardware adapters are eligible for the secondary role. The primary retains the game's selected upscaler and frame generation.

## Install and play

1. Download **larp-arc-offload-v0.2.0-windows-x64.zip** from the release assets and extract the entire archive. It contains separate executables for the official NVIDIA and AMD Windows editions. [Community releases](https://github.com/jthmz/larp-arc-offload/releases)
2. **Already playing Larp?** Open **Play.cmd**. It checks the stock executable and launcher, picks the matching patched edition, and launches Series X. Use **Install.cmd** for setup only. For a custom location, run `.\Install.ps1 -LarpRoot 'D:\Games\Larp'`.
3. **New installation?** Open **New-Setup.cmd** and choose your own game directory. Setup downloads the official FULL archive for your render GPU, checks its published SHA-256, and installs in `%LOCALAPPDATA%\LarpCity-Secondary`. To select the edition yourself, run `.\New-Setup.cmd -Edition AMD` or `.\New-Setup.cmd -Edition NVIDIA`. [Supported upstream release](https://github.com/larpcity/larp/releases/tag/v1.3.0)
4. Start **series-x-secondary.cmd** in your Larp folder. Add `-SeriesS` to select Series S. The launcher reads your existing game location, saves, and graphics options.

For the wider test, run **`Play.cmd -MoreTextures`** from the extracted release. The installed launcher accepts the same option. To return to the default coverage, launch again without it. Your original `series-x.cmd` starts stock Larp. Use **Uninstall.cmd** to remove this experiment. The earlier A380-only build has its own `series-x-arc.cmd` and uninstaller.

## What the second GPU does

A DirectStorage worker sends a tiled texture mip to a D3D11 compute shader. The shader reorders the elements, and the worker copies the completed rows into upload memory for the render GPU. The GPUs keep their own memory. Offload happens when eligible assets stream in, so secondary utilization can be low between uploads.

| Streaming mode | Eligible mip output | Data |
| --- | --- | --- |
| Default | 256 KiB to 4 MiB | Block-compressed textures with 8- or 16-byte blocks |
| `-MoreTextures` | 64 KiB to 4 MiB | The default formats plus uncompressed textures with 4-, 8-, or 16-byte elements |

Both modes support six non-XOR tiled layouts for 2D, single-sample textures with standalone mips. The runtime skips the render adapter and software adapters. Before a secondary gets any game data, it must return the same bytes as the CPU reference. Unsupported layouts, busy secondary workers and device errors use Larp's CPU path. Transferring data across PCIe takes time and can make an upload slower.

## Read the live results

While playing, open `logs\secondary-play.log.err` in the Larp folder. After exit, use `logs\secondary-play.log`.

- **host device: selected high-performance adapter** names the render GPU.
- **secondary GPU self-check passed** names the compute GPU that passed the reference check.
- **secondary GPU readback completed** confirms that a real game texture went through that device.
- **secondary GPU transfer summary** reports completed jobs, MiB and worker time over active intervals. Worker time includes upload, waiting and readback. A slow-transfer message marks a job lasting at least one 60 Hz frame.

To investigate stutter, compare **times between presents** on the same save, route, console model, resolution, upscaler mode and frame-generation setting. Check whether slow secondary transfers recur at the same times as long present intervals. A single Task Manager utilization snapshot cannot establish that relationship.

The included comparison script reads two local logs and reports the number of comparable samples, median application FPS, GPU busy time, median of the reported window p99s, and the longest observed interval. It accepts a finished log or the live `.err` file. Supply your own draw-count range when testing another scene.

```powershell
.\Compare-Logs.ps1 -Baseline .\baseline.log -Candidate .\candidate.log -MinDraws 4500 -MaxDraws 7999
```

## Compatibility and evidence

A Series X session at 2560×1440 with DLSS Balanced used an RTX 4070 to render and an Intel Arc A380 to prepare textures. With `-MoreTextures`, the first ten transfer summaries recorded 2,646 completed jobs and 696 MiB of texture output over 158 seconds. The first 64 KiB job took 0.388 ms. The earlier A380-only build and this build had similar application FPS in the sampled scenes. The scenes had different draw counts, so the comparison cannot establish a frame-rate or stutter improvement.

A separate hardware test reversed the GPU roles as well. Both secondary devices matched the CPU reference in all 120 cases per device, covering compressed and uncompressed data and row padding. The AMD edition passed its software tests. Radeon hardware validation is still open.

## Build and test

Use an x64 Visual Studio developer shell with Git, Rust **1.98.1** for `x86_64-pc-windows-msvc`, the Windows SDK, and the DirectX Shader Compiler. Use a neutral checkout directory such as `D:\build\larp-arc-offload` for a public build. An upstream guard embeds the checkout directory in the executable.

```powershell
.\Build.ps1 -Edition NVIDIA
.\Build.ps1 -Edition AMD
.\Package.ps1
```

From a patched source checkout with two compatible D3D12 hardware adapters, run the device parity test.

```powershell
cargo test --locked --release -p larp-gpu --lib real_secondary_matches_cpu_on_each_render_adapter -- --ignored --nocapture --test-threads=1
```

The release includes both patched source archives, the diff, the pinned upstream revisions, and the build and installer scripts. Game files and vendor runtimes come from the player's own game and supported Larp package.

## Credits and license

LarpCity maintains Larp and its CPU detiler. This independent community patch adds secondary-device selection, a compute detiler, diagnostics and installation tools. Larp and the patch are licensed under GPL-3.0-or-later. Third-party components retain their notices. [Upstream project](https://github.com/larpcity/larp) · [License](LICENSE)
