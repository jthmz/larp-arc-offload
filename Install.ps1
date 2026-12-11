[CmdletBinding()]
param([string]$LarpRoot)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'ArcPackage.ps1')

function Copy-ArcAsset([IO.FileSystemInfo]$Item, [string]$Destination) {
    if ($Item.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw "Cannot stage a linked runtime asset: $($Item.FullName)" }
    $target = [IO.Path]::Combine($Destination, $Item.Name)
    if ($Item -is [IO.DirectoryInfo]) {
        $null = [IO.Directory]::CreateDirectory($target)
        foreach ($child in $Item.GetFileSystemInfos()) { Copy-ArcAsset $child $target }
    } else {
        [IO.File]::Copy($Item.FullName, $target, $false)
        # A read-only flag on the stock package must not prevent uninstallation.
        if (([IO.File]::GetAttributes($target)) -band [IO.FileAttributes]::ReadOnly) {
            [IO.File]::SetAttributes($target, (([IO.File]::GetAttributes($target)) -band (-bnot [IO.FileAttributes]::ReadOnly)))
        }
    }
}

function Build-ArcLauncher([string]$Stock) {
    $text = [IO.File]::ReadAllText($Stock)
    $anchor = '$env:LARP_DS_TRIGGERS = ''1'''
    $options = @'
if (!$SingleGpu) {
    $env:LARP_SECONDARY_DETILE = '1'
    if ($MoreTextures -or $PackedTextures) { $env:LARP_SECONDARY_MORE_TEXTURES = '1' }
    if ($PackedTextures) { $env:LARP_SECONDARY_PACKED_TEXTURES = '1' }
}
if ($Dashboard) { $env:LARP_GPU_DASH = '1' }
if ($Resolution) { $env:LARP_RESOLUTION = $Resolution }
if ($DisplayMode) { $env:LARP_DISPLAY_MODE = $DisplayMode }
if ($FpsPanel) { $env:LARP_PERF_OVERLAY = $FpsPanel }
$env:LARP_LOG = 'info'
'@
    $params = @'
param(
    [switch]$Intro, [switch]$SeriesS, [switch]$MoreTextures, [switch]$PackedTextures,
    [switch]$Dashboard, [switch]$SingleGpu,
    [ValidateSet('720p','1080p','1440p','2160p')][string]$Resolution,
    [ValidateSet('windowed','borderless')][string]$DisplayMode,
    [ValidateSet('off','mini','medium')][string]$FpsPanel
)
'@
    $stockConsole = "if (`$SeriesS) { `$args_ += @('--console', 'series-s') }"
    $explicitConsole = "`$args_ += @('--console', `$(if (`$SeriesS) { 'series-s' } else { 'series-x' }))"
    $header = 'if (Test-Path -LiteralPath $buildFile) { Write-Host ((Get-Content -LiteralPath $buildFile -TotalCount 1) + '' - official builds: github.com/larpcity/larp/releases'') }'
    $text = $text.Replace('param([switch]$Intro, [switch]$SeriesS)', $params)
    $text = $text.Replace($anchor, $anchor + [Environment]::NewLine + $options)
    $text = $text.Replace($stockConsole, $explicitConsole)
    $text = $text.Replace('play.log','joe-dash-play.log')
    $text = $text.Replace($header, 'Write-Host ''Larp v1.3.0 with Joe Dash''')
    # Powershell wildcard expansion would misread literal brackets in library paths.
    $text = $text.Replace('Test-Path $','Test-Path -LiteralPath $').Replace('Get-Content $','Get-Content -LiteralPath $')
    $text = $text.Replace('Set-Location $here','Set-Location -LiteralPath $here')
    $text = $text.Replace('Get-Content "$log.err" | Add-Content $log','Get-Content -LiteralPath "$log.err" | Add-Content -LiteralPath $log')
    if (!$text.Contains($params) -or !$text.Contains($options) -or !$text.Contains($explicitConsole) -or
        !$text.Contains('''joe-dash-play.log''') -or !$text.Contains('with Joe Dash')) {
        throw 'Could not prepare the Joe Dash launcher from the verified stock version.'
    }
    $errors = $null
    $null = [Management.Automation.Language.Parser]::ParseInput($text,[ref]$null,[ref]$errors)
    if ($errors.Count) { throw 'Secondary GPU launcher validation failed.' }
    return $text
}

