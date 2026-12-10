[CmdletBinding()]
param([string]$LarpRoot)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'ArcPackage.ps1')
$root = Get-ArcRoot $LarpRoot
$mutex = Enter-ArcLock $root
try {
    $arc = Get-ArcChild $root 'bin-secondary'
    $entry = Get-ArcChild $root $ArcEntryName
    if (!(Test-Path -LiteralPath $arc)) {
        if (Test-Path -LiteralPath $entry) { throw "The ownership record is missing. Inspect $entry manually." }
        Write-Host 'The secondary GPU build is already uninstalled.'
        return
    }
    $manifest = Get-ArcManifest $arc
    $exe = Get-ArcChild $arc 'larp.exe'
    foreach ($p in @(Get-Process -Name larp -ErrorAction SilentlyContinue)) {
        if ($p.Path -eq $exe) { throw 'Close the running secondary GPU build before uninstalling.' }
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
    Write-Host 'Secondary GPU package uninstalled.'
} finally { $mutex.ReleaseMutex(); $mutex.Dispose() }
