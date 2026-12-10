# Run from an extracted release, or pass -PackageRoot for a built package with its payload.
# Example: .\tests\Test-Installer.ps1 -FixtureRoot 'D:\Games\Larp'
# Only bin\larp.exe and bin\launch.ps1 are read from the selected upstream fixture.
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [string]$FixtureRoot,
    [string]$PackageRoot = (Split-Path -Parent $PSScriptRoot)
)

$ErrorActionPreference = 'Stop'
$package = (Resolve-Path -LiteralPath $PackageRoot).ProviderPath
$upstream = (Resolve-Path -LiteralPath $FixtureRoot).ProviderPath
$powershell = Join-Path $env:WINDIR 'System32\WindowsPowerShell\v1.0\powershell.exe'

function Assert-That([bool]$Condition, [string]$Message) {
    if (-not $Condition) { throw $Message }
}

function Invoke-Package([string]$Script, [string]$TestRoot, [bool]$ExpectSuccess, [string]$From = $package) {
    $scriptPath = Join-Path $From $Script
    # Windows PowerShell represents native stderr as error records, including expected refusals.
    $previous = $ErrorActionPreference
    try {
        $ErrorActionPreference = 'Continue'
        $text = & $powershell -NoLogo -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $scriptPath -LarpRoot $TestRoot 2>&1 | Out-String
        $code = $LASTEXITCODE
    } finally { $ErrorActionPreference = $previous }
    if (($code -eq 0) -ne $ExpectSuccess) {
        throw "$Script returned $code. $text"
    }
}

