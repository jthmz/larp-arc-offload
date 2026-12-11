#requires -Version 5.1
<#
.SYNOPSIS
Summarizes visible frame intervals in completed PresentMon CSV captures.
.DESCRIPTION
Accepts the MsBetweenDisplayChange column from PresentMon 2.6.1. Each input file,
process and swap chain is independent. With -ByMode, an interval belongs to the
presentation mode of its ending row and may have started in a different mode.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory,Position=0)][string[]]$Path,
    [string]$Application = 'larp.exe',
    [ValidateRange(1,60000)][int]$HitchThresholdMs = 100,
    [switch]$ByMode
)
$ErrorActionPreference = 'Stop'
$culture = [Globalization.CultureInfo]::InvariantCulture
function New-Bucket {
    @{ Rows=0; Intervals=[Collections.Generic.List[double]]::new() }
}
function Get-CadenceRow($File,$ProcessId,$Chain,$Scope,$Mode,$Bucket) {
    $values = $Bucket.Intervals.ToArray()
    [Array]::Sort($values)
    $summary = [ordered]@{
        Capture=$File; ProcessId=$ProcessId; SwapChain=$Chain; Scope=$Scope; PresentMode=$Mode
        PresentRows=$Bucket.Rows; VisibleIntervals=$values.Length; CoverageSeconds=0
        VisibleChangesPerSecond=$null; DisplayP99Ms=$null; WorstDisplayGapMs=$null
        HitchThresholdMs=$HitchThresholdMs; LongDisplayGaps=$null
    }
    if ($values.Length) {
        $sum = 0.0
        $hitches = 0
        foreach ($value in $values) { $sum += $value; if ($value -ge $HitchThresholdMs) { $hitches++ } }
        $summary.CoverageSeconds = [math]::Round($sum / 1000,3)
        $summary.VisibleChangesPerSecond = [math]::Round(1000 * $values.Length / $sum,2)
        $summary.DisplayP99Ms = [math]::Round($values[[int][math]::Ceiling(0.99 * $values.Length) - 1],2)
        $summary.WorstDisplayGapMs = [math]::Round($values[-1],2)
        $summary.LongDisplayGaps = $hitches
    }
    [pscustomobject]$summary
}
foreach ($inputPath in $Path) {
    $file = (Get-Item -LiteralPath $inputPath).FullName
    $chains = [ordered]@{}
    $checked = $false
    Import-Csv -LiteralPath $file | ForEach-Object {
        $row = $_
        if (!$checked) {
            foreach ($field in 'Application','ProcessID','SwapChainAddress','PresentMode','MsBetweenDisplayChange') {
                if ($null -eq $row.PSObject.Properties[$field]) { throw "Missing PresentMon column '$field' in $file." }
            }
            $checked = $true
        }
        if ([IO.Path]::GetFileName($row.Application) -ieq $Application) {
            $key = "$($row.ProcessID)/$($row.SwapChainAddress)"
            if (!$chains.Contains($key)) {
                $chains[$key] = @{ProcessId=$row.ProcessID; Address=$row.SwapChainAddress; Total=New-Bucket; Modes=[ordered]@{}; SeenDisplay=$false}
            }
            $chain = $chains[$key]
            $mode = $row.PresentMode
            if (!$mode) { $mode = 'Unknown' }
            if (!$chain.Modes.Contains($mode)) { $chain.Modes[$mode] = New-Bucket }
            $chain.Total.Rows++
            $chain.Modes[$mode].Rows++
            $cell = $row.MsBetweenDisplayChange
            $dropColumn = $row.PSObject.Properties['Dropped']
            $dropped = if ($dropColumn) { $dropColumn.Value }
            if ($dropped -ne '1' -and $cell -and $cell -ne 'NA') {
                $ms = [double]::Parse($cell,[Globalization.NumberStyles]::Float,$culture)
                if ([double]::IsNaN($ms) -or [double]::IsInfinity($ms) -or $ms -lt 0) { throw "Invalid display interval in $file." }
                if ($ms -gt 0) {
                    # The first visible interval can begin before capture started.
                    if ($chain.SeenDisplay) {
                        $chain.Total.Intervals.Add($ms)
                        $chain.Modes[$mode].Intervals.Add($ms)
                    }
                    $chain.SeenDisplay = $true
                }
            }
            # Some first displayed rows have no preceding interval. Optional columns can establish the boundary.
            if (!$chain.SeenDisplay -and $dropped -ne '1') {
                if ($dropped -eq '0') { $chain.SeenDisplay = $true }
                foreach ($field in 'MsUntilDisplayed','DisplayedTime') {
                    $column = $row.PSObject.Properties[$field]
                    $value = 0.0
                    if ($column -and [double]::TryParse($column.Value,[Globalization.NumberStyles]::Float,$culture,[ref]$value) -and
                        $value -gt 0 -and ![double]::IsInfinity($value)) { $chain.SeenDisplay = $true; break }
                }
            }
        }
    }
    if (!$chains.Count) { throw "No data rows for '$Application' in $file." }
    foreach ($chain in $chains.Values) {
        Get-CadenceRow $file $chain.ProcessId $chain.Address 'Chain' ($chain.Modes.Keys -join ', ') $chain.Total
        if ($ByMode) {
            foreach ($mode in $chain.Modes.Keys) {
                Get-CadenceRow $file $chain.ProcessId $chain.Address 'Mode' $mode $chain.Modes[$mode]
            }
        }
    }
}
