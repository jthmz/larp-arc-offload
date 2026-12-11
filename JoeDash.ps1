#requires -Version 5.1
[CmdletBinding()]
param([string]$LarpRoot, [switch]$ValidateOnly)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'JoeDashStatus.ps1')
Add-Type -AssemblyName PresentationFramework
Add-Type -AssemblyName System.Windows.Forms
$reader = [Xml.XmlReader]::Create((Join-Path $PSScriptRoot 'JoeDash.xaml'))
try { $form = [Windows.Markup.XamlReader]::Load($reader) } finally { $reader.Dispose() }
$ui = @{}
foreach ($name in 'Cards','Browse','RootPath','InstallHint','FreshSetup','Edition','Mode','Textures','ModeHint','ConsoleChoice','Resolution','DisplayMode','Fps','Dash','Intro','Go','Status') {
    $ui[$name] = $form.FindName($name)
    if (!$ui[$name]) { throw "Missing launcher control $name." }
}
$settingsDir = Join-Path $env:LOCALAPPDATA 'JoeDash'
$settingsFile = Join-Path $settingsDir 'preferences.json'
$saved = $null
if (!$ValidateOnly -and [IO.File]::Exists($settingsFile)) {
    try { $saved = Get-Content -Raw -LiteralPath $settingsFile | ConvertFrom-Json } catch { Write-Verbose 'Starting with launcher defaults.' }
}
function Test-Base([string]$Path) {
    try { return $Path -and [IO.File]::Exists([IO.Path]::Combine($Path,'bin','larp.exe')) -and [IO.File]::Exists([IO.Path]::Combine($Path,'bin','launch.ps1')) }
    catch [ArgumentException] { return $false }
}
function Pick-Folder([string]$Caption) {
    $dialog = New-Object Windows.Forms.FolderBrowserDialog
    try {
        $dialog.Description = $Caption
        $dialog.ShowNewFolderButton = $false
        if ($dialog.ShowDialog() -eq 'OK') { return $dialog.SelectedPath }
    } finally { $dialog.Dispose() }
}
function Add-Choices($Control,[string[]]$Choices,$Selection,[int]$Default = 0) {
    foreach ($choice in $Choices) { [void]$Control.Items.Add($choice) }
    $index = [Array]::IndexOf($Choices,[string]$Selection)
    $Control.SelectedIndex = if ($index -ge 0) { $index } else { $Default }
}
function Get-PlayOptions {
    $opts = @('-LarpRoot', $ui.RootPath.Text.Trim())
    if ($ui.Mode.SelectedIndex -eq 0) { $opts += '-SingleGpu' }
    elseif ($ui.Textures.SelectedIndex -eq 1) { $opts += '-MoreTextures' }
    elseif ($ui.Textures.SelectedIndex -eq 2) { $opts += '-PackedTextures' }
    if ($ui.Dash.IsChecked) { $opts += '-Dashboard' }
    if ($ui.Intro.IsChecked) { $opts += '-Intro' }
    if ($ui.ConsoleChoice.SelectedIndex -eq 1) { $opts += '-SeriesS' }
    if ($ui.Resolution.SelectedIndex -gt 0) { $opts += @('-Resolution',[string]$ui.Resolution.SelectedItem) }
    if ($ui.DisplayMode.SelectedIndex -gt 0) { $opts += @('-DisplayMode',@('','borderless','windowed')[$ui.DisplayMode.SelectedIndex]) }
    if ($ui.Fps.SelectedIndex -gt 0) { $opts += @('-FpsPanel',@('','mini','medium','off')[$ui.Fps.SelectedIndex]) }
    return $opts
}
function Save-Choices {
    $values = [ordered]@{root=$ui.RootPath.Text.Trim(); dashboard=[bool]$ui.Dash.IsChecked; intro=[bool]$ui.Intro.IsChecked}
    foreach ($name in 'Edition','Mode','Textures','ConsoleChoice','Resolution','DisplayMode','Fps') { $values[$name] = [string]$ui[$name].SelectedItem }
    [void][IO.Directory]::CreateDirectory($settingsDir)
    $tmp = Join-Path $settingsDir ([guid]::NewGuid().ToString('N')+'.tmp')
    $backup = $tmp + '.previous'
    try {
        [IO.File]::WriteAllText($tmp,($values|ConvertTo-Json),[Text.UTF8Encoding]::new($false))
        try { [IO.File]::Move($tmp,$settingsFile) } catch [IO.IOException] {
            if (![IO.File]::Exists($settingsFile)) { throw }
            [IO.File]::Replace($tmp,$settingsFile,$backup)
        }
    } finally {
        foreach ($ownFile in $tmp,$backup) { if ([IO.File]::Exists($ownFile)) { [IO.File]::Delete($ownFile) } }
    }
}
function Update-Form {
    $path = $ui.RootPath.Text.Trim()
    $known = Test-Base $path
    $ui.FreshSetup.Visibility = if ($known) { 'Collapsed' } else { 'Visible' }
    $ui.InstallHint.Text = if ($known) { 'Uses this installation and its saved game settings.' }
        else { 'First setup downloads the official Larp runtime. Select your own game folder when prompted.' }
    $ui.Go.Content = if ($known -and [IO.File]::Exists([IO.Path]::Combine($path,'bin-joe-dash','larp.exe'))) { 'Play' } else { 'Install and play' }
    $ui.Textures.IsEnabled = $ui.Mode.SelectedIndex -eq 1
    $ui.ModeHint.Text = if (!$ui.Textures.IsEnabled) { 'The CPU prepares streamed textures. Choose Secondary GPU to try preparing them on a second card.' }
        elseif ($ui.Textures.SelectedIndex -eq 2) { 'Experimental packed textures add PCIe traffic. This mode was slower on the tested Arc A380.' }
        else { 'The render GPU draws the game. A verified second GPU prepares eligible textures as they stream in.' }
}
# All executable paths and arguments are passed directly to Windows, never through a command shell.
function Start-Stage([string]$Stage,[string]$Script,[string[]]$Options) {
    $actual = @('-NoProfile','-STA','-ExecutionPolicy','Bypass','-File',(Join-Path $PSScriptRoot $Script)) + $Options
    $quoted = foreach ($arg in $actual) {
        if ($arg -match '["\x00-\x1f]') { throw 'A launch argument contains an invalid character.' }
        '"' + [regex]::Replace($arg,'(\\+)$','$1$1') + '"'
    }
    $info = New-Object Diagnostics.ProcessStartInfo
    $info.FileName = Join-Path $env:SystemRoot 'System32/WindowsPowerShell/v1.0/powershell.exe'
    $info.Arguments = $quoted -join ' '
    $info.WorkingDirectory = $PSScriptRoot
    $info.UseShellExecute = $false
    $info.EnvironmentVariables.Remove('PSModulePath')
    $info.CreateNoWindow = $true
    $info.RedirectStandardOutput = $true
    $info.RedirectStandardError = $true
    $stageStartUtc = [DateTime]::UtcNow
    $p = [Diagnostics.Process]::Start($info)
    $script:job = @{stage=$Stage; process=$p; stdout=$p.StandardOutput.ReadToEndAsync(); stderr=$p.StandardError.ReadToEndAsync()}
    if ($Stage -eq 'play') {
        $script:job.gameExe = [IO.Path]::Combine($Options[1],'bin-joe-dash','larp.exe')
        $script:job.startUtc = $stageStartUtc
    }
    $ui.Go.IsEnabled = $false
    $ui.Status.Text = if ($Stage -eq 'setup') { 'Downloading and verifying the runtime...' } else { 'Starting Larp...' }
}
function Show-Problem([string]$Message) {
    $ui.Status.Text = 'Launch stopped'
    [void][Windows.MessageBox]::Show($form,$Message,'Joe Dash','OK','Warning')
}
$cards = @()
if (!$ValidateOnly) {
    try {
        $cards = @(Get-CimInstance Win32_VideoController -ErrorAction Stop | Where-Object {
            $_.PNPDeviceID -match '^PCI\\VEN_(8086|10DE|1002)' -and $_.ConfigManagerErrorCode -eq 0
        })
    } catch { Write-Verbose 'Adapter inventory unavailable.' }
}
$ui.Cards.Text = if ($cards.Count) { ($cards.Name -join '  /  ') } else { 'Choose the GPU mode for this PC.' }
if (!$LarpRoot) {
    $LarpRoot = $saved.root
    if (!$LarpRoot) {
        foreach ($known in 'LarpCity-JoeDash','CNF-Larp-Community','LarpCity-Secondary','LarpCity-Arc') {
            $candidate = Join-Path $env:LOCALAPPDATA $known
            if (Test-Base $candidate) { $LarpRoot = $candidate; break }
        }
        if (!$LarpRoot) { $LarpRoot = Join-Path $env:LOCALAPPDATA 'LarpCity-JoeDash' }
    }
}
$ui.RootPath.Text = $LarpRoot
$vendors = @($cards | ForEach-Object { $_.PNPDeviceID })
$hasAmd = @($vendors -match 'VEN_1002').Count -gt 0
$hasNvidia = @($vendors -match 'VEN_10DE').Count -gt 0
$defaultEdition = if ($hasAmd -eq $hasNvidia) { -1 } elseif ($hasAmd) { 1 } else { 0 }
Add-Choices $ui.Edition @('NVIDIA','AMD') $saved.Edition $defaultEdition
Add-Choices $ui.Mode @('Single GPU','Secondary GPU') $saved.Mode
Add-Choices $ui.Textures @('Standard','Expanded','Packed (experimental)') $saved.Textures
Add-Choices $ui.ConsoleChoice @('Series X','Series S') $saved.ConsoleChoice
Add-Choices $ui.Resolution @('Game setting','720p','1080p','1440p','2160p') $saved.Resolution
Add-Choices $ui.DisplayMode @('Game setting','Borderless fullscreen','Windowed') $saved.DisplayMode
Add-Choices $ui.Fps @('Game setting','Small','Detailed','Off') $saved.Fps
$ui.Dash.IsChecked = if ($null -eq $saved.dashboard) { $true } else { [bool]$saved.dashboard }
$ui.Intro.IsChecked = [bool]$saved.intro
$ui.Browse.Add_Click({ $picked = Pick-Folder 'Select the Larp installation containing bin.'; if ($picked) { $ui.RootPath.Text = $picked } })
$ui.RootPath.Add_TextChanged({ Update-Form })
$ui.Mode.Add_SelectionChanged({ Update-Form })
$ui.Textures.Add_SelectionChanged({ Update-Form })
$form.FindName('TransferMeasurements').Add_Click({
    try { Start-Process 'https://github.com/jthmz/larp-arc-offload/blob/main/benchmarks/rtx4070-a380-gen3x1.csv' }
    catch { Show-Problem $_.Exception.Message }
})
$script:job = $null
$ui.Go.Add_Click({
    try {
        $path = [IO.Path]::GetFullPath($ui.RootPath.Text.Trim())
        $ui.RootPath.Text = $path
        $script:playOptions = @(Get-PlayOptions)
        if (Test-Base $path) {
            Save-Choices
            Start-Stage 'play' 'Play.ps1' $script:playOptions
        } else {
            if (Test-Path -LiteralPath $path) { throw 'Select an existing Larp installation containing bin, or enter a new folder for first setup.' }
            if ($ui.Edition.SelectedIndex -lt 0) { throw 'Choose the official NVIDIA or AMD runtime for the GPU that will render the game. Intel-only rendering has not been verified.' }
            $game = Pick-Folder 'Choose your own game folder containing game_scarlett_master.exe.'
            if (!$game) { return }
            if (![IO.File]::Exists((Join-Path $game 'game_scarlett_master.exe'))) { throw 'The selected folder does not contain game_scarlett_master.exe.' }
            Save-Choices
            Start-Stage 'setup' 'New-Setup.ps1' @('-LarpRoot',$path,'-Edition',[string]$ui.Edition.SelectedItem,'-GameFolder',$game)
        }
    } catch { Show-Problem $_.Exception.Message }
})
$timer = New-Object Windows.Threading.DispatcherTimer
$timer.Interval = [TimeSpan]::FromSeconds(1)
$timer.Add_Tick({
    if (!$script:job) { return }
    $p = $script:job.process
    if (!$p.HasExited) {
        if ($script:job.stage -eq 'play') { $ui.Status.Text = Get-JoeDashPlayStatus $script:job.gameExe $script:job.startUtc }
        return
    }
    try {
        $code = $p.ExitCode
        $previous = $script:job.stage
        $err = $script:job.stderr.GetAwaiter().GetResult()
        $out = $script:job.stdout.GetAwaiter().GetResult()
        $p.Dispose()
        $script:job = $null
        if ($code -ne 0) {
            $msg = if ($err.Trim()) { $err.Trim() } elseif ($out.Trim()) { $out.Trim() } else { "Exit code $code." }
            throw $msg
        }
        if ($previous -eq 'setup') { Start-Stage 'play' 'Play.ps1' $script:playOptions }
        else { $ui.Status.Text = 'Game closed'; Update-Form }
    } catch { Show-Problem $_.Exception.Message }
    finally { $ui.Go.IsEnabled = $null -eq $script:job }
})
$form.MaxHeight = [Math]::Max(350,[Windows.SystemParameters]::WorkArea.Height - 28)
Update-Form
if ($ValidateOnly) {
    $ui.Mode.SelectedIndex = 0
    $ui.Textures.SelectedIndex = 2
    if ($ui.Textures.IsEnabled -or @(Get-PlayOptions) -contains '-PackedTextures') { throw 'Single-GPU mode enabled secondary work.' }
    $ui.Mode.SelectedIndex = 1
    $ui.Resolution.SelectedIndex = 3
    $ui.DisplayMode.SelectedIndex = 1
    $opts = @(Get-PlayOptions)
    foreach ($flag in '-PackedTextures','-Dashboard','1440p','borderless') { if ($opts -notcontains $flag) { throw "Missing GUI choice $flag." } }
    Write-Output 'Joe Dash window, controls and launch arguments validated.'
    return
}
$timer.Start()
try { [void]$form.ShowDialog() } finally { $timer.Stop() }
