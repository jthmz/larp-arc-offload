#requires -Version 5.1
[CmdletBinding()]
param(
    [ValidateSet('NVIDIA', 'AMD')][string]$Edition = 'NVIDIA',
    [switch]$PrepareOnly
)

$ErrorActionPreference = 'Stop'
$base = Join-Path $PSScriptRoot '.build'
$pinFile = 'UPSTREAM.txt'
if ($Edition -eq 'AMD') {
    $base = Join-Path $base 'amd'
    $pinFile = 'UPSTREAM-AMD.txt'
}
$pin = Get-Content -LiteralPath (Join-Path $PSScriptRoot $pinFile) -Raw | ConvertFrom-StringData
if ($pin.Commit -cnotmatch '^[0-9a-f]{40}$') { throw "Invalid upstream commit in $pinFile." }
$patch = (Get-Item -LiteralPath (Join-Path $PSScriptRoot $pin.Patch)).FullName
$patchHash = (Get-FileHash -LiteralPath $patch -Algorithm SHA256).Hash.ToLowerInvariant()
# Keep the checkout path short for Windows tools. The complete expected Git
# tree is independently verified on every run, including when reusing a path.
$source = Join-Path $base ("source/" + $patchHash.Substring(0,16))
$target = Join-Path $base 'target'

function Invoke-SourceGit([string[]]$Arguments) {
    & git.exe -C $source @Arguments
    if ($LASTEXITCODE -ne 0) { throw "git $($Arguments -join ' ') failed ($LASTEXITCODE)." }
}

# Derive the expected patched tree independently of any files in the checkout.
function Get-PatchedTree {
    $previous = $env:GIT_INDEX_FILE
    $index = Join-Path $source ('.git/temp-index-' + [Guid]::NewGuid().ToString('N'))
    try {
        $env:GIT_INDEX_FILE = $index
        Invoke-SourceGit @('read-tree', $pin.Commit)
        Invoke-SourceGit @('apply', '--cached', '--whitespace=nowarn', $patch)
        Invoke-SourceGit @('write-tree')
    } finally {
        $env:GIT_INDEX_FILE = $previous
        if ([IO.File]::Exists($index)) { [IO.File]::Delete($index) }
    }
}

