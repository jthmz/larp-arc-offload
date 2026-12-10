# Download the supported stock package into a new folder, configure the
# player's existing game directory, then use the same Arc installer as Play.
[CmdletBinding()]
param(
    [string]$LarpRoot = (Join-Path $env:LOCALAPPDATA 'LarpCity-Arc'),
    [string]$GameFolder,
    [string]$ArchivePath
)
$ErrorActionPreference = 'Stop'
$expected = '4B8E5AA91FEB90FF199679624EFEF402DC9864D11773533FC7D075D734873BE7'
$url = 'https://github.com/larpcity/larp/releases/download/v1.3.0/larp-v1.3.0-windows-FULL.zip'
$destination = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($LarpRoot)
if (Test-Path -LiteralPath $destination) {
    throw "Choose an unused install path. To add the patch to an existing Larp folder, run Install.cmd."
}
if (!$GameFolder) {
    Add-Type -AssemblyName System.Windows.Forms
    $dialog = New-Object Windows.Forms.FolderBrowserDialog
    try {
        $dialog.Description = 'Select your game folder containing game_scarlett_master.exe'
        if ($dialog.ShowDialog() -ne 'OK') { throw 'Setup cancelled.' }
        $GameFolder = $dialog.SelectedPath
    } finally { $dialog.Dispose() }
}
$title = Get-Item -LiteralPath (Join-Path $GameFolder 'game_scarlett_master.exe') -ErrorAction SilentlyContinue
if (!$title -or $title.PSIsContainer) { throw 'Select the directory containing game_scarlett_master.exe.' }
$payload = Join-Path $PSScriptRoot 'payload\larp.exe'
if (!(Test-Path -LiteralPath $payload -PathType Leaf)) { throw 'Extract the community release ZIP with its payload folder first.' }
$parent = [IO.Path]::GetDirectoryName($destination)
$null = [IO.Directory]::CreateDirectory($parent)
$stage = Join-Path $parent ('.larp-setup-' + [Guid]::NewGuid().ToString('N'))
$null = [IO.Directory]::CreateDirectory($stage)
try {
    if ($ArchivePath) {
        $archive = (Get-Item -LiteralPath $ArchivePath).FullName
    } else {
        $archive = Join-Path $stage 'upstream.zip'
        Write-Host 'Downloading the official 127 MiB LarpCity Windows NVIDIA package from GitHub...'
        $ProgressPreference = 'SilentlyContinue'
        Invoke-WebRequest -UseBasicParsing -Uri $url -OutFile $archive
    }
    if ((Get-FileHash -LiteralPath $archive -Algorithm SHA256).Hash -ne $expected) {
        throw 'The upstream archive failed its SHA-256 check.'
    }
    $expanded = Join-Path $stage 'expanded'
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    [IO.Compression.ZipFile]::ExtractToDirectory($archive, $expanded)
    $stock = Join-Path $expanded 'Larp'
    [IO.File]::WriteAllText((Join-Path $stock 'game-dir.txt'), $title.DirectoryName + [Environment]::NewLine, [Text.UTF8Encoding]::new($true))
    # Both ends are on the same volume. Directory.Move fails if something
    # else created the destination during the download.
    if ([IO.Path]::GetDirectoryName([IO.Path]::GetFullPath($destination)) -ne $parent -or
        !(Get-Item -LiteralPath $stock).FullName.StartsWith($stage + '\', [StringComparison]::OrdinalIgnoreCase)) {
        throw 'Invalid staging or installation path.'
    }
    [IO.Directory]::Move($stock, $destination)
    & (Join-Path $PSScriptRoot 'Install.ps1') -LarpRoot $destination
    Write-Host ("Ready. Start " + (Join-Path $destination 'series-x-arc.cmd'))
} finally {
    $scratch = Get-Item -LiteralPath $stage -ErrorAction SilentlyContinue
    if ($scratch -and $scratch.Parent.FullName -eq $parent -and $scratch.Name -match '^\.larp-setup-[0-9a-f]{32}$' -and
        !(($scratch.Attributes) -band [IO.FileAttributes]::ReparsePoint)) {
        Remove-Item -LiteralPath $scratch.FullName -Recurse -Force
    }
}