function Get-Hash([string]$Path) {
    (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash
}

function Assert-RuntimeAssets([string]$Bin) {
    foreach ($item in $runtimeAssets.GetEnumerator()) {
        $path = Join-Path $Bin $item.Key
        Assert-That ([IO.File]::Exists($path)) "Missing runtime asset $path."
        Assert-That ([Convert]::ToBase64String([IO.File]::ReadAllBytes($path)) -eq $item.Value) "Changed runtime asset $path."
    }
}

function Assert-LaunchModes {
    # Exercise the generated script through its process handoff without starting a game.
    $probe = Join-Path $scratch 'Launch [probe]'
    $probeBin = Join-Path $probe 'bin-arc'
    [void][IO.Directory]::CreateDirectory($probeBin)
    $probeLauncher = Join-Path $probeBin 'launch.ps1'
    [IO.File]::Copy((Join-Path $sideBin 'launch.ps1'), $probeLauncher)
    [IO.File]::WriteAllText((Join-Path $probe 'game-dir.txt'), $probe)
    [IO.File]::WriteAllText((Join-Path $probe 'game_scarlett_master.exe'), '')
    $harness = Join-Path $scratch 'process-handoff.ps1'
    [IO.File]::WriteAllText($harness, @'
param([string]$Launcher, [switch]$SeriesS)
$ErrorActionPreference = 'Stop'
$env:LARP_LOG = 'error'
$env:RUST_LOG = 'warn'
function Start-Process {
    param($FilePath, $ArgumentList, [switch]$NoNewWindow, [switch]$PassThru, $RedirectStandardOutput, $RedirectStandardError)
    $captured = @{ arguments = $ArgumentList; logging = $env:LARP_LOG; arc = $env:LARP_ARC_DETILE; executable = $FilePath }
    [IO.File]::WriteAllText($RedirectStandardOutput, ($captured | ConvertTo-Json -Compress))
    [IO.File]::WriteAllText($RedirectStandardError, '')
    $finished = [pscustomobject]@{ Handle = 0; ExitCode = 0 }
    $finished | Add-Member -MemberType ScriptMethod -Name WaitForExit -Value {}
    return $finished
}
& $Launcher -SeriesS:$SeriesS
'@)
    foreach ($console in 'series-x','series-s') {
        $switches = @()
        if ($console -eq 'series-s') { $switches += '-SeriesS' }
        $diagnostics = & $powershell -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $harness $probeLauncher @switches 2>&1 | Out-String
        Assert-That ($LASTEXITCODE -eq 0) "Launcher probe failed for $console. $diagnostics"
        $captured = [IO.File]::ReadAllText((Join-Path $probe 'logs\arc-play.log')) | ConvertFrom-Json
        $arguments = @($captured.arguments)
        $index = [array]::IndexOf($arguments, '--console')
        Assert-That ($index -ge 0 -and $index -lt $arguments.Count - 1 -and $arguments[$index + 1] -eq $console) "Missing explicit --console $console."
        Assert-That (@($arguments | Where-Object { $_ -eq '--console' }).Count -eq 1) 'Launcher passed multiple console selectors.'
        Assert-That ($captured.logging -eq 'info' -and $captured.arc -eq '1') "Unexpected logging or Arc configuration for $console."
        Assert-That ($captured.executable -eq (Join-Path $probeBin 'larp.exe')) 'Launcher selected a different executable.'
    }
}

function Assert-Stock {
    foreach ($item in $expected.GetEnumerator()) {
        Assert-That ((Get-Hash (Join-Path $stockBin $item.Key)) -eq $item.Value) "Upstream $($item.Key) was modified."
    }
    Assert-That (([IO.File]::ReadAllText($settings)) -eq $markerText) 'The existing settings were modified.'
    Assert-That (([IO.File]::ReadAllText($stockIni)) -eq $markerText) 'The original runtime configuration was modified.'
    Assert-RuntimeAssets $stockBin
}

$expected = @{
    'larp.exe'    = '486050EC3B81A4688138F298DB549116249FFE67E558EEB55B51638903C4115C'
    'launch.ps1'  = 'C872E9D2D4F1FA6C5E4B82ABDDC3EE48DF928258699A9C418159EC27A8093349'
}
foreach ($script in 'Install.ps1', 'Uninstall.ps1') {
    Assert-That (Test-Path -LiteralPath (Join-Path $package $script) -PathType Leaf) "Missing package script $script."
}
foreach ($item in $expected.GetEnumerator()) {
    $file = Join-Path (Join-Path $upstream 'bin') $item.Key
    Assert-That ((Get-Hash $file) -eq $item.Value) "Fixture $($item.Key) does not match the supported upstream release."
}

$tempParent = [IO.Path]::GetFullPath([IO.Path]::GetTempPath())
$testId = [guid]::NewGuid().ToString('N')
$scratch = Join-Path $tempParent "larp-installer-test-$testId"
$owner = Join-Path $scratch '.test-owner'
$root = Join-Path $scratch 'Larp [installer test]'
$stockBin = Join-Path $root 'bin'
$sideBin = Join-Path $root 'bin-arc'
$sideExe = Join-Path $sideBin 'larp.exe'
$stockIni = Join-Path $stockBin 'fixture.ini'
$sideIni = Join-Path $sideBin 'fixture.ini'
$launcher = Join-Path $root 'series-x-arc.cmd'
$settings = Join-Path $root 'options.ini'
$markerText = 'Leave these settings in place.'
$runtimeAssets = @{
    'D3D12\D3D12Core.dll' = 'TVqAAAECA/8='
    'shader-replace\nested\test.bin' = 'AP8C9QfuCQ=='
}

[IO.Directory]::CreateDirectory($scratch) | Out-Null
[IO.File]::WriteAllText($owner, $testId)
try {
    [IO.Directory]::CreateDirectory($stockBin) | Out-Null
    [IO.File]::WriteAllText($settings, $markerText)
    [IO.File]::WriteAllText($stockIni, $markerText)
    foreach ($item in $runtimeAssets.GetEnumerator()) {
        $path = Join-Path $stockBin $item.Key
        [IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($path)) | Out-Null
        [IO.File]::WriteAllBytes($path, [Convert]::FromBase64String($item.Value))
    }
    foreach ($name in $expected.Keys) {
        [IO.File]::Copy((Join-Path (Join-Path $upstream 'bin') $name), (Join-Path $stockBin $name))
    }

    $tamperedPackage = Join-Path $scratch 'invalid package'
    $tamperedPayload = Join-Path $tamperedPackage 'payload'
    [IO.Directory]::CreateDirectory($tamperedPayload) | Out-Null
    foreach ($script in 'ArcPackage.ps1', 'Install.ps1') {
        [IO.File]::Copy((Join-Path $package $script), (Join-Path $tamperedPackage $script))
    }
    [IO.File]::WriteAllText((Join-Path $tamperedPayload 'larp.exe'), 'mismatched test payload')
    [IO.File]::Copy((Join-Path $package 'payload\larp.exe.sha256'), (Join-Path $tamperedPayload 'larp.exe.sha256'))
    Invoke-Package 'Install.ps1' $root $false $tamperedPackage
    Assert-That (-not (Test-Path -LiteralPath $sideBin)) 'The installer staged a damaged payload.'

    # A launcher owned by someone else must survive an installation attempt.
    [IO.File]::WriteAllText($launcher, 'preexisting')
    Invoke-Package 'Install.ps1' $root $false
    Assert-That (([IO.File]::ReadAllText($launcher)) -eq 'preexisting') 'An existing launcher was overwritten.'
    Assert-That (-not (Test-Path -LiteralPath $sideBin)) 'The refused install left a side-by-side runtime.'
    [IO.File]::Delete($launcher)

    $stockLauncher = Join-Path $stockBin 'launch.ps1'
    [IO.File]::AppendAllText($stockLauncher, "# fixture change")
    Invoke-Package 'Install.ps1' $root $false
    Assert-That (-not (Test-Path -LiteralPath $sideBin)) 'Unsupported upstream launcher was accepted.'
    [IO.File]::Copy((Join-Path (Join-Path $upstream 'bin') 'launch.ps1'), $stockLauncher, $true)

    Invoke-Package 'Install.ps1' $root $true
    Assert-Stock
    Assert-RuntimeAssets $sideBin
    Assert-LaunchModes
    Assert-That (Test-Path -LiteralPath $launcher -PathType Leaf) 'The Arc shortcut was not installed.'
    Assert-That (Test-Path -LiteralPath (Join-Path $sideBin '.larp-arc-install.json') -PathType Leaf) 'Missing installation manifest.'
    $installedHash = Get-Hash $sideExe
    $launcherHash = Get-Hash $launcher
    Invoke-Package 'Install.ps1' $root $true
    Assert-That ((Get-Hash $sideExe) -eq $installedHash) 'The identical rerun changed the installed binary.'
    Assert-RuntimeAssets $sideBin
    [IO.File]::Delete($launcher)
    Invoke-Package 'Install.ps1' $root $true
    Assert-That ((Get-Hash $launcher) -eq $launcherHash) 'Installation did not recover the missing launcher.'
    Assert-Stock

    Invoke-Package 'Uninstall.ps1' $root $true
    Assert-That (-not (Test-Path -LiteralPath $sideBin)) 'Clean uninstall left the side-by-side folder.'
    Assert-That (-not (Test-Path -LiteralPath $launcher)) 'Clean uninstall left the Arc shortcut.'
    Invoke-Package 'Uninstall.ps1' $root $true
    Assert-Stock

    # Uninstall must leave both edited installed files and new user files alone.
    Invoke-Package 'Install.ps1' $root $true
    $extra = Join-Path $sideBin 'shader-replace\nested\user-notes.txt'
    [IO.File]::WriteAllText($extra, $markerText)
    [IO.File]::WriteAllText($sideIni, 'edited user option')
    Invoke-Package 'Install.ps1' $root $true
    Assert-That (([IO.File]::ReadAllText($sideIni)) -eq 'edited user option') 'Reinstall reset an edited runtime configuration.'
    [IO.File]::AppendAllText($sideExe, 'fixture modification')
    $modifiedHash = Get-Hash $sideExe
    Invoke-Package 'Install.ps1' $root $false
    Assert-That ((Get-Hash $sideExe) -eq $modifiedHash) 'A modified binary was overwritten by reinstall.'
    Invoke-Package 'Uninstall.ps1' $root $true
    Assert-That ((Get-Hash $sideExe) -eq $modifiedHash) 'Uninstall overwrote or removed the modified file.'
    Assert-That (([IO.File]::ReadAllText($extra)) -eq $markerText) 'Uninstall removed a new user file.'
    Assert-That (([IO.File]::ReadAllText($sideIni)) -eq 'edited user option') 'Uninstall removed an edited runtime configuration.'
    foreach ($relative in $runtimeAssets.Keys) {
        Assert-That (-not [IO.File]::Exists((Join-Path $sideBin $relative))) "Uninstall left the installed runtime asset $relative."
    }
    Assert-Stock
    'Passed Series X/S launcher handoff and logging, payload, nested runtime copy/removal, conflict, version, repeat-install, repeat-uninstall, and preservation checks.'
}
finally {
    # Only the private fixture created above can be removed here.
    $actual = [IO.Path]::GetFullPath($scratch)
    $expectedScratch = [IO.Path]::GetFullPath((Join-Path $tempParent "larp-installer-test-$testId"))
    if ($actual -eq $expectedScratch -and (Test-Path -LiteralPath $owner -PathType Leaf) -and
        ([IO.File]::ReadAllText($owner)) -eq $testId) {
        Remove-Item -LiteralPath $actual -Recurse -Force
    }
}
