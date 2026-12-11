# Frame generation at a stationary 1440p storefront

Fixed 3× produced **62.35 visible changes per second** on an RTX 4070 at a nighttime storefront. Fixed 2× produced **49.77** at the same spot. Larp rendered about 24–26 application frames per second in all three tests. Both fixed settings kept the longest measured display gap below 71 ms.

**Only the fixed 2× and fixed 3× runs kept the same Windows presentation mode throughout.** Both used `Hardware: Independent Flip` for every measured visible interval. A different window had briefly taken focus before the Follow game sample, and presentation mode continued to change during it. The 20 long gaps in that sample cannot be attributed to the multiplier alone.

| External unlocker setting | Frames in the plugin’s latest output query | App FPS | Visible changes/s | Display p99 | Longest visible gap | Gaps ≥100 ms |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Follow game, requested 2× | 1 | 24.17 | 23.84 | 149.77 ms | 279.54 ms | 20 |
| Fixed 3× | 3 | 24.39 | 62.35 | 51.04 ms | 69.43 ms | 0 |
| Fixed 2× | 2 | 25.54 | 49.77 | 52.22 ms | 70.70 ms | 0 |

All three samples came from one session with the character standing in the same place. The game ran in Series X mode at 2560×1440 with DLSS Balanced, the title’s default frame-rate setting, Reflex Boost and the Streamline backend. An Arc A380 remained available for expanded texture offload. The in-game frame-generation setting stayed at 2×. The external MFG Unlocker 1.7.3.5 supplied each mode in the table. Median geometry varied from 4,696 to 4,822 draws/frame. Each setting was sampled once. Driving performance and input latency remain unmeasured by this comparison.

The plugin reported each requested multiplier as applied. Its latest output query consistently reported **one** frame during the Follow game sample, **three** during fixed 3× and **two** during fixed 2×. Sample lengths were 44, 73 and 72 seconds.

Of the Follow game sample’s 1,049 complete visible intervals, 19 ended on a `Hardware Composed: Independent Flip` row. All 19 lasted at least 100 ms, and 18 of those rows followed a visible `Hardware: Independent Flip` row. The remaining 1,030 intervals ended on `Hardware: Independent Flip`, with one gap of at least 100 ms. Another 56 `Composed: Flip` submissions had no corresponding complete visible interval. These classifications describe the row ending each gap. A repeat with stable presentation mode is needed to isolate the effect of Follow game.

Larp’s application FPS is its frame count divided by elapsed time across complete renderer reporting windows. Visible changes/s divides the number of complete positive `MsBetweenDisplayChange` intervals by their total duration on the game’s swap chain. PresentMon 2.6.1 reported every frame type as `Application`, so these data measure display cadence without identifying individual generated frames. Display p99 is the 99th percentile of individual visible intervals. [Aggregate measurements](rtx4070-storefront-frame-pacing.csv) · [PresentMon metric definitions](https://github.com/GameTechDev/PresentMon/blob/v2.6.1/README-ConsoleApplication.md#csv-output)

## The 932 ms pause

A five-minute observation of this session mixed play, menus and settings transitions and included the first storefront sample. PresentMon recorded 35 display gaps of at least 100 ms and one of **931.94 ms**. That pause coincided with a 904.2 ms renderer gap in a window with 105 draws/frame and 7% render GPU busy. The 50 windows with at least 1,000 draws/frame averaged 24.27 app FPS, with a worst renderer gap of 200.2 ms.

The 16 GiB pagefile reached 6.02% use during the five minutes. At least 7,310 MiB of commit headroom and 3,559 MiB of available RAM remained. Those counters provide no evidence of pagefile exhaustion. The 932 ms pause occurred during a low-draw transition, and its specific cause remains unresolved.

Joe Martin provided the RTX 4070 and Arc A380 system and the playtest that led to this comparison.
