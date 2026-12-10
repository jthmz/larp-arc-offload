#requires -Version 5.1
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$Baseline,
    [Parameter(Mandatory)][string]$Candidate,
    [ValidateRange(0,2147483647)][int]$MinDraws = 4500,
    [ValidateRange(0,2147483647)][int]$MaxDraws = 7999
)

$ErrorActionPreference = 'Stop'
if ($MinDraws -gt $MaxDraws) { throw 'MinDraws must be less than or equal to MaxDraws.' }
$numericCulture = [Globalization.CultureInfo]::InvariantCulture
$timestamp = '^\s*(?<stamp>\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d(?:\.\d+)?Z)\b'
$interval = 'times between presents over \d+ frames:.*?\b99th\s+([\d.]+),\s+longest\s+([\d.]+)'
$performance = '(?<fps>[\d.]+) fps,.*?(?<draws>\d+) draws/frame;'

function Get-Median([double[]]$Values) {
    $sorted = @($Values | Sort-Object)
    $mid = [int][Math]::Floor($sorted.Count / 2)
    if ($sorted.Count % 2) { return $sorted[$mid] }
    return ($sorted[$mid - 1] + $sorted[$mid]) / 2
}

function Read-Run([string]$Name) {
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
                    $lastInterval = @{
                        At = [DateTimeOffset]::Parse($stamp, $numericCulture)
                        P99 = [double]::Parse($Matches[1], $numericCulture)
                        Longest = [double]::Parse($Matches[2], $numericCulture)
                    }
                } elseif ($line -match $performance) {
                    $draws = [int]$Matches.draws
                    if ($draws -ge $MinDraws -and $draws -le $MaxDraws) {
                        $fps = [double]::Parse($Matches.fps,$numericCulture)
                        $busy = $null
                        if ($line -match 'the card about (\d+)% busy') { $busy = [double]$Matches[1] }
                        $p99 = $null; $longest = $null
                        if ($lastInterval) {
                            $gap = ([DateTimeOffset]::Parse($stamp, $numericCulture) - $lastInterval.At).TotalSeconds
                            if ($gap -ge 0 -and $gap -lt 5) { $p99 = $lastInterval.P99; $longest = $lastInterval.Longest }
                        }
                        # The launcher copies .err into the main log on exit.
                        if (!$windows.ContainsKey($stamp) -or ($null -eq $windows[$stamp].P99 -and $null -ne $p99)) {
                            $windows[$stamp] = [PSCustomObject]@{
                                Fps=$fps; Busy=$busy
                                P99=$p99; Longest=$longest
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
    }
    if (!$run['Observed render size(s)']) { $run['Observed render size(s)'] = 'Unavailable' }
    $paired = @($rows | Where-Object { $null -ne $_.P99 })
    $run['Windows with interval data'] = $paired.Count
    $busyRows = @($rows | Where-Object { $null -ne $_.Busy })
    $run['Windows with card busy data'] = $busyRows.Count
    if ($rows.Count -ge 2) { $run['Median app FPS'] = Get-Median $rows.Fps }
    if ($busyRows.Count -ge 2) { $run['Median card busy (%)'] = Get-Median $busyRows.Busy }
    if ($paired.Count -ge 2) {
        $run['Median of window p99 intervals (ms)'] = Get-Median $paired.P99
        $run['Worst single interval (ms)'] = ($paired | Measure-Object Longest -Maximum).Maximum
    }
    return $run
}

$before = Read-Run $Baseline
$after = Read-Run $Candidate
Write-Host "Approximately five-second windows with $MinDraws to $MaxDraws draws per frame. Each summary needs at least two matching windows."
$before.Keys | ForEach-Object { [PSCustomObject]@{ Metric=$_; Baseline=$before[$_]; Candidate=$after[$_] } } |
    Format-Table -AutoSize -Wrap
Write-Host 'Scene, settings and competing work can differ. These measurements alone cannot establish a performance effect.'