function Get-PublicRustFlags {
    # Match Cargo's precedence and its space-separated RUSTFLAGS format. The
    # encoded form preserves paths containing spaces as single rustc arguments.
    if ($null -ne $env:CARGO_ENCODED_RUSTFLAGS) {
        if ($env:CARGO_ENCODED_RUSTFLAGS.Length) { $env:CARGO_ENCODED_RUSTFLAGS -split [char]31 }
    } elseif ($env:RUSTFLAGS) {
        $env:RUSTFLAGS -split ' ' | Where-Object { $_ }
    }
    $roots = [ordered]@{}
    if ($env:USERPROFILE) { $roots[$env:USERPROFILE] = '/builder' }
    $roots[$PSScriptRoot] = '/build'
    foreach ($toolRoot in @(@($env:CARGO_HOME, '/cargo'), @($env:RUSTUP_HOME, '/rustup'))) {
        if (!$toolRoot[0]) { continue }
        $path = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($toolRoot[0])
        # A toolchain under the workspace or profile already has a stable path.
        $covered = $false
        foreach ($root in $roots.Keys) {
            $prefix = $root.TrimEnd('\', '/') + '\'
            if ($path -eq $root -or $path.StartsWith($prefix, [StringComparison]::OrdinalIgnoreCase)) {
                $covered = $true
                break
            }
        }
        if (!$covered) { $roots[$path] = $toolRoot[1] }
    }
    foreach ($root in $roots.Keys) {
        "--remap-path-prefix=$root=$($roots[$root])"
        "--remap-path-prefix=$($root.Replace('\','/'))=$($roots[$root])"
    }
    '-C'
    'link-arg=/PDBALTPATH:%_PDB%'
}

Get-Command git.exe -CommandType Application -ErrorAction Stop | Out-Null
[IO.Directory]::CreateDirectory($source) | Out-Null
if (!(Test-Path -LiteralPath (Join-Path $source '.git') -PathType Container)) {
    if (Get-ChildItem -LiteralPath $source -Force) { throw "Build directory already contains files: $source" }
    Invoke-SourceGit @('init', '--quiet')
    Invoke-SourceGit @('config', 'core.autocrlf', 'false')
    Invoke-SourceGit @('config', 'core.longpaths', 'true')
}
& git.exe -C $source rev-parse --verify --quiet "$($pin.Commit)^{commit}" | Out-Null
if ($LASTEXITCODE -ne 0) {
    Invoke-SourceGit @('fetch', '--depth=1', '--no-tags', $pin.Repository, $pin.Commit) | Out-Host
}
$upstreamTree = Invoke-SourceGit @('rev-parse', '--verify', "$($pin.Commit)^{tree}")
$expectedTree = Get-PatchedTree
$head = & git.exe -C $source rev-parse --verify --quiet HEAD
if ($LASTEXITCODE -ne 0) {
    Invoke-SourceGit @('checkout', '--quiet', '--detach', $pin.Commit)
} elseif ($head -cne $pin.Commit) {
    throw "Unexpected HEAD in $source. Move this private checkout aside and rerun Build.ps1."
}
Invoke-SourceGit @('diff', '--quiet', '--')
if (Invoke-SourceGit @('ls-files', '--others', '--exclude-standard')) {
    throw "Move untracked files out of $source before building."
}
$indexTree = Invoke-SourceGit @('write-tree')
if ($indexTree -ceq $upstreamTree) {
    Invoke-SourceGit @('apply', '--index', '--whitespace=nowarn', $patch)
    $indexTree = Invoke-SourceGit @('write-tree')
}
if ($indexTree -cne $expectedTree) { throw "Checkout contents differ from the pinned source plus patch: $source" }
if ($PrepareOnly) { return [PSCustomObject]@{ Source = $source; Tree = $expectedTree } }

Push-Location -LiteralPath $source
$previousDxc = $env:DXC
$previousEncodedFlags = $env:CARGO_ENCODED_RUSTFLAGS
try {
    foreach ($tool in 'cl.exe', 'link.exe', 'rustc.exe', 'cargo.exe') {
        if (!(Get-Command $tool -CommandType Application -ErrorAction SilentlyContinue)) {
            throw "Missing $tool. Use an x64 Native Tools Command Prompt for VS 2022 with Rust on PATH."
        }
    }
    $requiredRust = (Select-String -Path rust-toolchain.toml -Pattern '^channel\s*=\s*"([^"]+)"').Matches[0].Groups[1].Value
    $rust = & rustc.exe -vV
    if ($LASTEXITCODE -ne 0 -or $rust -cnotcontains "release: $requiredRust" -or
        $rust -cnotcontains 'host: x86_64-pc-windows-msvc') {
        throw "This source needs Rust $requiredRust (x86_64-pc-windows-msvc). Install the pinned toolchain with rustup."
    }
    if (!$env:DXC) {
        $command = Get-Command dxc.exe -CommandType Application -ErrorAction SilentlyContinue
        if ($command) { $env:DXC = $command.Source }
        else {
            $kits = Join-Path ${env:ProgramFiles(x86)} 'Windows Kits/10/bin'
            $sdk = Get-ChildItem -Path (Join-Path $kits '*/x64/dxc.exe') -File -ErrorAction SilentlyContinue |
                Sort-Object { [version]$_.Directory.Parent.Name } -Descending | Select-Object -First 1
            if ($sdk) { $env:DXC = $sdk.FullName }
        }
    }
    if (!$env:DXC -or !(Get-Command $env:DXC -CommandType Application -ErrorAction SilentlyContinue)) {
        throw 'Install the Windows SDK shader compiler or set DXC to the path of dxc.exe.'
    }

    $env:CARGO_ENCODED_RUSTFLAGS = (Get-PublicRustFlags) -join [char]31
    & cargo.exe build --locked --release -p larp --target-dir $target
    if ($LASTEXITCODE -ne 0) { throw "Cargo build failed ($LASTEXITCODE)." }
    $exe = Get-Item -LiteralPath (Join-Path $target 'release/larp.exe')
    Write-Host "Built ${Edition}: $($exe.FullName)"
} finally {
    $env:DXC = $previousDxc
    $env:CARGO_ENCODED_RUSTFLAGS = $previousEncodedFlags
    Pop-Location
}
