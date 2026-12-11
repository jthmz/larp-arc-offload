#requires -Version 5.1
$ErrorActionPreference = 'Stop'
$compare = Join-Path (Split-Path $PSScriptRoot -Parent) 'Compare-Logs.ps1'
$dir = Join-Path ([IO.Path]::GetTempPath()) ('joe-dash-log-test-' + [guid]::NewGuid().ToString('N'))
[void][IO.Directory]::CreateDirectory($dir)
$main = Join-Path $dir 'play.log'
$partial = Join-Path $dir 'partial.log'
function FrameWindow($Second,$Frames,$Fps,$Draws,$Worst) {
    $stamp = '2026-01-01T00:00:' + $Second
    "$stamp.000000Z INFO larp_gpu::host: times between presents over $Frames frames: 99th 60.0, longest $Worst;"
    "$stamp.001000Z INFO larp_gpu::host: $Fps fps, $Draws draws/frame; the card about 90% busy"
}
try {
    $lines = @(FrameWindow '00' 150 30 10 200
        FrameWindow '05' 150 30 5000 100
        FrameWindow '15' 200 20 5000 150
        # The preceding ten-second hole is missing a report. 125 frames at 25 FPS cover only five seconds.
        FrameWindow '25' 125 25 5000 70)
    [IO.File]::WriteAllLines($main,[string[]]$lines)
    [IO.File]::WriteAllLines($main+'.err',[string[]]$lines)
    [IO.File]::WriteAllLines($partial,[string[]]@('2026-01-01T00:00:30Z INFO larp_gpu::host: 30 fps, 5000 draws/frame; the card about 80% busy'))
    $results = @{}
    foreach ($r in (& $compare -Baseline $main -Candidate $partial -AsObject)) { $results[$r.Metric] = $r }
    if ($results['Matching windows'].Baseline -ne 3 -or $results['Windows with interval data'].Baseline -ne 3) {throw 'Merged logs were counted twice or the draw filter failed.'}
    if ($results['Windows with a gap >= 100 ms'].Baseline -ne 2 -or $results['Windows with a gap >= 100 ms'].Candidate -ne 'Unavailable') {throw 'The hitch threshold or missing-data result is wrong.'}
    if ($results['Timed coverage (s)'].Baseline -ne 15 -or $results['App FPS over timed coverage'].Baseline -ne 23.33) {throw 'FPS must use total frames over verified time and omit incomplete windows.'}
    $custom = & $compare -Baseline $main -Candidate $partial -HitchThresholdMs 151 -AsObject | Where-Object Metric -eq 'Windows with a gap >= 151 ms'
    if ($null -eq $custom -or $custom.Baseline -ne 0) {throw 'A valid zero-hitch result is missing.'}
    [IO.File]::WriteAllLines($partial,[string[]]@(FrameWindow '05' 150 30 5000 103))
    $single = & $compare -Baseline $main -Candidate $partial -AsObject | Where-Object Metric -eq 'Worst single interval (ms)'
    if ($single.Candidate -ne 103) {throw 'A single measured interval should report its worst gap.'}
    $scope=@{Baseline=$main;Candidate=$main;AsObject=$true;
        BaselineRangeUtc=@('2026-01-01T00:00:00Z','2026-01-01T00:00:05Z');
        CandidateRangeUtc=@('2026-01-01T00:00:05Z','2026-01-01T00:00:25Z')}
    $bounded=@{}; foreach ($r in (& $compare @scope)) {$bounded[$r.Metric]=$r}
    if ($bounded['Matching windows'].Baseline -ne 1 -or $bounded['App FPS over timed coverage'].Baseline -ne 30 -or
        $bounded['Matching windows'].Candidate -ne 1 -or $bounded['App FPS over timed coverage'].Candidate -ne 20 -or
        $bounded['Worst single interval (ms)'].Baseline -ne 100 -or $bounded['Configuration and render-size scope'].Baseline -ne 'Whole input log') {throw 'Ranged summaries must include complete, consistent windows and label whole-log configuration.'}
    $scope.BaselineRangeUtc=@('2026-01-01T00:00:00.0000001Z','2026-01-01T00:00:14.9999999Z')
    $empty=& $compare @scope | Where-Object Metric -eq 'App FPS over timed coverage'
    if ($empty.Baseline -ne 'Unavailable') {throw 'Counted an incomplete edge window.'}
    $scope.Remove('CandidateRangeUtc')
    try {& $compare @scope;throw 'Accepted only one range.'} catch {if ($_.Exception.Message -notlike 'Provide a UTC*') {throw}}
    $scope.CandidateRangeUtc=@('2026-01-01T00:00:06Z','2026-01-01T00:00:05Z')
    try {& $compare @scope;throw 'Accepted reversed range.'} catch {if ($_.Exception.Message -notlike 'The UTC interval*') {throw}}
    $scope.CandidateRangeUtc=@('2026-01-01T00:00:01','2026-01-01T00:00:05Z')
    try {& $compare @scope;throw 'Accepted ambiguous time zone.'} catch {if ($_.Exception.Message -notlike 'Use an ISO*') {throw}}
    'Passed independent UTC ranges, exact boundaries, crossing-window exclusion, insufficient data and malformed ranges.'
    'Passed deduplication, draw filter, threshold boundary, missing data, and weighted frame coverage.'
} finally {
    foreach ($file in @($main, ($main+'.err'), $partial)) { if ([IO.File]::Exists($file)) { [IO.File]::Delete($file) } }
    [IO.Directory]::Delete($dir)
}
