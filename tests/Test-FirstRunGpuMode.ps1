#requires -Version 5.1
# Run with Windows PowerShell -STA. Exercise the launcher without showing a window or starting a game.
$ErrorActionPreference = 'Stop'
$source = Split-Path $PSScriptRoot
$tempRoot = [IO.Path]::GetFullPath([IO.Path]::GetTempPath())
$fixture = [IO.Directory]::CreateDirectory((Join-Path $tempRoot ('JoeDashMode-' + [Guid]::NewGuid().ToString('N')))).FullName
$originalAppData = $env:LOCALAPPDATA
try {
    $env:LOCALAPPDATA = $fixture
    $preferences = [IO.Directory]::CreateDirectory((Join-Path $fixture 'JoeDash')).FullName
    Copy-Item -LiteralPath (Join-Path $source 'JoeDash.xaml') -Destination $fixture
    Copy-Item -LiteralPath (Join-Path $source 'JoeDashStatus.ps1') -Destination $fixture
    $launcher = [IO.File]::ReadAllText((Join-Path $source 'JoeDash.ps1'))
    $display = '[void]$form.ShowDialog()'
    if ($launcher.Split(@($display),[StringSplitOptions]::None).Length -ne 2) {throw 'Expected a single launcher display call.'}
    $assertSelection = @'
        if ($cards.Count -ne 2 -or $ui.Mode.SelectedItem -ne $expectedMode) {throw "Expected $expectedMode with two adapters"}
        if ($ui.Textures.IsEnabled -ne ($expectedMode -eq 'Secondary GPU')) {throw 'Texture choices do not match the mode'}
        if ((@(Get-PlayOptions) -contains '-SingleGpu') -ne ($expectedMode -eq 'Single GPU')) {throw 'Wrong game launch arguments'}
'@
    $copy = Join-Path $fixture 'JoeDash.ps1'
    [IO.File]::WriteAllText($copy,$launcher.Replace($display,$assertSelection))
    function Get-CimInstance {
        @([pscustomobject]@{Name='Render';PNPDeviceID='PCI\VEN_10DE';ConfigManagerErrorCode=0},
          [pscustomobject]@{Name='Secondary';PNPDeviceID='PCI\VEN_8086';ConfigManagerErrorCode=0})
    }
    $expectedMode = 'Single GPU'
    & $copy -LarpRoot (Join-Path $fixture 'Larp')
    $expectedMode = 'Secondary GPU'
    [IO.File]::WriteAllText((Join-Path $preferences 'preferences.json'),'{"Mode":"Secondary GPU"}')
    & $copy -LarpRoot (Join-Path $fixture 'Larp')
    'Fresh two-adapter and saved Secondary GPU choices passed.'
} finally {
    $env:LOCALAPPDATA = $originalAppData
    if ([IO.Path]::GetDirectoryName($fixture) -eq $tempRoot.TrimEnd('\') -and
        [IO.Path]::GetFileName($fixture) -match '^JoeDashMode-[a-f0-9]{32}$') {
        Remove-Item -LiteralPath $fixture -Recurse -Force
    }
}
