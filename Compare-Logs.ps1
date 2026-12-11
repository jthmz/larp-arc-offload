#requires -Version 5.1
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$Baseline,
    [Parameter(Mandatory)][string]$Candidate,
    [ValidateRange(0,2147483647)][int]$MinDraws = 4500,
    [ValidateRange(0,2147483647)][int]$MaxDraws = 7999,
    [ValidateRange(1,60000)][int]$HitchThresholdMs = 100,
    [ValidateCount(2,2)][string[]]$BaselineRangeUtc,
    [ValidateCount(2,2)][string[]]$CandidateRangeUtc,
    [switch]$AsObject
)

$ErrorActionPreference = 'Stop'
if ($MinDraws -gt $MaxDraws) { throw 'MinDraws must be less than or equal to MaxDraws.' }
$numericCulture = [Globalization.CultureInfo]::InvariantCulture
if ([bool]$BaselineRangeUtc -ne [bool]$CandidateRangeUtc) { throw 'Provide a UTC start and end for both logs.' }
function Read-Range([string[]]$Values) {
    if (!$Values) {return}
    $times = @(foreach ($value in $Values) {
        if ($value -cnotmatch '^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d(?:\.\d{1,7})?Z$') {throw 'Use an ISO 8601 UTC timestamp ending in Z.'}
        [DateTimeOffset]::Parse($value, $numericCulture)
    })
    if ($times[0] -ge $times[1]) {throw 'The UTC interval must end after it starts.'}
    $times
}
$baselineRange = @(Read-Range $BaselineRangeUtc)
$candidateRange = @(Read-Range $CandidateRangeUtc)
$timestamp = '^\s*(?<stamp>\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d(?:\.\d+)?Z)\b'
$interval = 'times between presents over (?<frames>\d+) frames:.*?\b99th\s+(?<p99>[\d.]+),\s+longest\s+(?<longest>[\d.]+)'
$performance = '(?<fps>[\d.]+) fps,.*?(?<draws>\d+) draws/frame;'

function Get-Median([double[]]$Values) {
    $sorted = @($Values | Sort-Object)
    $mid = [int][Math]::Floor($sorted.Count / 2)
    if ($sorted.Count % 2) { return $sorted[$mid] }
    return ($sorted[$mid - 1] + $sorted[$mid]) / 2
}

