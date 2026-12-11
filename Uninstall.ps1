[CmdletBinding()]
param([string]$LarpRoot)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'ArcPackage.ps1')
$root = Get-ArcRoot $LarpRoot
$mutex = Enter-ArcLock $root
try {
    $arc = Get-ArcChild $root $ArcBinName
    $entry = Get-ArcChild $root $ArcEntryName
    if (!(Test-Path -LiteralPath $arc)) {
        if (Test-Path -LiteralPath $entry) { throw "The ownership record is missing. Inspect $entry manually." }
        Write-Host 'Joe Dash is already uninstalled.'
        return
    }
    $manifest = Get-ArcManifest $arc
    $exe = Get-ArcChild $arc 'larp.exe'
    foreach ($p in @(Get-Process -Name larp -ErrorAction SilentlyContinue)) {
        if ($p.Path -eq $exe) { throw 'Close the running Joe Dash build before uninstalling.' }
    }
    $edition = $LarpEditions[$manifest.edition]
    $binary = @($manifest.files | Where-Object { $_.path -eq 'larp.exe' })[0]
    if ($binary.sha256 -eq $edition.Preview2Exe -and [IO.File]::Exists($exe) -and (Get-ArcHash $exe) -eq $edition.Preview4Exe) {
        throw 'The previous upgrade still needs to record its new executable. Run the new Install.cmd before uninstalling.'
    }
    # Preflight all paths before touching anything. The explicit file list protects
    # added files, and the per-file hashes protect edits to the installed copies.
    $files = @($manifest.files | ForEach-Object {
        [pscustomobject]@{ path=(Get-ArcChild $arc $_.path); hash=$_.sha256 }
    })
    $files += [pscustomobject]@{ path=$entry; hash=$manifest.entryHash }
    $dirs = @($manifest.dirs | Where-Object { $_ } | ForEach-Object { Get-ArcChild $arc $_ } | Sort-Object Length -Descending)
    foreach ($f in $files) {
        if ([IO.File]::Exists($f.path)) {
            if ((Get-ArcHash $f.path) -eq $f.hash) { [IO.File]::Delete($f.path) }
            else { Write-Warning "Preserved modified file: $($f.path)" }
        }
    }
    foreach ($d in $dirs) {
        if ([IO.Directory]::Exists($d) -and !([IO.Directory]::GetFileSystemEntries($d))) { [IO.Directory]::Delete($d,$false) }
    }
    [IO.File]::Delete((Get-ArcChild $arc $ArcMarker))
    if (!([IO.Directory]::GetFileSystemEntries($arc))) { [IO.Directory]::Delete($arc,$false) }
    else { Write-Warning "Additional or modified files remain in $arc" }
    Write-Host 'Joe Dash uninstalled.'
} finally { $mutex.ReleaseMutex(); $mutex.Dispose() }
