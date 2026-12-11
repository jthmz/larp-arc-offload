# Compare recorded sections of the same route

`Compare-Logs.ps1` can read complete application frame-timing windows from two chosen UTC intervals. Use the same save, route, heading, vehicle and graphics settings. Keep the frame generator and multiplier fixed. Warm the route first and record the actual start and end landmarks for each pass. Repeat with the order reversed to reduce warm-cache and order effects.

Run the command from PowerShell with two existing Larp logs. The timestamps below are examples.

```powershell
$ranges = @{
    BaselineRangeUtc = @('2026-01-01T10:10:00Z', '2026-01-01T10:11:00Z')
    CandidateRangeUtc = @('2026-01-01T10:20:00Z', '2026-01-01T10:21:00Z')
}
.\Compare-Logs.ps1 -Baseline .\first.log -Candidate .\second.log @ranges
```

For two phases from one recording, pass the same log to both arguments. The report counts complete renderer windows inside each range with matching frame counts and elapsed time. Check the timed coverage and draw filter. The configuration and render-size rows describe observations across the whole file. Confirm that settings stayed fixed during each selected section. Application FPS divides total application frames by their measured seconds. A window containing a frame gap at or above the selected threshold counts once. The median of window P99s summarizes those windows. Raw display events from a separate display trace are needed for displayed frame cadence and individual hitch counts.

Preserve route notes, capture gaps and workload evidence alongside measurements. If modes encountered different traffic, or the route generated no eligible streamed textures, the samples cannot establish a texture-offload benefit. Aggregate reports can be shared without distributing logs, screenshots, saves or external plugins.