function Read-Run([string]$Name, [DateTimeOffset[]]$Range) {
    $base = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Name)
    if ($base.EndsWith('.err', [StringComparison]::OrdinalIgnoreCase)) { $base = $base.Substring(0,$base.Length - 4) }
    $paths = @($base, ($base + '.err')) | Where-Object { [IO.File]::Exists($_) }
    if (!$paths) { throw "Cannot find $Name or its companion log." }
    $windows = @{}
    $dimensions = [Collections.Generic.List[string]]::new()
    $settings = @{ Console='Unavailable'; Output='Unavailable'; Upscaler='Unavailable'; Mode='Unavailable' }
    foreach ($path in $paths) {
        try { $file = [IO.File]::Open($path, 'Open', 'Read', ([IO.FileShare]::ReadWrite -bor [IO.FileShare]::Delete)) }
        catch [IO.FileNotFoundException] { continue } # Launcher merged stderr while opening it.
        $reader = [IO.StreamReader]::new($file)
        $lastInterval = $null
        $previousAt = $null
        try {
            while ($null -ne ($line = $reader.ReadLine())) {
                $line = $line -replace '\x1b\[[0-9;]*m',''
                if ($line -match '^console\s+(.+?)\s*$') { $settings.Console = $Matches[1] }
                if ($line -match '^resolution\s+.*?output size this run:\s*(\d+x\d+)') { $settings.Output = $Matches[1] }
                if ($line -match '^settings\s+.*options set:') {
                    if ($line -match '\bupscaler=([^,;\s]+)') { $settings.Upscaler = $Matches[1] }
                    if ($line -match '\bupscaler_mode=([^,;\s]+)') { $settings.Mode = $Matches[1] }
                    if ($line -match '\bresolution=(\d+x\d+)') { $settings.Output = $Matches[1] }
                }
                if ($line -match '\brender=(\d+x\d+)\s+output=(\d+x\d+)') {
                    $settings.Output = $Matches[2]
                    if (!$dimensions.Contains($Matches[1])) { $dimensions.Add($Matches[1]) }
                } elseif ($line -match 'render=\[(\d+),\s*(\d+)\]') {
                    $size = "$($Matches[1])x$($Matches[2])"
                    if (!$dimensions.Contains($size)) { $dimensions.Add($size) }
                }
                if ($line -notmatch $timestamp) { continue }
                $stamp = $Matches.stamp
                if ($line -match $interval) {
                    $at = [DateTimeOffset]::Parse($stamp, $numericCulture)
                    $elapsed = if ($null -ne $previousAt) { ($at - $previousAt).TotalSeconds } else { 0.0 }
                    $lastInterval = @{
                        At = $at
                        From = $previousAt
                        Seconds = $elapsed
                        Frames = [long]$Matches.frames
                        P99 = [double]::Parse($Matches.p99, $numericCulture)
                        Longest = [double]::Parse($Matches.longest, $numericCulture)
                    }
                    $previousAt = $at
                } elseif ($line -match $performance) {
                    $draws = [int]$Matches.draws
                    if ($draws -ge $MinDraws -and $draws -le $MaxDraws) {
                        $fps = [double]::Parse($Matches.fps,$numericCulture)
                        $busy = $null
                        if ($line -match 'the card about (\d+)% busy') { $busy = [double]$Matches[1] }
                        $p99 = $null; $longest = $null; $frames = 0L; $seconds = 0.0
                        if ($lastInterval) {
                            $gap = ([DateTimeOffset]::Parse($stamp, $numericCulture) - $lastInterval.At).TotalSeconds
                            if ($gap -ge 0 -and $gap -lt 5) {
                                $p99 = $lastInterval.P99; $longest = $lastInterval.Longest
                                # A missing interval line can make the previous timestamp an entire window too old.
                                if ($lastInterval.Seconds -gt 0 -and $lastInterval.Frames -gt 0 -and
                                    [math]::Abs($lastInterval.Frames / $lastInterval.Seconds - $fps) -le [math]::Max(0.25,$fps * 0.02)) {
                                    $frames = $lastInterval.Frames; $seconds = $lastInterval.Seconds
                                }
                            }
                        }
                        if ($Range.Count -and ($seconds -le 0 -or $lastInterval.From -lt $Range[0] -or $lastInterval.At -gt $Range[1])) {
                            $lastInterval = $null
                            continue
                        }
                        # The launcher copies .err into the main log on exit.
                        if (!$windows.ContainsKey($stamp) -or ($null -eq $windows[$stamp].P99 -and $null -ne $p99) -or
                            ($windows[$stamp].Seconds -eq 0 -and $seconds -gt 0)) {
                            $windows[$stamp] = [PSCustomObject]@{
                                Fps=$fps; Busy=$busy
                                P99=$p99; Longest=$longest; Frames=$frames; Seconds=$seconds
                            }
                        }
                    }
                    $lastInterval = $null
                }
            }
        } finally { $reader.Dispose() }
    }
    $rows = @($windows.Values)
    $run = [ordered]@{
        'Console'=$settings.Console; 'Output size'=$settings.Output; 'Observed render size(s)'=($dimensions -join ', ')
        'Configured upscaler / mode'="$($settings.Upscaler) / $($settings.Mode)"
        'Matching windows'=$rows.Count; 'Windows with card busy data'=0; 'Windows with interval data'=0
        'Median app FPS'='Unavailable'; 'Median card busy (%)'='Unavailable'
        'Median of window p99 intervals (ms)'='Unavailable'; 'Worst single interval (ms)'='Unavailable'
        "Windows with a gap >= $HitchThresholdMs ms"='Unavailable'
        'Timed coverage (s)'=0; 'App FPS over timed coverage'='Unavailable'
    }
    if (!$run['Observed render size(s)']) { $run['Observed render size(s)'] = 'Unavailable' }
    $paired = @($rows | Where-Object { $null -ne $_.P99 })
    $run['Windows with interval data'] = $paired.Count
    if ($paired.Count) {
        $run["Windows with a gap >= $HitchThresholdMs ms"] = @($paired | Where-Object { $_.Longest -ge $HitchThresholdMs }).Count
        $run['Worst single interval (ms)'] = ($paired | Measure-Object Longest -Maximum).Maximum
    }
    $timed = @($rows | Where-Object { $_.Seconds -gt 0 })
    if ($timed.Count) {
        $seconds = ($timed | Measure-Object Seconds -Sum).Sum
        $frames = ($timed | Measure-Object Frames -Sum).Sum
        $run['Timed coverage (s)'] = [math]::Round($seconds,2)
        $run['App FPS over timed coverage'] = [math]::Round($frames/$seconds,2)
    }
    $busyRows = @($rows | Where-Object { $null -ne $_.Busy })
    $run['Windows with card busy data'] = $busyRows.Count
    if ($rows.Count -ge 2) { $run['Median app FPS'] = Get-Median $rows.Fps }
    if ($busyRows.Count -ge 2) { $run['Median card busy (%)'] = Get-Median $busyRows.Busy }
    if ($paired.Count -ge 2) {
        $run['Median of window p99 intervals (ms)'] = Get-Median $paired.P99
    }
    if ($Range.Count) {
        $run.Insert(0,'Timing interval (UTC)',($Range[0].UtcDateTime.ToString('o') + ' to ' + $Range[1].UtcDateTime.ToString('o')))
        $run.Insert(1,'Configuration and render-size scope','Whole input log')
    }
    return $run
}

$before = Read-Run $Baseline $baselineRange
$after = Read-Run $Candidate $candidateRange
$report = @($before.Keys | ForEach-Object { [PSCustomObject]@{ Metric=$_; Baseline=$before[$_]; Candidate=$after[$_] } })
if ($AsObject) { $report; return }
Write-Host "Approximately five-second windows with $MinDraws to $MaxDraws draws per frame. Median summaries need at least two matching windows."
$report | Format-Table -AutoSize -Wrap
Write-Host 'Scene, settings and competing work can differ. These measurements alone cannot establish a performance effect.'
