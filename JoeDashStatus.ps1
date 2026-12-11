#requires -Version 5.1
function Get-JoeDashPlayStatus([string]$Executable,[datetime]$StageStartUtc) {
    $running = 'Larp is running'
    $matchesFound = 0
    foreach ($process in @(Get-Process -Name larp -ErrorAction SilentlyContinue)) {
        try {
            if (![string]::Equals($process.Path,$Executable,[StringComparison]::OrdinalIgnoreCase)) { continue }
            $birth = $process.StartTime.ToUniversalTime()
            if ($birth -lt $StageStartUtc) { continue }
            $matchesFound++
            $gameId = $process.Id
            $birthFileTime = $birth.ToFileTimeUtc()
        } catch { continue } finally { $process.Dispose() }
    }
    if ($matchesFound -eq 0) { return 'Starting Larp...' }
    if ($matchesFound -ne 1) { return $running }

    # The external unlocker writes this file beside the game executable. Its
    # processBirth is a Windows FILETIME, which also distinguishes reused PIDs.
    $file = [IO.Path]::Combine([IO.Path]::GetDirectoryName($Executable),'RTXMFG-Universal.status.json')
    try {
        if (![IO.File]::Exists($file)) { return $running }
        $share = [IO.FileShare]::ReadWrite -bor [IO.FileShare]::Delete
        $stream = [IO.File]::Open($file,[IO.FileMode]::Open,[IO.FileAccess]::Read,$share)
        try {
            if ($stream.Length -le 0 -or $stream.Length -gt 131072) { return $running }
            $length = [int]$stream.Length
            $reader = [IO.BinaryReader]::new($stream)
            try { $bytes = $reader.ReadBytes($length) } finally { $reader.Dispose() }
            if ($bytes.Length -ne $length) { return $running }
        } finally { $stream.Dispose() }
        $json = [Text.Encoding]::UTF8.GetString($bytes).TrimStart([char]0xFEFF) | ConvertFrom-Json -ErrorAction Stop
        if ($json.pid -ne $gameId -or [long]$json.processBirth -ne $birthFileTime -or
            $json.route -ne 'external' -or $json.bridgeReady -isnot [bool] -or !$json.bridgeReady -or
            $json.appliedFrameGenerationOn -isnot [bool]) { return $running }
        $age = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds() - [long]$json.heartbeat
        if ($age -lt -1 -or $age -gt 90) { return $running }

        $mode = switch ($json.mode) { 'fixed' {'Fixed'} 'follow' {'Follow game'} 'dynamic' {'Dynamic'} default {return $running} }
        if ([string]$json.actualFramesPresented -notmatch '^\d{1,2}$') { return $running }
        $outputCount = [int]$json.actualFramesPresented
        if ($json.appliedFrameGenerationOn) {
            if ([string]$json.appliedMultiplier -notmatch '^[1-9]\d?$') { return $running }
            $state = "MFG applied $($json.appliedMultiplier)x ($mode)."
        } else { $state = "MFG is off ($mode)." }
        $unit = if ($outputCount -eq 1) { 'frame' } else { 'frames' }
        return "$running. $state Last reported output was $outputCount $unit. Backspace opens the MFG menu."
    } catch { return $running }
}
