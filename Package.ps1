#requires -Version 5.1
[CmdletBinding()]
param(
    [string]$Executable,
    [string]$SourceArchive,
    [string]$AmdExecutable,
    [string]$AmdSourceArchive,
    [string]$OutputDirectory
)

$ErrorActionPreference = 'Stop'
if (!$Executable) { $Executable = Join-Path $PSScriptRoot '.build/target/release/larp.exe' }
if (!$AmdExecutable) { $AmdExecutable = Join-Path $PSScriptRoot '.build/amd/target/release/larp.exe' }
if (!$OutputDirectory) { $OutputDirectory = Join-Path $PSScriptRoot 'dist' }
Add-Type -AssemblyName System.IO.Compression
Add-Type -AssemblyName System.IO.Compression.FileSystem

function Test-X64Executable([string]$Path) {
    $reader = [IO.BinaryReader]::new([IO.File]::OpenRead($Path))
    try {
        if ($reader.BaseStream.Length -lt 64 -or $reader.ReadUInt16() -ne 0x5A4D) { return $false }
        $reader.BaseStream.Position = 0x3c
        $offset = $reader.ReadInt32()
        if ($offset -lt 64 -or $offset -gt $reader.BaseStream.Length - 26) { return $false }
        $reader.BaseStream.Position = $offset
        if ($reader.ReadUInt32() -ne 0x4550 -or $reader.ReadUInt16() -ne 0x8664) { return $false }
        $reader.BaseStream.Position = $offset + 24
        return $reader.ReadUInt16() -eq 0x20B
    } finally { $reader.Dispose() }
}

function Test-SourceArchive([string]$Path, [string]$Edition) {
    $zip = [IO.Compression.ZipFile]::OpenRead($Path)
    try {
        foreach ($name in 'Cargo.lock', 'Cargo.toml', 'LICENSE', 'rust-toolchain.toml',
                          'apps/larp/Cargo.toml', 'crates/larp-gpu/src/arc_layout.rs',
                          'crates/larp-gpu/src/arc_detile.hlsl', 'crates/larp-gpu/src/arc_compute.rs',
                          'crates/larp-gpu/src/arc_stream.rs', 'crates/larp-gpu/src/overlay/dash.rs',
                          'crates/larp-gpu/src/dash_metrics.rs') {
            if (!$zip.GetEntry($name)) { throw "Missing $name in the patched Larp source archive." }
        }
        # The v1.3.0 Radeon branch has a GPU copy-heap implementation of its own.
        $amdSource = $null -ne $zip.GetEntry('crates/larp-gpu/src/copyheaps.rs')
        if ($amdSource -ne ($Edition -eq 'AMD')) { throw "Wrong source edition for $Edition at $Path." }
        $source = [IO.StreamReader]::new($zip.GetEntry('crates/larp-gpu/src/arc_compute.rs').Open())
        try {
            if (!$source.ReadToEnd().Contains($workerMarker)) { throw "Missing secondary GPU self-check in $Path." }
        } finally { $source.Dispose() }
        $lifecycle = [IO.StreamReader]::new($zip.GetEntry('crates/larp-hle/src/modules/lifecycle.rs').Open())
        try {
            if (!$lifecycle.ReadToEnd().Contains($closeMarker)) { throw "Missing graceful window close in $Path." }
        } finally { $lifecycle.Dispose() }
    } finally { $zip.Dispose() }
}

function Add-ReleaseFile([string]$Name, [string]$Path, [IO.Compression.CompressionLevel]$Level) {
    $entry = $release.CreateEntry($Name, $Level)
    $entry.LastWriteTime = $stamp
    $inputFile = [IO.File]::OpenRead($Path)
    try {
        $destination = $entry.Open()
        try { $inputFile.CopyTo($destination) } finally { $destination.Dispose() }
    } finally { $inputFile.Dispose() }
}

