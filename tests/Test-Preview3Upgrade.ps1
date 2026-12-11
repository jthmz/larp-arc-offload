#requires -Version 5.1
# Use extracted packages and the official stock runtime folder. Only two stock files are copied.
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$PreviousPackage,
    [Parameter(Mandatory)][string]$CandidatePackage,
    [Parameter(Mandatory)][string]$FixtureRoot,
    [Parameter(Mandatory)][ValidateSet('NVIDIA','AMD')][string]$Edition
)
$ErrorActionPreference='Stop'
$payload=if ($Edition -eq 'AMD') {'payload/amd/larp.exe'} else {'payload/larp.exe'}
$known=if ($Edition -eq 'AMD') {'4E75D17FD2D55E0E85117CAE69E4C645AA8FC13E2C78D44DEAABF3CB73AC22EB'}
    else {'DBB3D78512153D1F4E337295AC98DC9083DB7CDF533F62CC4AC8C61760B83ABA'}
foreach ($package in $PreviousPackage,$CandidatePackage) {
    if ((Get-FileHash -LiteralPath (Join-Path $package $payload)).Hash -ne $known) {throw "Expected the preview.3 $Edition binary"}
}
$tempRoot=[IO.Path]::GetFullPath([IO.Path]::GetTempPath()).TrimEnd('\')
$testRoot=[IO.Directory]::CreateDirectory((Join-Path $tempRoot ('JoeDashUpgrade-'+[Guid]::NewGuid().ToString('N')))).FullName
function Get-TreeState([string]$Dir) {
    foreach ($file in (Get-ChildItem -LiteralPath $Dir -File -Force -Recurse|Sort-Object FullName)) {
        [pscustomobject]@{name=$file.FullName.Substring($Dir.Length+1);sha256=(Get-FileHash -LiteralPath $file.FullName).Hash;
            written=$file.LastWriteTimeUtc.Ticks}
    }
}
try {
    $bin=[IO.Directory]::CreateDirectory((Join-Path $testRoot 'bin')).FullName
    foreach ($name in 'larp.exe','launch.ps1') {
        Copy-Item -LiteralPath (Join-Path (Join-Path $FixtureRoot 'bin') $name) -Destination $bin
    }
    $save=[IO.Directory]::CreateDirectory((Join-Path $testRoot 'data/fixture/saves')).FullName
    [IO.File]::WriteAllText((Join-Path $save 'slot.dat'),'existing save')
    [IO.File]::WriteAllText((Join-Path $testRoot 'options.ini'),'existing settings')
    & (Join-Path $PreviousPackage 'Install.ps1') -LarpRoot $testRoot
    $side=Join-Path $testRoot 'bin-joe-dash'
    foreach ($file in 'larp.exe','launch.ps1','.larp-joe-dash-install.json') {
        if (![IO.File]::Exists((Join-Path $side $file))) {throw "Previous install lacks $file"}
    }
    if (![IO.File]::Exists((Join-Path $testRoot 'series-x-joe-dash.cmd'))) {throw 'Previous install lacks its entry point'}
    if ((Get-FileHash -LiteralPath (Join-Path $side 'larp.exe')).Hash -ne $known) {throw 'Wrong render edition installed'}
    $before=@(Get-TreeState $testRoot)
    & (Join-Path $CandidatePackage 'Install.ps1') -LarpRoot $testRoot
    $after=@(Get-TreeState $testRoot)
    if ($before.Count -ne $after.Count -or (Compare-Object $before $after -Property name,sha256,written)) {
        throw 'Upgrade changed an installed file, its timestamp, or the saved fixture data'
    }
    "Verified direct $Edition preview.3 upgrade with the existing integration, settings, and save."
} finally {
    if ([IO.Path]::GetDirectoryName([IO.Path]::GetFullPath($testRoot)) -eq $tempRoot -and
        [IO.Path]::GetFileName($testRoot) -match '^JoeDashUpgrade-[a-f0-9]{32}$') {
        Remove-Item -LiteralPath $testRoot -Recurse -Force
    }
}
