#requires -Version 5.1
# Check the GPU roles and a real texture transfer in a single Joe Dash game log.
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$LogPath,
    [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$RenderGpu,
    [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$TextureGpu
)
$ErrorActionPreference = 'Stop'
if (!$RenderGpu.Trim() -or !$TextureGpu.Trim() -or $RenderGpu.Trim() -eq $TextureGpu.Trim()) {
    throw 'Enter two different GPU model names as shown in the game log.'
}
$path = (Get-Item -LiteralPath $LogPath).FullName
$file = [IO.File]::Open($path,'Open','Read',([IO.FileShare]::ReadWrite -bor [IO.FileShare]::Delete))
$reader = [IO.StreamReader]::new($file)
$renderer = $null
$worker = $null
$workerId = $null
$transferred = $false
$fellBack = $false
try {
    while ($null -ne ($line = $reader.ReadLine())) {
        if ($line -match 'host device: selected high-performance adapter\s+adapter=(.+?)\s+vendor=') {
            $renderer = $Matches[1]
            $worker = $workerId = $null
            $transferred = $fellBack = $false
        } elseif ($renderer -and $line -match 'detiling: secondary GPU self-check passed\s+adapter=(.+?)\s+luid_high=(-?\d+)\s+luid_low=(\d+)') {
            $worker = $Matches[1]
            $workerId = $Matches[2] + '/' + $Matches[3]
            $transferred = $fellBack = $false
        } elseif ($worker -and $line -match 'detiling: secondary GPU readback completed\s+adapter=(.+?)\s+luid_high=(-?\d+)\s+luid_low=(\d+)\b.*?\boutput_bytes=([1-9]\d*)\b') {
            if ($Matches[1] -eq $worker -and ($Matches[2] + '/' + $Matches[3]) -eq $workerId) { $transferred = $true }
        } elseif ($renderer -and $line -match 'detiling: (?:no verified secondary GPU available|secondary GPU transfer failed), using CPU') {
            $fellBack = $true
            $transferred = $false
        }
    }
} finally { $reader.Dispose() }
$result = if (!$renderer) { 'Renderer unconfirmed' }
    elseif ($renderer -ne $RenderGpu.Trim()) { 'Different render GPU' }
    elseif ($fellBack) { 'Fell back to CPU' }
    elseif (!$worker) { 'No verified secondary GPU in log' }
    elseif ($worker -ne $TextureGpu.Trim()) { 'Different texture GPU' }
    elseif (!$transferred) { 'Waiting for a completed texture transfer' }
    else { 'Verified' }
[pscustomobject]@{ Result=$result; RenderGpu=$renderer; TextureGpu=$worker; CompletedTransfer=$transferred }
