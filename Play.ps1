[CmdletBinding()]
param(
    [string]$LarpRoot, [switch]$SeriesS, [switch]$Intro, [switch]$MoreTextures,
    [switch]$PackedTextures, [switch]$Dashboard, [switch]$SingleGpu,
    [ValidateSet('720p','1080p','1440p','2160p')][string]$Resolution,
    [ValidateSet('windowed','borderless')][string]$DisplayMode,
    [ValidateSet('off','mini','medium')][string]$FpsPanel
)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'ArcPackage.ps1')
$root = Get-ArcRoot $LarpRoot
& (Join-Path $PSScriptRoot 'Install.ps1') -LarpRoot $root
$launcher = Get-ArcChild $root "$ArcBinName\launch.ps1"
$options = @()
if ($SeriesS) { $options += '-SeriesS' }
if ($Intro) { $options += '-Intro' }
if ($MoreTextures) { $options += '-MoreTextures' }
if ($PackedTextures) { $options += '-PackedTextures' }
if ($Dashboard) { $options += '-Dashboard' }
if ($SingleGpu) { $options += '-SingleGpu' }
if ($Resolution) { $options += '-Resolution', $Resolution }
if ($DisplayMode) { $options += '-DisplayMode', $DisplayMode }
if ($FpsPanel) { $options += '-FpsPanel', $FpsPanel }
& "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -ExecutionPolicy Bypass -File $launcher @options
exit $LASTEXITCODE
