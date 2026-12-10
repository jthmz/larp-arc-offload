[CmdletBinding()]
param([string]$LarpRoot, [switch]$SeriesS, [switch]$Intro)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'ArcPackage.ps1')
$root = Get-ArcRoot $LarpRoot
& (Join-Path $PSScriptRoot 'Install.ps1') -LarpRoot $root
$launcher = Get-ArcChild $root 'bin-arc\launch.ps1'
$options = @()
if ($SeriesS) { $options += '-SeriesS' }
if ($Intro) { $options += '-Intro' }
& "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -ExecutionPolicy Bypass -File $launcher @options
exit $LASTEXITCODE