function Add-Edition([string]$Edition, [string]$ExePath, [string]$SourcePath, [string]$PayloadDir,
                     [string]$ArchiveName, [string]$PinFile) {
    $exe = (Get-Item -LiteralPath $ExePath).FullName
    if (!(Test-X64Executable $exe)) { throw "Expected a Windows x64 PE executable at $exe." }
    $pin = Get-Content -LiteralPath (Join-Path $PSScriptRoot $PinFile) -Raw | ConvertFrom-StringData
    $temporary = $null
    try {
        if ($SourcePath) {
            $sourceZip = (Get-Item -LiteralPath $SourcePath).FullName
        } else {
            $plan = & (Join-Path $PSScriptRoot 'Build.ps1') -Edition $Edition -PrepareOnly
            $temporary = Join-Path $dest "$id.$Edition.source.zip.tmp"
            $sourceZip = $temporary
            & git.exe -c core.autocrlf=false -c core.eol=lf -C $plan.Source archive --format=zip --mtime=2000-01-01T00:00:00Z "--output=$sourceZip" $plan.Tree
            if ($LASTEXITCODE -ne 0) { throw "git archive failed ($LASTEXITCODE)." }
        }
        Test-SourceArchive $sourceZip $Edition
        Add-ReleaseFile "source/$ArchiveName" $sourceZip ([IO.Compression.CompressionLevel]::NoCompression)
    } finally {
        if ($temporary -and [IO.File]::Exists($temporary)) { [IO.File]::Delete($temporary) }
    }
    # Hold a shared read handle across validation and hashing and copy the same bytes.
    $binary = [IO.File]::OpenRead($exe)
    try {
        $metadata = [Text.Encoding]::ASCII.GetString([IO.File]::ReadAllBytes($exe))
        if (!$metadata.Contains($pin.Commit.Substring(0,12))) { throw "$exe does not identify the $Edition upstream revision." }
        if (!$metadata.Contains($workerMarker)) { throw "$exe does not identify the secondary GPU patch." }
        if (!$metadata.Contains('GPU dashboard toggled')) { throw "$exe is missing the F2 dashboard." }
        if (!$metadata.Contains($closeMarker)) { throw "$exe is missing the graceful window close fix." }
        $sha = [Security.Cryptography.SHA256]::Create()
        try { $hex = [BitConverter]::ToString($sha.ComputeHash($binary)).Replace('-', '').ToLowerInvariant() }
        finally { $sha.Dispose() }
        $binary.Position = 0
        $payload = $release.CreateEntry("$PayloadDir/larp.exe", $compress)
        $payload.LastWriteTime = $stamp
        $stream = $payload.Open()
        try { $binary.CopyTo($stream) } finally { $stream.Dispose() }
    } finally { $binary.Dispose() }
    $digest = $release.CreateEntry("$PayloadDir/larp.exe.sha256", $compress)
    $digest.LastWriteTime = $stamp
    $writer = [IO.StreamWriter]::new($digest.Open(), [Text.Encoding]::ASCII)
    try { $writer.Write($hex) } finally { $writer.Dispose() }
    Write-Host "$Edition executable SHA256 $hex"
}

$files = @(
    'Joe Dash.cmd', 'JoeDash.ps1', 'JoeDashStatus.ps1', 'JoeDash.xaml', 'Build-JoeDashSetup.ps1', 'bootstrap/JoeDashSetup.cs', 'tests/Test-JoeDashSetup.ps1', 'tests/Test-JoeDashStatus.ps1',
    'benchmarks/rtx4070-a380-gen3x1.csv',
    'README.md', 'LICENSE', 'UPSTREAM.txt', 'UPSTREAM-AMD.txt', 'Build.ps1', 'Package.ps1', 'patches/arc-offload.patch',
    'Install.cmd', 'Install.ps1', 'Play.cmd', 'Play.ps1', 'Uninstall.cmd', 'Uninstall.ps1',
    'ArcPackage.ps1', 'New-Setup.ps1', 'New-Setup.cmd', 'Compare-Logs.ps1', 'Measure-DisplayCadence.ps1',
    'Test-GpuPair.ps1', 'tests/Test-GpuPairLog.ps1', 'tests/Test-FirstRunGpuMode.ps1',
    'tests/Test-Installer.ps1', 'tests/Test-Upgrade.ps1', 'tests/Test-Preview3Upgrade.ps1'
)
foreach ($name in $files) {
    if (!(Test-Path -LiteralPath (Join-Path $PSScriptRoot $name) -PathType Leaf)) {
        throw "Missing release file: $name"
    }
}
$dest = [IO.Directory]::CreateDirectory($ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($OutputDirectory)).FullName
$out = Join-Path $dest 'JoeDash-v0.3.0-preview.4-windows-x64.zip'
$id = [Guid]::NewGuid().ToString('N')
$part = Join-Path $dest "$id.zip.tmp"
$stamp = [DateTimeOffset]::new(2000, 1, 1, 0, 0, 0, [TimeSpan]::Zero)
$compress = [IO.Compression.CompressionLevel]::Optimal
$workerMarker = 'detiling: secondary GPU self-check passed'
$closeMarker = 'game window close requested'
try {
    $release = [IO.Compression.ZipFile]::Open($part, [IO.Compression.ZipArchiveMode]::Create)
    try {
        foreach ($name in $files) { Add-ReleaseFile $name (Join-Path $PSScriptRoot $name) $compress }
        Add-Edition 'NVIDIA' $Executable $SourceArchive 'payload' 'larp-patched-source.zip' 'UPSTREAM.txt'
        Add-Edition 'AMD' $AmdExecutable $AmdSourceArchive 'payload/amd' 'larp-amd-patched-source.zip' 'UPSTREAM-AMD.txt'
    } finally { $release.Dispose() }
    if ([IO.File]::Exists($out)) {
        # Windows File.Replace requires a distinct backup path in Windows PowerShell.
        $previous = Join-Path $dest "$id.previous.zip.tmp"
        [IO.File]::Replace($part, $out, $previous)
        [IO.File]::Delete($previous)
    } else {
        [IO.File]::Move($part, $out)
    }
    Write-Host "Packaged $out"
} finally {
    if ([IO.File]::Exists($part)) { [IO.File]::Delete($part) }
}
