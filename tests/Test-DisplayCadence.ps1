#requires -Version 5.1
$ErrorActionPreference = 'Stop'
$scriptPath = Join-Path (Split-Path $PSScriptRoot -Parent) 'Measure-DisplayCadence.ps1'
$file = [IO.Path]::GetTempFileName()
try {
    [IO.File]::WriteAllLines($file,[string[]]@(
        'Application,ProcessID,SwapChainAddress,PresentMode,MsBetweenDisplayChange'
        'larp.exe,1,0x42,Independent,500'
        'larp.exe,1,0x42,Independent,20'
        'second.exe,7,0x42,Independent,2000'
        'larp.exe,1,0x42,Composed,100'
        'larp.exe,2,0x42,Independent,1000'
        'larp.exe,1,0x42,Composed,NA'
        'larp.exe,1,0x99,Independent,NA'
        'larp.exe,2,0x42,Independent,10'
        'larp.exe,1,0x42,Independent,20'
    ))
    $rows = @(& $scriptPath $file -ByMode)
    $totals = @($rows | Where-Object Scope -eq 'Chain')
    if ($totals.Count -ne 3) { throw 'Process and swap-chain identities were combined.' }
    $one = $totals | Where-Object { $_.ProcessId -eq 1 -and $_.SwapChain -eq '0x42' }
    if ($one.PresentRows -ne 5 -or $one.VisibleIntervals -ne 3 -or $one.VisibleChangesPerSecond -ne 21.43 -or
        $one.LongDisplayGaps -ne 1 -or $one.DisplayP99Ms -ne 100 -or $one.WorstDisplayGapMs -ne 100) { throw 'Incorrect display pacing or capture boundary.' }
    $mode = $rows | Where-Object { $_.Scope -eq 'Mode' -and $_.PresentMode -eq 'Composed' }
    if ($mode.LongDisplayGaps -ne 1 -or $mode.VisibleIntervals -ne 1 -or $mode.PresentRows -ne 2) { throw 'Ending presentation mode or absent display rows were counted incorrectly.' }
    if ($null -ne ($totals | Where-Object SwapChain -eq '0x99').LongDisplayGaps) { throw 'No visible intervals should give unknown hitch count.' }
    $repeated = @(& $scriptPath -Path $file,$file | Where-Object { $_.ProcessId -eq 1 -and $_.SwapChain -eq '0x42' })
    if ($repeated.Count -ne 2 -or $repeated[1].VisibleIntervals -ne 3) { throw 'Capture boundaries leaked across files.' }
    $higher = & $scriptPath $file -HitchThresholdMs 101 | Where-Object { $_.ProcessId -eq 1 -and $_.SwapChain -eq '0x42' }
    if ($higher.LongDisplayGaps -ne 0) { throw 'A measured zero must survive a threshold change.' }
    [IO.File]::WriteAllLines($file,[string[]]@(
        'Application,ProcessID,SwapChainAddress,PresentMode,MsBetweenDisplayChange,MsUntilDisplayed,Dropped'
        'larp.exe,1,0x42,Independent,NA,2,'
        'larp.exe,1,0x42,Independent,NA,NA,1'
        'larp.exe,1,0x42,Independent,100,2,0'
        'larp.exe,1,0x99,Independent,0,NA,0'
        'larp.exe,1,0x99,Independent,20,NA,0'
    ))
    $anchored = @(& $scriptPath $file)
    if ($anchored[0].LongDisplayGaps -ne 1 -or $anchored[0].VisibleIntervals -ne 1 -or $anchored[1].VisibleIntervals -ne 1) { throw 'The first confirmed display must anchor the next complete interval.' }
    [IO.File]::WriteAllLines($file,[string[]]@('Application,ProcessID,SwapChainAddress,PresentMode,DisplayedTime','larp.exe,1,0x42,Independent,50'))
    $rejected = $false
    try { $null = & $scriptPath $file } catch { $rejected = $_.Exception.Message -like '*MsBetweenDisplayChange*' }
    if (!$rejected) { throw 'A different metric should not silently stand in for display intervals.' }
    'Passed capture boundary, pacing, mode attribution, process and chain separation, and missing data.'
} finally { [IO.File]::Delete($file) }
