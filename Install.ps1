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
    $arcEnv = '$env:LARP_ARC_DETILE = ''1'''
    $logEnv = '$env:LARP_LOG = ''info'''
    $stockConsole = "if (`$SeriesS) { `$args_ += @('--console', 'series-s') }"
    $explicitConsole = "`$args_ += @('--console', `$(if (`$SeriesS) { 'series-s' } else { 'series-x' }))"
    $header = 'if (Test-Path -LiteralPath $buildFile) { Write-Host ((Get-Content -LiteralPath $buildFile -TotalCount 1) + '' - official builds: github.com/larpcity/larp/releases'') }'
    $text = $text.Replace($anchor, (@($anchor,$arcEnv,$logEnv) -join [Environment]::NewLine))
    $text = $text.Replace($stockConsole, $explicitConsole)
    $text = $text.Replace('Join-Path $logs ''play.log''','Join-Path $logs ''arc-play.log''')
    $text = $text.Replace($header, 'Write-Host ''Larp v1.3.0 with community Arc A380 texture streaming''')
    # Powershell wildcard expansion would misread literal brackets in library paths.
    $text = $text.Replace('Test-Path $','Test-Path -LiteralPath $').Replace('Get-Content $','Get-Content -LiteralPath $')
    $text = $text.Replace('Set-Location $here','Set-Location -LiteralPath $here')
    $text = $text.Replace('Get-Content "$log.err" | Add-Content $log','Get-Content -LiteralPath "$log.err" | Add-Content -LiteralPath $log')
    if (!$text.Contains($arcEnv) -or !$text.Contains($logEnv) -or !$text.Contains($explicitConsole) -or
        !$text.Contains('''arc-play.log''') -or !$text.Contains('community Arc A380')) {
        throw 'Could not prepare the Arc launcher from the verified stock version.'
    }
    $errors = $null
    $null = [Management.Automation.Language.Parser]::ParseInput($text,[ref]$null,[ref]$errors)
    if ($errors.Count) { throw 'Arc launcher validation failed.' }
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
    if ((Get-ArcHash $stockExe) -ne $ArcStockExe -or (Get-ArcHash $stock) -ne $ArcStockLauncher) {
        throw 'Install requires the original Windows NVIDIA Larp v1.3.0 executable and launcher. Choose the folder containing its bin directory.'
    }
    $payload = Get-ArcChild $PSScriptRoot 'payload\larp.exe'
    $expected = [IO.File]::ReadAllText((Get-ArcChild $PSScriptRoot 'payload\larp.exe.sha256')).Trim()
    if ($expected -notmatch '^[a-f0-9]{64}$' -or (Get-ArcHash $payload) -ne $expected) { throw 'The packaged Arc executable does not match its SHA-256 digest.' }
    $arc = Get-ArcChild $root 'bin-arc'
    $entry = Get-ArcChild $root $ArcEntryName

    if (Test-Path -LiteralPath $arc) {
        $manifest = Get-ArcManifest $arc
        $binary = @($manifest.files | Where-Object { $_.path -eq 'larp.exe' })[0]
        if ($binary.sha256 -ne $expected) { throw 'A different Arc build is installed. Uninstall that build before replacing it.' }
        $launcher = @($manifest.files | Where-Object { $_.path -eq 'launch.ps1' })[0]
        if ($launcher.sha256 -ne (Get-ArcTextHash (Build-ArcLauncher $stock)) -or $manifest.entryHash -ne (Get-ArcTextHash $ArcEntryText)) {
            throw 'Installed launcher ownership record differs from this package.'
        }
        foreach ($f in $manifest.files) {
            # Game and mod configuration, caches, and shader assets can change during play.
            if ($f.path -notin 'larp.exe','launch.ps1' -and [IO.Path]::GetExtension($f.path) -ne '.dll') { continue }
            $file = Get-ArcChild $arc $f.path
            if (![IO.File]::Exists($file)) { throw "Installed runtime file is missing: $file" }
            if ((Get-ArcHash $file) -ne $f.sha256) {
                throw "Installed runtime file was modified: $file"
            }
        }
        if ([IO.File]::Exists($entry)) {
            if ((Get-ArcHash $entry) -ne $manifest.entryHash) { throw "A modified launcher occupies $entry" }
            Write-Host "Arc build already installed in $arc"
            return
        }
        # Interrupted after publishing bin-arc: recreate only the missing entry.
    } elseif (Test-Path -LiteralPath $entry) { throw "A launcher already occupies $entry" }

    $stageName = '.larp-arc-stage-' + [Guid]::NewGuid().ToString('N')
    $stagePath = Get-ArcChild $root $stageName
    $stage = (New-Item -ItemType Directory -Path $stagePath -ErrorAction Stop).FullName
    $entryTmp = [IO.Path]::Combine($stage,$ArcEntryName)
    [IO.File]::WriteAllText($entryTmp,$ArcEntryText,[Text.Encoding]::ASCII)
    if (!(Test-Path -LiteralPath $arc)) {
        $staged = [IO.Path]::Combine($stage,'bin-arc')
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
        $manifest = [ordered]@{ owner=$ArcOwner; entryHash=(Get-ArcHash $entryTmp); files=$files; dirs=$dirs }
        [IO.File]::WriteAllText([IO.Path]::Combine($staged,$ArcMarker), ($manifest | ConvertTo-Json -Depth 5))
        [IO.Directory]::Move($staged,$arc)
    } elseif ((Get-ArcHash $entryTmp) -ne $manifest.entryHash) { throw 'Stored launcher hash differs from this package.' }
    [IO.File]::Move($entryTmp,$entry)
    Write-Host "Installed Arc launcher: $entry"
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
