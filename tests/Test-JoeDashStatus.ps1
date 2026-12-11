#requires -Version 5.1
$ErrorActionPreference = 'Stop'
. (Join-Path (Split-Path $PSScriptRoot -Parent) 'JoeDashStatus.ps1')
$tempRoot = [IO.Path]::GetTempPath()
$fixture = [IO.Directory]::CreateDirectory((Join-Path $tempRoot ('JoeDashStatus-' + [Guid]::NewGuid().ToString('N')))).FullName
$bin = [IO.Directory]::CreateDirectory((Join-Path $fixture 'Larp [trial]/bin-joe-dash')).FullName
$exe = Join-Path $bin 'larp.exe'
$file = Join-Path $bin 'RTXMFG-Universal.status.json'
$stage = [DateTime]::UtcNow.AddSeconds(-20)
$start = $stage.AddSeconds(2)
$process = [pscustomobject]@{ Id = 12345; Path = $exe; StartTime = $start }
$process | Add-Member -MemberType ScriptMethod -Name Dispose -Value {}
$processList = @($process)
function Get-Process { param($Name,$ErrorAction); if ($Name -ne 'larp') {throw 'Unexpected lookup'}; $processList }
function New-Status {
    @{pid=12345; processBirth=$start.ToFileTimeUtc(); heartbeat=[DateTimeOffset]::UtcNow.ToUnixTimeSeconds(); route='external'; bridgeReady=$true;
        mode='fixed'; multiplier=2; appliedFrameGenerationOn=$true; appliedMultiplier=3; actualFramesPresented=3}
}
function Check-Status([string]$Expected) {
    $actual = Get-JoeDashPlayStatus $exe $stage
    if ($actual -cne $Expected) {throw "Expected '$Expected', found '$actual'."}
}
function Write-Status($Value) { [IO.File]::WriteAllText($file,($Value | ConvertTo-Json -Compress)) }
try {
    $plain = 'Larp is running'
    Check-Status $plain
    $status = New-Status; Write-Status $status
    Check-Status 'Larp is running. MFG applied 3x (Fixed). Last reported output was 3 frames. Backspace opens the MFG menu.'
    $status.mode = 'follow'; $status.actualFramesPresented = 1; Write-Status $status
    Check-Status 'Larp is running. MFG applied 3x (Follow game). Last reported output was 1 frame. Backspace opens the MFG menu.'
    $status.appliedFrameGenerationOn = $false; $status.actualFramesPresented = 0; Write-Status $status
    Check-Status 'Larp is running. MFG is off (Follow game). Last reported output was 0 frames. Backspace opens the MFG menu.'
    foreach ($entry in @(
        @{pid=12346}, @{processBirth=($start.ToFileTimeUtc()+1)}, @{route='pending'}, @{bridgeReady=$false}, @{bridgeReady='false'},
        @{heartbeat=([DateTimeOffset]::UtcNow.ToUnixTimeSeconds()-120)}, @{heartbeat=([DateTimeOffset]::UtcNow.ToUnixTimeSeconds()+60)},
        @{mode='unknown'}, @{actualFramesPresented=-1}, @{appliedMultiplier=$null}, @{appliedFrameGenerationOn=$null}
    )) {
        $bad = New-Status
        foreach ($key in $entry.Keys) {$bad[$key] = $entry[$key]}
        Write-Status $bad; Check-Status $plain
    }
    [IO.File]::WriteAllText($file,'{"pid":'); Check-Status $plain
    [IO.File]::WriteAllText($file,('x'*131073)); Check-Status $plain
    Write-Status (New-Status)
    $process.Path = Join-Path $fixture 'other-bin/larp.exe'; Check-Status 'Starting Larp...'
    $process.Path = $exe; $process.StartTime = $stage.AddSeconds(-3); Check-Status 'Starting Larp...'
    $process.StartTime = $start; $processList = @($process,$process); Check-Status $plain
    $processList = @(); Check-Status 'Starting Larp...'
    'Verified fixed, Follow game, disabled FG, process identity, root isolation, ambiguous launches, missing/partial status and heartbeat freshness.'
} finally {
    if ([IO.File]::Exists($file)) { [IO.File]::Delete($file) }
    [IO.Directory]::Delete($bin)
    [IO.Directory]::Delete([IO.Path]::GetDirectoryName($bin))
    [IO.Directory]::Delete($fixture)
}
