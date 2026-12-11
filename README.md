# Joe Dash

A Windows launcher and in-game GPU dashboard for LarpCity v1.3.0, created from Joe Martin's single- and dual-GPU playtests. Play with one render GPU or assign eligible streamed textures to a second Intel, AMD or NVIDIA adapter.

## Install and play

1. On the releases page, download **JoeDash-Setup.exe** from the preview you want and double-click it. It contains both patched Windows x64 editions and the launcher. The ZIP edition opens through **Joe Dash.cmd** after extraction. [Download Joe Dash](https://github.com/jthmz/larp-arc-offload/releases)
2. Joe Dash starts in **Single GPU** mode, with the CPU preparing streamed textures. Choose **Secondary GPU** to try that work on a second card. The CPU finished sooner on the tested PCIe Gen3 ×1 link. [Texture transfer measurements](benchmarks/rtx4070-a380-gen3x1.csv)
   Choose **Game setting** for graphics options you want Larp to manage. Joe Dash remembers the choices you use.
3. Click **Install and play**. Joe Dash recognizes existing Larp installations. For a first installation, select your render GPU's package and your own game folder when prompted. Setup downloads and checks the matching official runtime. [Supported upstream release](https://github.com/larpcity/larp/releases/tag/v1.3.0)
4. Press **F2** for GPU status, **F9** for the FPS panel, and **F10** for Larp's graphics settings. Start Joe Dash again to change modes.

When an installed external MFG Unlocker reports an active connection to this game, Joe Dash shows the applied mode and multiplier, the frame count in the plugin’s last output query, and the **Backspace** menu shortcut. The count comes from the plugin’s latest query. Use a frame-time measurement to check display cadence.

The GPU dashboard shows the busiest Windows engine for this game on each adapter, the PCIe generation and lane width reported by each Windows device endpoint, and completed game texture transfers. A dash means the reading is unavailable. The maximum frame gap covers the last dashboard refresh interval.

The default fresh install location is `%LOCALAPPDATA%\LarpCity-JoeDash`. Existing installations get a separate `bin-joe-dash` folder and `series-x-joe-dash.cmd`. Your original `series-x.cmd` starts stock Larp. **Uninstall.cmd** removes the Joe Dash game integration.

To update from preview.2 or preview.3, close the game, open the preview.4 **JoeDash-Setup.exe**, and click **Play** with your existing Larp folder selected. Preview.4 reuses an unmodified preview.3 integration. For a verified preview.2 installation, setup checks the executable, launcher and runtime DLLs, then replaces the executable and records its new hash. Your saves, mod profiles and game settings stay in place. If Windows interrupts that update, reopen the new launcher and click **Play** again. [Joe Dash releases](https://github.com/jthmz/larp-arc-offload/releases)

For a different earlier build, use that preview's **Uninstall.cmd** first. If its uninstaller preserves edited files in `bin-joe-dash`, move that folder aside and keep it for reference.

Preview.4 uses the same game binaries as preview.3. Two live Windows close requests on the NVIDIA edition reached the title's suspend sequence and exited with code 0. Between closes, gameplay resumed at the same nighttime storefront from a copied checkpoint whose three file hashes matched the original. [Preview.3 release and verification](https://github.com/jthmz/larp-arc-offload/releases/tag/v0.3.0-preview.3)

For command-line launches, use `Play.cmd -SingleGpu -Dashboard` or `Play.cmd -MoreTextures -Dashboard -Resolution 1440p -DisplayMode borderless -FpsPanel mini`. These switches apply to that launch. Fresh setup supports the official NVIDIA and AMD render editions. Other secondary adapters must pass the runtime check on the player's PC.

## What the second GPU does

A DirectStorage worker sends a tiled texture mip to a D3D11 compute shader. The shader reorders the elements, and the worker copies the completed rows into upload memory for the render GPU. The GPUs keep their own memory. Offload happens when eligible assets stream in, so secondary utilization can be low between uploads.

| Streaming mode | Eligible mip output | Data |
| --- | --- | --- |
| Default | 256 KiB to 4 MiB | Block-compressed textures with 8- or 16-byte blocks |
| `-MoreTextures` | 64 KiB to 4 MiB | The default formats plus uncompressed textures with 4-, 8-, or 16-byte elements |
| `-PackedTextures` (preview) | 64 KiB to 4 MiB | Includes the wider mode and eligible word-aligned textures with 1- or 2-byte elements |

All three texture modes support six non-XOR tiled layouts for 2D, single-sample textures with standalone mips. The runtime skips the render adapter and software adapters. Before a secondary gets any game data, it must return the same bytes as the CPU reference. Unsupported layouts, busy secondary workers and device errors use Larp's CPU path. Transferring data across PCIe takes time and can make an upload slower.

## Read the live results

While playing, open `logs\joe-dash-play.log.err` in the Larp folder. After exit, use `logs\joe-dash-play.log`.

- **host device: selected high-performance adapter** names the render GPU.
- **secondary GPU self-check passed** names the compute GPU that passed the reference check.
- **secondary GPU readback completed** confirms that a real game texture went through that device.
- **secondary GPU transfer summary** reports completed jobs, MiB and worker time over active intervals. Worker time includes upload, waiting and readback. A slow-transfer message marks a job lasting at least one 60 Hz frame.

To investigate stutter, compare **times between presents** on the same save, route, console model, resolution, upscaler mode and frame-generation setting. Check whether slow secondary transfers recur at the same times as long present intervals. A single Task Manager utilization snapshot cannot establish that relationship.

The comparison script accepts a finished log or the live `.err` file. It reports application FPS, GPU busy time, the median of the window p99s, and the longest present interval. The hitch row counts how many sampled windows contained at least one gap of 100 ms or longer. Use `-HitchThresholdMs` to change that threshold. Timed coverage and its FPS use the frame counts and elapsed time of complete, consistent windows. Supply a draw-count range appropriate to the scene. Add `-AsObject` to export the rows with PowerShell.

```powershell
.\Compare-Logs.ps1 -Baseline .\baseline.log -Candidate .\candidate.log -MinDraws 4500 -MaxDraws 7999
```

Use `-BaselineRangeUtc` and `-CandidateRangeUtc` to compare complete frame-timing windows between recorded landmarks in one or two logs. [Compare matched route segments](https://github.com/jthmz/larp-arc-offload/blob/main/benchmarks/matched-frame-pacing.md)

For a finished PresentMon 2.6.1 CSV, `Measure-DisplayCadence.ps1` reads the visible display intervals for each Larp process and swap chain. It reports display changes per second, p99, longest gap and the number of gaps of at least 100 ms. `-ByMode` shows which Windows presentation mode ended each interval, including transitions. Compare captures of the same scene with the game in focus and inspect any changes in presentation mode. [PresentMon CSV metrics](https://github.com/GameTechDev/PresentMon/blob/v2.6.1/README-ConsoleApplication.md#csv-output)

```powershell
.\Measure-DisplayCadence.ps1 -Path .\fixed-2x.csv,.\fixed-3x.csv -ByMode |
    Format-Table Capture,PresentMode,VisibleChangesPerSecond,DisplayP99Ms,LongDisplayGaps
```

## Compatibility and evidence

### RTX 3080 with an RTX 2080

Choose the **NVIDIA** package and start with **Single GPU**. Press **F2** in the game and check that the RTX 3080 renders. Joe Dash follows the Windows high-performance adapter order, which can vary between PCs. Both GPUs support DLSS Super Resolution. Leave native DLSS Frame Generation off on this pair. [NVIDIA feature support](https://www.nvidia.com/en-us/geforce/technologies/dlss/)

To try the RTX 2080, select **Secondary GPU** and **Standard** textures. The worker identifies the render adapter by its Windows device ID for this session (DXGI LUID), so two cards from NVIDIA can serve distinct roles. The dashboard names the worker after it passes a CPU reference check. A completed transfer confirms it prepared a game texture. Use the following check with a live `.err` or a finished `.log` and the full model names shown by the game. [Download the GPU pair check](https://github.com/jthmz/larp-arc-offload/blob/main/Test-GpuPair.ps1)

```powershell
.\Test-GpuPair.ps1 -LogPath 'C:\path\to\Larp\logs\joe-dash-play.log.err' -RenderGpu 'NVIDIA GeForce RTX 3080' -TextureGpu 'NVIDIA GeForce RTX 2080'
```

The launcher has been tested with simulated inventories listing these two models in either order. A physical playtest of this exact pair is still open. For a performance comparison, warm the same save and drive the same route on the 3080 alone and with the 2080 helping. Keep the mode with fewer long frame intervals across repeat passes. [Frame-time comparison](benchmarks/matched-frame-pacing.md)

### Hardware measurements

A stationary 1440p storefront test on the RTX 4070 measured 49.77 visible changes/s with fixed 2× frame generation and 62.35 with fixed 3×. Larp rendered 25.54 and 24.39 application FPS respectively. The report also documents a Follow game sample and a five-minute stutter trace. [Frame pacing measurements](https://github.com/jthmz/larp-arc-offload/blob/main/benchmarks/rtx4070-storefront-frame-pacing.md)

A Series X session at 2560×1440 with DLSS Balanced used an RTX 4070 to render and an Intel Arc A380 to prepare textures. With `-MoreTextures`, the first ten transfer summaries recorded 2,646 completed jobs and 696 MiB of texture output over 158 seconds. The first 64 KiB job took 0.388 ms. The earlier A380-only build and this build had similar application FPS in the sampled scenes. The scenes had different draw counts, so the comparison cannot establish a frame-rate or stutter improvement.

A hardware test reversed the GPU roles. Each device matched the CPU reference in all 168 cases, including compressed, uncompressed and packed textures with padded rows. The NVIDIA GPU software suite passed 458 tests. Both Windows editions passed installation and launcher checks using their official runtime packages. Radeon hardware validation is still open.

In the preview, the A380 matched the CPU output in 48 additional packed-texture cases. On the test system's PCIe Gen3 ×1 host link, a 4 MiB packed texture took about 14 ms through the A380 and 0.25–0.31 ms on the CPU in a standalone warmed benchmark. All four tested sizes, from 64 KiB to 4 MiB, favored the CPU. Packed textures are an explicit experiment. Leave that switch off for the tested configuration.

The CPU also finished sooner and used fewer calling-thread cycles in all 25 tested **standard and expanded** texture layouts on this system. At 1 MiB, median completion took 54–69 µs on the CPU and 4.29–4.44 ms through the Arc. Each layout used four warm-up pairs followed by 21 paired samples with alternating execution order, four deterministic inputs, and the same mapped RTX upload buffer. These results favor Single GPU for texture preparation on this Gen3 ×1 link. An in-game comparison is needed to quantify the frame-time effect. The CSV reports microseconds and CPU thread cycles for the median and 90th percentile. [Transfer measurements](benchmarks/rtx4070-a380-gen3x1.csv)

## Build and test

Use an x64 Visual Studio developer shell with Git, Rust **1.98.1** for `x86_64-pc-windows-msvc`, the Windows SDK, and the DirectX Shader Compiler. Use a neutral checkout directory such as `D:\build\larp-arc-offload` for a public build. An upstream guard embeds the checkout directory in the executable.

```powershell
.\Build.ps1 -Edition NVIDIA
.\Build.ps1 -Edition AMD
.\Package.ps1
$zip = Get-Item .\dist\JoeDash-v0.3.0-preview.4-windows-x64.zip
.\Build-JoeDashSetup.ps1 -Archive $zip.FullName -ExpectedSha256 (Get-FileHash $zip.FullName).Hash -Version '0.3.0-preview.4' -OutputFile .\dist\JoeDash-Setup.exe
```

From a patched source checkout with two compatible D3D12 hardware adapters, run the device parity test.

```powershell
cargo test --locked --release -p larp-gpu --lib real_secondary_matches_cpu_on_each_render_adapter -- --ignored --nocapture --test-threads=1
```

The release includes both patched source archives, the diff, the pinned upstream revisions, and the build and installer scripts. Game files and vendor runtimes come from the player's own game and supported Larp package.

## Credits and license

**Joe Martin** proposed the secondary-GPU offload project and the in-game dashboard, provided the RTX 4070 and Arc A380 test system, and playtested the 1440p Series X configuration.

LarpCity maintains Larp and its CPU detiler. This independent community patch adds secondary-device selection, a compute detiler, diagnostics and installation tools. Larp and the patch are licensed under GPL-3.0-or-later. Third-party components retain their notices. [Upstream project](https://github.com/larpcity/larp) · [License](LICENSE)
