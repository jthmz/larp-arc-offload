#requires -Version 5.1
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$Archive,
    [Parameter(Mandatory)][ValidatePattern('^[0-9a-fA-F]{64}$')][string]$ExpectedSha256,
    [Parameter(Mandatory)][ValidatePattern('^[A-Za-z0-9][A-Za-z0-9._-]{0,39}$')][string]$Version,
    [string]$OutputFile = (Join-Path $PSScriptRoot 'dist\Joe-Dash-Setup.exe')
)

$ErrorActionPreference = 'Stop'
$inputFile = (Get-Item -LiteralPath $Archive).FullName
$output = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($OutputFile)
if ([IO.Path]::GetExtension($output) -ne '.exe') { throw 'The output filename must end in .exe.' }
$compiler = Join-Path $env:WINDIR 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
if (![IO.File]::Exists($compiler)) { throw 'Build Joe Dash Setup on 64-bit Windows with .NET Framework 4.8.' }
$parent = [IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($output)).FullName
$id = [guid]::NewGuid().ToString('N')
$stage = [IO.Directory]::CreateDirectory((Join-Path $parent ('.joedash-build-' + $id))).FullName

function Write-JoeDashIcon([string]$Destination) {
    Add-Type -AssemblyName System.Drawing
    $bitmap = [Drawing.Bitmap]::new(48, 48)
    $graphics = [Drawing.Graphics]::FromImage($bitmap)
    $ink = [Drawing.SolidBrush]::new([Drawing.Color]::FromArgb(235, 244, 250))
    $accent = [Drawing.SolidBrush]::new([Drawing.Color]::FromArgb(59, 210, 188))
    $font = [Drawing.Font]::new('Segoe UI', 22, [Drawing.FontStyle]::Bold, [Drawing.GraphicsUnit]::Pixel)
    $format = [Drawing.StringFormat]::new()
    try {
        $graphics.Clear([Drawing.Color]::FromArgb(18, 29, 43))
        $graphics.TextRenderingHint = [Drawing.Text.TextRenderingHint]::AntiAliasGridFit
        $format.Alignment = $format.LineAlignment = [Drawing.StringAlignment]::Center
        $graphics.DrawString('JD', $font, $ink, [Drawing.RectangleF]::new(0, 0, 48, 43), $format)
        $graphics.FillRectangle($accent, 7, 39, 34, 3)
        $png = [IO.MemoryStream]::new()
        $out = [IO.BinaryWriter]::new([IO.File]::Create($Destination))
        try {
            $bitmap.Save($png, [Drawing.Imaging.ImageFormat]::Png)
            # One 48x48 RGBA image in an ICO container. The image begins at byte 22.
            foreach ($n in 0,1,1) { $out.Write([uint16]$n) }
            $out.Write([byte[]](48,48,0,0)); $out.Write([uint16]1); $out.Write([uint16]32)
            $out.Write([uint32]$png.Length); $out.Write([uint32]22); $out.Write($png.ToArray())
        } finally { $out.Dispose(); $png.Dispose() }
    } finally { $format.Dispose(); $font.Dispose(); $accent.Dispose(); $ink.Dispose(); $graphics.Dispose(); $bitmap.Dispose() }
}

try {
    $zip = Join-Path $stage 'Release.zip'
    [IO.File]::Copy($inputFile, $zip)
    $actual = (Get-FileHash -LiteralPath $zip -Algorithm SHA256).Hash.ToLowerInvariant()
    if ($actual -cne $ExpectedSha256.ToLowerInvariant()) { throw 'The release ZIP differs from the expected SHA-256.' }
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $package = [IO.Compression.ZipFile]::OpenRead($zip)
    try { if (!$package.GetEntry('JoeDash.ps1')) { throw 'The release ZIP must contain JoeDash.ps1 at its root.' } }
    finally { $package.Dispose() }
    [IO.File]::Copy((Join-Path $PSScriptRoot 'bootstrap\JoeDashSetup.cs'), (Join-Path $stage 'JoeDashSetup.cs'))
    [IO.File]::WriteAllLines((Join-Path $stage 'Release.txt'), [string[]]@($Version, $actual), [Text.Encoding]::ASCII)
    Write-JoeDashIcon (Join-Path $stage 'JoeDash.ico')
    Push-Location -LiteralPath $stage
    try {
        $arguments = @('/nologo','/target:winexe','/platform:x64','/optimize+','/debug-','/utf8output','/codepage:65001',
            '/win32icon:JoeDash.ico','/out:JoeDashSetup.exe','/reference:System.Windows.Forms.dll',
            '/reference:Microsoft.CSharp.dll',
            '/reference:System.IO.Compression.dll','/resource:Release.zip,JoeDash.Package.zip',
            '/resource:Release.txt,JoeDash.Release','JoeDashSetup.cs')
        & $compiler @arguments
        if ($LASTEXITCODE) { throw "The .NET Framework compiler exited with $LASTEXITCODE." }
    } finally { Pop-Location }
    $built = Join-Path $stage 'JoeDashSetup.exe'
    if ([IO.File]::Exists($output)) {
        $backup = Join-Path $stage 'previous.exe'
        [IO.File]::Replace($built, $output, $backup)
    } else { [IO.File]::Move($built, $output) }
    Write-Output (Get-FileHash -LiteralPath $output -Algorithm SHA256)
} finally {
    $actualStage = [IO.Path]::GetFullPath($stage)
    if ([IO.Path]::GetDirectoryName($actualStage) -eq $parent -and
        [IO.Path]::GetFileName($actualStage) -ceq ('.joedash-build-' + $id) -and
        !([IO.File]::GetAttributes($actualStage) -band [IO.FileAttributes]::ReparsePoint)) {
        Remove-Item -LiteralPath $actualStage -Recurse -Force
    }
}
