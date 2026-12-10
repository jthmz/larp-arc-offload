# Run from an extracted release, or pass -PackageRoot for a built package with its payload.
# Example: .\tests\Test-Installer.ps1 -FixtureRoot 'D:\Games\Larp' -Edition AMD
# Only bin\larp.exe and bin\launch.ps1 are read from the selected upstream fixture.
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [string]$FixtureRoot,
    [string]$PackageRoot = (Split-Path -Parent $PSScriptRoot),
    [ValidateSet('NVIDIA','AMD')][string]$Edition = 'NVIDIA'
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
    $probeBin = Join-Path $probe 'bin-joe-dash'
    [void][IO.Directory]::CreateDirectory($probeBin)
    $probeLauncher = Join-Path $probeBin 'launch.ps1'
    [IO.File]::Copy((Join-Path $sideBin 'launch.ps1'), $probeLauncher)
    [IO.File]::WriteAllText((Join-Path $probe 'game-dir.txt'), $probe)
    [IO.File]::WriteAllText((Join-Path $probe 'game_scarlett_master.exe'), '')
    if ($Edition -eq 'AMD') { [IO.File]::WriteAllText((Join-Path $probe 'options.ini'), 'fsr_fg_version = 3.1') }
    $harness = Join-Path $scratch 'process-handoff.ps1'
    [IO.File]::WriteAllText($harness, @'
param([string]$Launcher, [switch]$SeriesS, [switch]$MoreTextures, [switch]$PackedTextures, [switch]$Dashboard,
      [switch]$SingleGpu, [string]$Resolution, [string]$DisplayMode, [string]$FpsPanel)
$ErrorActionPreference = 'Stop'
$env:LARP_LOG = 'error'
$env:RUST_LOG = 'warn'
$env:LARP_ARC_DETILE = '1'
$env:LARP_SECONDARY_DETILE = '1'
$env:LARP_SECONDARY_MORE_TEXTURES = 'inherited'
$env:LARP_SECONDARY_PACKED_TEXTURES = 'inherited'
$env:LARP_GPU_DASH = 'inherited'
$env:LARP_RESOLUTION = 'inherited'
$env:LARP_DISPLAY_MODE = 'inherited'
$env:LARP_PERF_OVERLAY = 'inherited'
function Start-Process {
    param($FilePath, $ArgumentList, [switch]$NoNewWindow, [switch]$PassThru, $RedirectStandardOutput, $RedirectStandardError)
    $captured = @{ arguments = $ArgumentList; logging = $env:LARP_LOG; secondary = $env:LARP_SECONDARY_DETILE;
        more = $env:LARP_SECONDARY_MORE_TEXTURES; packed = $env:LARP_SECONDARY_PACKED_TEXTURES;
        dashboard = $env:LARP_GPU_DASH; fsr = $env:LARP_FSR_FG_VERSION; executable = $FilePath;
        legacy = $env:LARP_ARC_DETILE; resolution = $env:LARP_RESOLUTION;
        display = $env:LARP_DISPLAY_MODE; fps = $env:LARP_PERF_OVERLAY }
    [IO.File]::WriteAllText($RedirectStandardOutput, ($captured | ConvertTo-Json -Compress))
    [IO.File]::WriteAllText($RedirectStandardError, '')
    $finished = [pscustomobject]@{ Handle = 0; ExitCode = 0 }
    $finished | Add-Member -MemberType ScriptMethod -Name WaitForExit -Value {}
    return $finished
}
$launchArgs = @{}
foreach ($key in $PSBoundParameters.Keys) {
    if ($key -ne 'Launcher') { $launchArgs[$key] = $PSBoundParameters[$key] }
}
& $Launcher @launchArgs
'@)
    foreach ($mode in @(
        @{ console='series-x'; more=$false }, @{ console='series-x'; more=$true },
        @{ console='series-s'; more=$false }, @{ console='series-s'; more=$true },
        @{ console='series-x'; dashboard=$true }, @{ console='series-s'; packed=$true },
        @{ console='series-x'; packed=$true; dashboard=$true; Resolution='720p' },
        @{ console='series-x'; single=$true; Resolution='1080p'; DisplayMode='windowed'; FpsPanel='off' },
        @{ console='series-x'; single=$true; dashboard=$true; Resolution='1440p'; DisplayMode='borderless'; FpsPanel='mini' },
        @{ console='series-s'; single=$true; more=$true; packed=$true; Resolution='2160p'; FpsPanel='medium' }
    )) {
        $console = $mode.console
        $more = $mode.more
        $switches = @()
        if ($console -eq 'series-s') { $switches += '-SeriesS' }
        if ($more) { $switches += '-MoreTextures' }
        if ($mode.packed) { $switches += '-PackedTextures' }
        if ($mode.dashboard) { $switches += '-Dashboard' }
        if ($mode.single) { $switches += '-SingleGpu' }
        foreach ($option in 'Resolution','DisplayMode','FpsPanel') {
            if ($mode[$option]) { $switches += "-$option", $mode[$option] }
        }
        $diagnostics = & $powershell -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $harness $probeLauncher @switches 2>&1 | Out-String
        Assert-That ($LASTEXITCODE -eq 0) "Launcher probe failed for $console. $diagnostics"
        $captured = [IO.File]::ReadAllText((Join-Path $probe 'logs\joe-dash-play.log')) | ConvertFrom-Json
        $arguments = @($captured.arguments)
        $index = [array]::IndexOf($arguments, '--console')
        Assert-That ($index -ge 0 -and $index -lt $arguments.Count - 1 -and $arguments[$index + 1] -eq $console) "Missing explicit --console $console."
        Assert-That (@($arguments | Where-Object { $_ -eq '--console' }).Count -eq 1) 'Launcher passed multiple console selectors.'
        Assert-That ($captured.logging -eq 'info' -and $null -eq $captured.legacy) "Unexpected logging or inherited legacy offload option for $console."
        if ($mode.single) { Assert-That ($null -eq $captured.secondary) 'Single-GPU mode enabled the secondary worker.' }
        else { Assert-That ($captured.secondary -ceq '1') 'Secondary mode did not request the worker.' }
        if (!$mode.single -and ($more -or $mode.packed)) { Assert-That ($captured.more -ceq '1') 'The expanded texture switch did not reach the game.' }
        else { Assert-That ($null -eq $captured.more) 'The default launch inherited expanded texture mode.' }
        Assert-That ($(if ($mode.packed -and !$mode.single) { $captured.packed -ceq '1' } else { $null -eq $captured.packed })) 'Unexpected packed texture mode.'
        Assert-That ($(if ($mode.dashboard) { $captured.dashboard -ceq '1' } else { $null -eq $captured.dashboard })) 'Unexpected dashboard launch state.'
        Assert-That ($captured.resolution -ceq $mode.Resolution -and $captured.display -ceq $mode.DisplayMode -and
                     $captured.fps -ceq $mode.FpsPanel) 'Unexpected session resolution, display mode or FPS panel.'
        if ($Edition -eq 'AMD') { Assert-That ($captured.fsr -eq '3.1') 'The AMD launcher lost its frame generation option.' }
        Assert-That ($captured.executable -eq (Join-Path $probeBin 'larp.exe')) 'Launcher selected a different executable.'
    }
    # Run the packaged double-click front door with a harmless installed launcher.
    $front = Join-Path $scratch 'Play front door'
    [void][IO.Directory]::CreateDirectory($front)
    foreach ($name in 'Play.ps1','Play.cmd','ArcPackage.ps1') { [IO.File]::Copy((Join-Path $package $name), (Join-Path $front $name)) }
    [IO.File]::WriteAllText((Join-Path $front 'Install.ps1'), 'param([string]$LarpRoot)')
    [IO.File]::WriteAllText($probeLauncher, @'
param([switch]$SeriesS, [switch]$Intro, [switch]$MoreTextures, [switch]$PackedTextures, [switch]$Dashboard, [switch]$SingleGpu,
      [string]$Resolution, [string]$DisplayMode, [string]$FpsPanel)
[IO.File]::WriteAllText((Join-Path $PSScriptRoot 'forwarded.txt'), "$SeriesS,$Intro,$MoreTextures,$PackedTextures,$Dashboard,$SingleGpu,$Resolution,$DisplayMode,$FpsPanel")
'@)
    $frontCmd = Join-Path $front 'Play.cmd'
    $forwarded = Join-Path $probeBin 'forwarded.txt'
    & $frontCmd -LarpRoot $probe | Out-Null
    Assert-That ($LASTEXITCODE -eq 0 -and [IO.File]::ReadAllText($forwarded) -eq 'False,False,False,False,False,False,,,') 'Play.cmd changed its default switches.'
    & $frontCmd -LarpRoot $probe -SeriesS -Intro -MoreTextures -PackedTextures -Dashboard -SingleGpu -Resolution 1440p -DisplayMode borderless -FpsPanel mini | Out-Null
    Assert-That ($LASTEXITCODE -eq 0 -and [IO.File]::ReadAllText($forwarded) -eq 'True,True,True,True,True,True,1440p,borderless,mini') 'Play.cmd failed to forward explicit switches.'
    $shortcut = Join-Path $probe 'series-x-joe-dash.cmd'
    [IO.File]::Copy($launcher, $shortcut)
    & $shortcut -SingleGpu -Dashboard | Out-Null
    Assert-That ($LASTEXITCODE -eq 0 -and [IO.File]::ReadAllText($forwarded) -eq 'False,False,False,False,True,True,,,') 'Installed shortcut did not target the Joe Dash executable directory.'
}

function Assert-Stock {
    foreach ($item in $expected.GetEnumerator()) {
        Assert-That ((Get-Hash (Join-Path $stockBin $item.Key)) -eq $item.Value) "Upstream $($item.Key) was modified."
    }
    Assert-That (([IO.File]::ReadAllText($settings)) -eq $markerText) 'The existing settings were modified.'
    Assert-That (([IO.File]::ReadAllText($stockIni)) -eq $markerText) 'The original runtime configuration was modified.'
    Assert-RuntimeAssets $stockBin
    foreach ($file in $legacyFiles) { Assert-That ([IO.File]::ReadAllText($file) -eq $markerText) "The existing Arc build was changed: $file" }
}

$expected = @{
    'larp.exe'    = '486050EC3B81A4688138F298DB549116249FFE67E558EEB55B51638903C4115C'
    'launch.ps1'  = 'C872E9D2D4F1FA6C5E4B82ABDDC3EE48DF928258699A9C418159EC27A8093349'
}
$payloadRelative = 'payload\larp.exe'
if ($Edition -eq 'AMD') {
    $expected = @{
        'larp.exe' = '31DC46A7A7C46732B7B8BCA0A7E2EFE91008FC9C763ECA566B15E85564D41E4B'
        'launch.ps1' = '56B0A72429835D9C599F827AC9A366633CC299478AB5B810A2D97F9AE4CB809F'
    }
    $payloadRelative = 'payload\amd\larp.exe'
}
$payload = Join-Path $package $payloadRelative
$payloadHash = Get-Hash $payload
Assert-That ($payloadHash -eq [IO.File]::ReadAllText("$payload.sha256").Trim()) "The selected $Edition payload does not match its digest."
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
$sideBin = Join-Path $root 'bin-joe-dash'
$sideExe = Join-Path $sideBin 'larp.exe'
$stockIni = Join-Path $stockBin 'fixture.ini'
$sideIni = Join-Path $sideBin 'fixture.ini'
$launcher = Join-Path $root 'series-x-joe-dash.cmd'
$legacyFiles = @('series-x-arc.cmd','bin-arc\larp.exe','bin-arc\.larp-arc-install.json',
                 'series-x-secondary.cmd','bin-secondary\larp.exe','bin-secondary\launch.ps1',
                 'bin-secondary\.larp-secondary-install.json','logs\secondary-play.log','logs\secondary-play.log.err') |
               ForEach-Object { Join-Path $root $_ }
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
    foreach ($path in $legacyFiles) {
        [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($path))
        [IO.File]::WriteAllText($path, $markerText)
    }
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
    $tamperedPayload = Split-Path -Parent (Join-Path $tamperedPackage $payloadRelative)
    [IO.Directory]::CreateDirectory($tamperedPayload) | Out-Null
    foreach ($script in 'ArcPackage.ps1', 'Install.ps1') {
        [IO.File]::Copy((Join-Path $package $script), (Join-Path $tamperedPackage $script))
    }
    [IO.File]::WriteAllText((Join-Path $tamperedPayload 'larp.exe'), 'mismatched test payload')
    [IO.File]::Copy("$payload.sha256", (Join-Path $tamperedPayload 'larp.exe.sha256'))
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
    Assert-That (Test-Path -LiteralPath $launcher -PathType Leaf) 'The secondary GPU shortcut was not installed.'
    $manifest = [IO.File]::ReadAllText((Join-Path $sideBin '.larp-joe-dash-install.json')) | ConvertFrom-Json
    Assert-That ($manifest.owner -ceq 'larp-joe-dash/windows-1.3.0/v1') 'The preview reused another release identifier.'
    Assert-That ($manifest.edition -eq $Edition) 'The installation recorded the wrong upstream edition.'
    $installedHash = Get-Hash $sideExe
    Assert-That ($installedHash -eq $payloadHash) "The installed binary differs from the intended $Edition build."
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
    Assert-That (-not (Test-Path -LiteralPath $launcher)) 'Clean uninstall left the secondary GPU shortcut.'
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
    "Passed $Edition payload, X/S console, single/dual GPU, texture modes, F2, session picture settings, nested runtime copy/removal, install/uninstall and v0.2 coexistence."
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
