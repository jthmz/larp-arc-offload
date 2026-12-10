[CmdletBinding()]
param([string]$LarpRoot, [switch]$SeriesS, [switch]$Intro, [switch]$MoreTextures)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'ArcPackage.ps1')
$root = Get-ArcRoot $LarpRoot
& (Join-Path $PSScriptRoot 'Install.ps1') -LarpRoot $root
$launcher = Get-ArcChild $root 'bin-secondary\launch.ps1'
$options = @()
if ($SeriesS) { $options += '-SeriesS' }
if ($Intro) { $options += '-Intro' }
if ($MoreTextures) { $options += '-MoreTextures' }
& "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -ExecutionPolicy Bypass -File $launcher @options
exit $LASTEXITCODE
