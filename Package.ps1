#requires -Version 5.1
[CmdletBinding()]
param(
    [string]$Executable,
    [string]$SourceArchive,
    [string]$OutputDirectory
)

$ErrorActionPreference = 'Stop'
if (!$Executable) { $Executable = Join-Path $PSScriptRoot '.build/target/release/larp.exe' }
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

function Test-SourceArchive([string]$Path) {
    $zip = [IO.Compression.ZipFile]::OpenRead($Path)
    try {
        foreach ($name in 'Cargo.lock', 'Cargo.toml', 'LICENSE', 'rust-toolchain.toml',
                          'apps/larp/Cargo.toml', 'crates/larp-gpu/src/arc_layout.rs',
                          'crates/larp-gpu/src/arc_detile.hlsl', 'crates/larp-gpu/src/arc_compute.rs',
                          'crates/larp-gpu/src/arc_stream.rs') {
            if (!$zip.GetEntry($name)) { throw "Missing $name in the patched Larp source archive." }
        }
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

$exe = (Get-Item -LiteralPath $Executable -ErrorAction Stop).FullName
if (!(Test-X64Executable $exe)) { throw "Expected a Windows x64 PE executable at $exe." }
$files = @(
    'README.md', 'LICENSE', 'UPSTREAM.txt', 'Build.ps1', 'Package.ps1', 'patches/arc-offload.patch',
    'Install.cmd', 'Install.ps1', 'Play.cmd', 'Play.ps1', 'Uninstall.cmd', 'Uninstall.ps1',
    'ArcPackage.ps1', 'New-Setup.ps1', 'New-Setup.cmd', 'tests/Test-Installer.ps1'
)
foreach ($name in $files) {
    if (!(Test-Path -LiteralPath (Join-Path $PSScriptRoot $name) -PathType Leaf)) {
        throw "Missing release file: $name"
    }
}
$dest = [IO.Directory]::CreateDirectory($ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($OutputDirectory)).FullName
$out = Join-Path $dest 'larp-arc-offload-v0.1.0-windows-x64.zip'
$id = [Guid]::NewGuid().ToString('N')
$part = Join-Path $dest "$id.zip.tmp"
$generatedSource = $null
$stamp = [DateTimeOffset]::new(2000, 1, 1, 0, 0, 0, [TimeSpan]::Zero)
$compress = [IO.Compression.CompressionLevel]::Optimal
try {
    if ($SourceArchive) {
        $sourceZip = (Get-Item -LiteralPath $SourceArchive).FullName
    } else {
        $plan = & (Join-Path $PSScriptRoot 'Build.ps1') -PrepareOnly
        $generatedSource = Join-Path $dest "$id.source.zip.tmp"
        $sourceZip = $generatedSource
        & git.exe -C $plan.Source archive --format=zip --mtime=2000-01-01T00:00:00Z "--output=$sourceZip" $plan.Tree
        if ($LASTEXITCODE -ne 0) { throw "git archive failed ($LASTEXITCODE)." }
    }
    Test-SourceArchive $sourceZip
    $release = [IO.Compression.ZipFile]::Open($part, [IO.Compression.ZipArchiveMode]::Create)
    try {
        foreach ($name in $files) { Add-ReleaseFile $name (Join-Path $PSScriptRoot $name) $compress }
        Add-ReleaseFile 'source/larp-patched-source.zip' $sourceZip ([IO.Compression.CompressionLevel]::NoCompression)
        # Hold a shared read handle across both reads to hash the exact bytes in the ZIP.
        $binary = [IO.File]::OpenRead($exe)
        try {
            $sha = [Security.Cryptography.SHA256]::Create()
            try { $hex = [BitConverter]::ToString($sha.ComputeHash($binary)).Replace('-', '').ToLowerInvariant() }
            finally { $sha.Dispose() }
            $binary.Position = 0
            $payload = $release.CreateEntry('payload/larp.exe', $compress)
            $payload.LastWriteTime = $stamp
            $stream = $payload.Open()
            try { $binary.CopyTo($stream) } finally { $stream.Dispose() }
        } finally { $binary.Dispose() }
        $digest = $release.CreateEntry('payload/larp.exe.sha256', $compress)
        $digest.LastWriteTime = $stamp
        $writer = [IO.StreamWriter]::new($digest.Open(), [Text.Encoding]::ASCII)
        try { $writer.Write($hex) } finally { $writer.Dispose() }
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
    Write-Host "Executable SHA256 $hex"
} finally {
    if ([IO.File]::Exists($part)) { [IO.File]::Delete($part) }
    if ($generatedSource -and [IO.File]::Exists($generatedSource)) { [IO.File]::Delete($generatedSource) }
}
