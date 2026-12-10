# Larp Arc Offload

An experimental Windows add-on for players who render with an NVIDIA GPU and have a spare **Intel Arc A380**. It gives the A380 a job during texture streaming. The primary GPU still renders the frames and runs the game's selected upscaler and frame generation.

## Install and play

1. Download **larp-arc-offload-v0.1.0-windows-x64.zip** and extract the entire archive to a folder. The release ZIP includes the patched executable. [Community releases](https://github.com/jthmz/larp-arc-offload/releases)
2. **First-time Larp install:** open **New-Setup.cmd** and choose your own game folder. Setup downloads the official 127 MiB Windows NVIDIA package from LarpCity, checks its published SHA-256, and installs it with the Arc add-on in `%LOCALAPPDATA%\LarpCity-Arc`. Then use step 4. [Supported upstream release](https://github.com/larpcity/larp/releases/tag/v1.3.0)
3. **Existing Larp v1.3.0 Windows NVIDIA install:** open **Play.cmd**. On first use it installs the patch beside your current build and starts Series X. For setup only, use **Install.cmd**. You can also specify the Larp folder from PowerShell with `./Install.ps1 -LarpRoot 'D:\Games\Larp'`. The installer verifies the stock executable and launcher.
4. On later runs, use **series-x-arc.cmd** in the Larp folder. The installed launcher reads the same game location, saves and options as the regular launcher. To switch back, start **series-x.cmd**. To remove the add-on, run **Uninstall.cmd** in the extracted release folder.

## Check that the Arc did work

Open `logs\arc-play.log` under the Larp folder after a session. While the game is open, the launcher also writes `logs\arc-play.log.err`. Search for **first Arc GPU readback completed**. That message means a streamed mip actually went through the secondary GPU. A message that offload was requested, or that the adapter was created, describes an earlier step.

The patch processes eligible 2D block-compressed mips with 256 KiB to 4 MiB of output. A DirectStorage worker submits the tiled data to an A380 compute shader, waits for a GPU completion event, and copies the linear rows into Larp's upload memory. Small mips, mip tails, unsupported layouts, busy workers and device failures use Larp's CPU detiler. The adapter selector targets PCI vendor/device `8086:56A5` and excludes the active render adapter.

## What has been tested

On an RTX 4070 and Arc A380, 48 hardware dispatches matched Larp's CPU detiler byte for byte across six layouts, two block widths, multiple mips and array slices. The test also checked padding between output rows. This verifies the texture conversion. In-game FPS and streaming-stutter improvements are unmeasured. Copying data across a slow PCIe link can make a texture upload take longer.

## Build from source

The patch applies to upstream commit `f2d29fea48a920b608c2e750d25ebfe06e0288c2`. Use a Windows x64 developer shell with Git, Rust **1.98.1** for `x86_64-pc-windows-msvc`, Microsoft C++ Build Tools, Windows SDK libraries and the DirectX Shader Compiler. For a public build, use a checkout outside your user profile, such as `D:\build\larp-arc-offload`. An upstream source-tree check embeds the checkout path in the executable. [Upstream source at the supported revision](https://github.com/larpcity/larp/tree/f2d29fea48a920b608c2e750d25ebfe06e0288c2)

```powershell
.\Build.ps1
.\Package.ps1
```

The release includes the complete patched Larp source in `source\larp-patched-source.zip`, the standalone diff in `patches\arc-offload.patch`, the build and packaging scripts, and the license. Game data and vendor runtimes come from the player's existing installation.

To run the hardware check yourself, use the patched source directory in the same developer shell with both cards enabled.

```powershell
cargo test --locked --release -p larp-gpu --lib real_arc_matches_cpu_on_nvidia_host -- --ignored --nocapture --test-threads=1
```

## Credits and license

LarpCity maintains Larp and its CPU detiler. This independent community patch adds the secondary D3D11 device, compute shader and installation tools. Larp and the patch are licensed under GPL-3.0-or-later. Third-party components in the source retain their notices. [LarpCity](https://github.com/larpcity/larp) · [License](LICENSE)
