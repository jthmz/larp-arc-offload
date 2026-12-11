#requires -Version 5.1
$ErrorActionPreference = 'Stop'
$check = Join-Path (Split-Path $PSScriptRoot) 'Test-GpuPair.ps1'
$file = [IO.Path]::GetTempFileName()
$render = 'NVIDIA GeForce RTX 3080'
$texture = 'NVIDIA GeForce RTX 2080'
$hostLine = "host device: selected high-performance adapter adapter=$render vendor=0x10de vram_mb=10240"
$ready = "detiling: secondary GPU self-check passed adapter=$texture luid_high=0 luid_low=2"
$copied = "detiling: secondary GPU readback completed adapter=$texture luid_high=0 luid_low=2 input_bytes=65536 output_bytes=65536 elapsed_ms=0.3"
function Check([string[]]$Lines,[string]$Expected) {
    [IO.File]::WriteAllLines($file,$Lines)
    $report = & $check -LogPath $file -RenderGpu $render -TextureGpu $texture
    if ($report.Result -ne $Expected) { throw "Expected '$Expected', got '$($report.Result)'." }
}
try {
    Check @($hostLine,$ready,$copied) 'Verified'
    Check @($hostLine,$ready) 'Waiting for a completed texture transfer'
    Check @($hostLine,$ready,$copied.Replace('luid_low=2','luid_low=8')) 'Waiting for a completed texture transfer'
    Check @($hostLine,$ready,$copied.Replace('output_bytes=65536','output_bytes=0')) 'Waiting for a completed texture transfer'
    Check @($hostLine,$ready,$copied,'detiling: secondary GPU transfer failed, using CPU adapter=example') 'Fell back to CPU'
    Check @($hostLine,$ready,$copied,$hostLine) 'No verified secondary GPU in log'
    Check @($hostLine,$ready.Replace($texture,'Intel Arc A380')) 'Different texture GPU'
    Check @($hostLine.Replace($render,$texture),$ready.Replace($texture,$render),$copied.Replace($texture,$render)) 'Different render GPU'
    Check @($ready,$copied) 'Renderer unconfirmed'
    'Verified dual-NVIDIA log evidence, swapped adapters, incomplete transfers, CPU fallback and multiple launches.'
} finally { [IO.File]::Delete($file) }