$root = Get-ArcRoot $LarpRoot
$mutex = Enter-ArcLock $root
$stage = $null
try {
    $base = Get-ArcChild $root 'bin'
    $stock = Get-ArcChild $base 'launch.ps1'
    $stockExe = Get-ArcChild $base 'larp.exe'
    if (![IO.File]::Exists($stockExe) -or ![IO.File]::Exists($stock)) { throw 'Missing bin\larp.exe or bin\launch.ps1. Select the existing Larp v1.3.0 folder, or use New-Setup.cmd.' }
    $edition = Get-LarpEdition $stockExe $stock
    $payload = Get-ArcChild $PSScriptRoot $edition.Payload
    $expected = [IO.File]::ReadAllText((Get-ArcChild $PSScriptRoot ($edition.Payload + '.sha256'))).Trim()
    if ($expected -notmatch '^[a-f0-9]{64}$' -or (Get-ArcHash $payload) -ne $expected) { throw "The packaged $($edition.Name) executable does not match its SHA-256 digest." }
    $arc = Get-ArcChild $root $ArcBinName
    $entry = Get-ArcChild $root $ArcEntryName
    $upgrade = $false

    if (Test-Path -LiteralPath $arc) {
        $manifest = Get-ArcManifest $arc
        $binary = @($manifest.files | Where-Object { $_.path -eq 'larp.exe' })[0]
        $upgrade = $manifest.edition -eq $edition.Name -and $binary.sha256 -eq $edition.Preview2Exe -and $expected -eq $edition.Preview4Exe
        if ($manifest.edition -ne $edition.Name -or ($binary.sha256 -ne $expected -and !$upgrade)) { throw 'A different Joe Dash build is installed. Uninstall that build before replacing it.' }
        $launcher = @($manifest.files | Where-Object { $_.path -eq 'launch.ps1' })[0]
        if ($launcher.sha256 -ne (Get-ArcTextHash (Build-ArcLauncher $stock)) -or $manifest.entryHash -ne (Get-ArcTextHash $ArcEntryText)) {
            throw 'Installed launcher ownership record differs from this package.'
        }
        foreach ($f in $manifest.files) {
            # Game and mod configuration, caches, and shader assets can change during play.
            if ($f.path -notin 'larp.exe','launch.ps1' -and [IO.Path]::GetExtension($f.path) -ne '.dll') { continue }
            $file = Get-ArcChild $arc $f.path
            if (![IO.File]::Exists($file)) { throw "Installed runtime file is missing: $file" }
            $actual = Get-ArcHash $file
            if ($upgrade -and $f.path -eq 'larp.exe') {
                $installedExe = $file
                $alreadySwapped = $actual -eq $expected
                # A successful image replacement can precede a crash or locked manifest.
                if ($alreadySwapped) { continue }
            }
            if ($actual -ne $f.sha256) {
                throw "Installed runtime file was modified: $file"
            }
            if ($upgrade -and [IO.Path]::GetExtension($f.path) -eq '.dll') {
                $original = Get-ArcChild $base $f.path
                if (![IO.File]::Exists($original) -or (Get-ArcHash $original) -ne $actual) {
                    throw "Installed DLL does not match its original stock copy: $file"
                }
            }
        }
        if ([IO.File]::Exists($entry)) {
            if ((Get-ArcHash $entry) -ne $manifest.entryHash) { throw "A modified launcher occupies $entry" }
            if (!$upgrade) {
                Write-Host "$($edition.Name) Joe Dash build already installed in $arc"
                return
            }
        } elseif ($upgrade) {
            throw "Cannot verify the previous preview's launcher: $entry"
        }
        # Interrupted after publishing the runtime: recreate only the missing entry.
    } elseif (Test-Path -LiteralPath $entry) { throw "A launcher already occupies $entry" }

    $stageName = '.larp-joe-dash-stage-' + [Guid]::NewGuid().ToString('N')
    $stagePath = Get-ArcChild $root $stageName
    $stage = (New-Item -ItemType Directory -Path $stagePath -ErrorAction Stop).FullName
    if ($upgrade) {
        foreach ($process in @(Get-Process -Name larp -ErrorAction SilentlyContinue)) {
            if ($process.Path -eq $installedExe) { throw 'Close the running Joe Dash game and retry the upgrade.' }
        }
        $marker = Get-ArcChild $arc $ArcMarker
        $newMarker = [IO.Path]::Combine($stage,$ArcMarker)
        $binary.sha256 = $expected
        [IO.File]::WriteAllText($newMarker, ($manifest | ConvertTo-Json -Depth 5))
        if (!$alreadySwapped) {
            $newExe = [IO.Path]::Combine($stage,'larp.exe')
            [IO.File]::Copy($payload,$newExe,$false)
            if ((Get-ArcHash $newExe) -ne $expected) { throw 'Staged upgrade executable failed verification.' }
            try { [IO.File]::Replace($newExe,$installedExe,[Management.Automation.Language.NullString]::Value) }
            catch { throw "Could not replace the Joe Dash executable. Close the game and retry. $($_.Exception.GetBaseException().Message)" }
        }
        # Publish ownership last. A retry accepts only this exact new image under
        # the verified old record and rechecks the entry, launcher and DLLs first.
        try { [IO.File]::Replace($newMarker,$marker,[Management.Automation.Language.NullString]::Value) }
        catch { throw "The new executable is ready. Close any program using the ownership record and retry the upgrade. $($_.Exception.GetBaseException().Message)" }
        Write-Host "Updated $($edition.Name) Joe Dash in $arc"
        return
    }
    $entryTmp = [IO.Path]::Combine($stage,$ArcEntryName)
    [IO.File]::WriteAllText($entryTmp,$ArcEntryText,[Text.Encoding]::ASCII)
    if (!(Test-Path -LiteralPath $arc)) {
        $staged = [IO.Path]::Combine($stage,$ArcBinName)
        $null = [IO.Directory]::CreateDirectory($staged)
        $assets = (Get-Item -LiteralPath $base).GetFileSystemInfos()
        foreach ($item in $assets) {
            if ($item -is [IO.DirectoryInfo] -or $item.Extension -in '.dll','.ini','.json') { Copy-ArcAsset $item $staged }
        }
        $newExe = [IO.Path]::Combine($staged,'larp.exe')
        [IO.File]::Copy($payload,$newExe,$false)
        if ((Get-ArcHash $newExe) -ne $expected) { throw 'Staged executable failed verification.' }
        [IO.File]::WriteAllText([IO.Path]::Combine($staged,'launch.ps1'), (Build-ArcLauncher $stock))
        $files = @(Get-ChildItem -LiteralPath $staged -Recurse -Force -File | ForEach-Object {
            [ordered]@{ path=$_.FullName.Substring($staged.Length+1); sha256=(Get-ArcHash $_.FullName) }
        })
        $dirs = @(Get-ChildItem -LiteralPath $staged -Recurse -Force -Directory | ForEach-Object { $_.FullName.Substring($staged.Length+1) })
        $manifest = [ordered]@{ owner=$ArcOwner; edition=$edition.Name; entryHash=(Get-ArcHash $entryTmp); files=$files; dirs=$dirs }
        [IO.File]::WriteAllText([IO.Path]::Combine($staged,$ArcMarker), ($manifest | ConvertTo-Json -Depth 5))
        [IO.Directory]::Move($staged,$arc)
    } elseif ((Get-ArcHash $entryTmp) -ne $manifest.entryHash) { throw 'Stored launcher hash differs from this package.' }
    [IO.File]::Move($entryTmp,$entry)
    Write-Host "Installed $($edition.Name) Joe Dash launcher: $entry"
} finally {
    try {
        if ($stage -and [IO.Directory]::Exists($stage)) {
            # The generated staging directory contains only normal copies made by this process.
            $resolved = (Get-Item -LiteralPath (Get-ArcChild $root $stageName)).FullName
            if ($resolved -ne $stage -or [IO.Path]::GetDirectoryName($resolved) -ne $root) { throw 'Unexpected staging path.' }
            [IO.Directory]::Delete($resolved,$true)
        }
    } finally { $mutex.ReleaseMutex(); $mutex.Dispose() }
}
