#requires -Version 5.1
# Use the published preview.2 ZIP, the extracted candidate package, and either an official stock root or its bin directory.
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$PreviousArchive,
    [Parameter(Mandatory)][string]$CandidatePackage,
    [Parameter(Mandatory)][string]$FixtureRoot,
    [Parameter(Mandatory)][ValidateSet('NVIDIA','AMD')][string]$Edition
)
$ErrorActionPreference='Stop'
Add-Type -AssemblyName System.IO.Compression.FileSystem
function Hash([string]$Path) { (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash }
if ((Hash $PreviousArchive) -ne '2C504D7C601C2FA083ED4506CAA9052C74826954B4A53EE571C399DE01AEB453') {
    throw 'Provide the published JoeDash-v0.3.0-preview.2-windows-x64.zip'
}
$candidate=(Get-Item -LiteralPath $CandidatePackage).FullName
$stock=(Get-Item -LiteralPath $FixtureRoot).FullName
if (!(Test-Path -LiteralPath (Join-Path $stock 'launch.ps1'))) {$stock=Join-Path $stock 'bin'}
$payload=if ($Edition -eq 'NVIDIA') {'payload/larp.exe'} else {'payload/amd/larp.exe'}
$previousHash=if ($Edition -eq 'NVIDIA') {'AC95FEF13B94C12D20E7A2B1B1635BC97FDE270C625A36C9BF94197E56CFA0F9'}
    else {'5E1691F68470F09EA82C478971D31C0465906115714311298183B0C9937624C9'}
$currentHash=if ($Edition -eq 'NVIDIA') {'DBB3D78512153D1F4E337295AC98DC9083DB7CDF533F62CC4AC8C61760B83ABA'}
    else {'4E75D17FD2D55E0E85117CAE69E4C645AA8FC13E2C78D44DEAABF3CB73AC22EB'}
if ((Hash (Join-Path $candidate $payload)) -ne $currentHash) {throw "Unexpected $Edition candidate game binary"}
$tempRoot=[IO.Path]::GetFullPath([IO.Path]::GetTempPath()).TrimEnd('\')
$temp=[IO.Directory]::CreateDirectory((Join-Path $tempRoot ('JoeUpgrade-'+[guid]::NewGuid().ToString('N')))).FullName
$previous=Join-Path $temp 'previous'
$root=Join-Path $temp 'Larp [upgrade]'
$bin=Join-Path $root 'bin'
$side=Join-Path $root 'bin-joe-dash'
$game=Join-Path $side 'larp.exe'
$entry=Join-Path $root 'series-x-joe-dash.cmd'
$marker=Join-Path $side '.larp-joe-dash-install.json'
function Get-State([string[]]$Files) {
    foreach ($file in ($Files|Sort-Object)) {
        $item=Get-Item -LiteralPath $file -Force
        [pscustomobject]@{path=$item.FullName;sha256=(Hash $item.FullName);written=$item.LastWriteTimeUtc.Ticks}
    }
}
function Get-Tree {
    $files=@(Get-ChildItem -LiteralPath $root -File -Recurse -Force|ForEach-Object {$_.FullName})
    Get-State $files
}
function Assert-Same($Before,$After,[string]$Case) {
    if ($Before.Count -ne $After.Count -or (Compare-Object $Before $After -Property path,sha256,written)) {
        throw "$Case changed fixture files"
    }
}
function Assert-Refused([string]$Package,[string]$Case) {
    $old=@(Get-Tree)
    $failed=$false
    try {& (Join-Path $Package 'Install.ps1') -LarpRoot $root} catch {$failed=$true}
    if (!$failed) {throw "Expected refusal for $Case"}
    Assert-Same $old @(Get-Tree) $Case
}
function Assert-Upgraded {
    $data=Get-Content -LiteralPath $marker -Raw|ConvertFrom-Json
    $exeRow=@($data.files|Where-Object {$_.path -eq 'larp.exe'})
    if ($data.edition -ne $Edition -or $exeRow.Count -ne 1 -or $exeRow[0].sha256 -ne $currentHash -or (Hash $game) -ne $currentHash) {
        throw 'The new executable and ownership record do not match'
    }
    foreach ($component in 'larp.exe','launch.ps1','fixture-runtime.dll') {
        $r=@($data.files|Where-Object {$_.path -eq $component})
        if ($r.Count -ne 1 -or $r[0].sha256 -ne (Hash (Join-Path $side $component))) {throw "Incorrect ownership for $component"}
    }
    if ($data.entryHash -ne (Hash $entry)) {throw 'Incorrect entry-point ownership'}
}
try {
    [IO.Compression.ZipFile]::ExtractToDirectory((Get-Item -LiteralPath $PreviousArchive).FullName,$previous)
    [void][IO.Directory]::CreateDirectory($bin)
    foreach ($file in 'larp.exe','launch.ps1') {Copy-Item -LiteralPath (Join-Path $stock $file) -Destination $bin}
    [IO.File]::WriteAllText((Join-Path $bin 'fixture-runtime.dll'),'fixture runtime bytes')
    [IO.File]::WriteAllText((Join-Path $bin 'settings.ini'),'stock settings')
    & (Join-Path $previous 'Install.ps1') -LarpRoot $root
    if ((Hash $game) -ne $previousHash) {throw 'Published previous edition was not installed'}
    $oldMarker=[IO.File]::ReadAllBytes($marker)
    $oldMarkerHash=Hash $marker
    $userFiles=@(foreach ($name in 'options.ini','data/fixture/saves/checkpoint.dat','logs/previous.log',
            'bin-joe-dash/settings.ini','bin-joe-dash/mods/extra.dll') {
        $f=Join-Path $root $name
        [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($f))
        [IO.File]::WriteAllText($f,"user content: $name")
        $f
    })
    $stockAndUser=@(Get-State ($userFiles+@((Join-Path $bin 'larp.exe'),(Join-Path $bin 'launch.ps1'),(Join-Path $bin 'fixture-runtime.dll'))))
    foreach ($file in @($game,(Join-Path $side 'launch.ps1'),(Join-Path $side 'fixture-runtime.dll'),$entry)) {
        $saved=Join-Path $temp 'original'
        [IO.File]::Copy($file,$saved,$true)
        try {
            [IO.File]::WriteAllText($file,'modified protected file')
            Assert-Refused $candidate ([IO.Path]::GetFileName($file))
        } finally {[IO.File]::Copy($saved,$file,$true)}
    }
    # The shared read handle permits verification, but Windows must refuse replacing the executable.
    $lock=[IO.File]::Open($game,'Open','Read','Read')
    try {Assert-Refused $candidate 'locked executable'} finally {$lock.Dispose()}
    $bad=Join-Path $temp 'invalid-package'
    $badExe=Join-Path $bad $payload
    [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($badExe))
    foreach ($script in (Get-ChildItem -LiteralPath $candidate -File -Filter '*.ps1')) {
        [IO.File]::Copy($script.FullName,(Join-Path $bad $script.Name))
    }
    [IO.File]::WriteAllText($badExe,'unexpected candidate binary')
    [IO.File]::WriteAllText($badExe+'.sha256',$currentHash)
    Assert-Refused $bad 'payload checksum mismatch'
    # A self-consistent digest must still identify the supported new release binary.
    [IO.File]::WriteAllText($badExe+'.sha256',(Hash $badExe))
    Assert-Refused $bad 'unrecognized candidate payload'
    & (Join-Path $candidate 'Install.ps1') -LarpRoot $root
    Assert-Upgraded
    Assert-Same $stockAndUser @(Get-State $stockAndUser.path) 'upgrade'
    # Start a second genuine .2 upgrade and deny replacement of the final ownership marker.
    [IO.File]::Copy((Join-Path $previous $payload),$game,$true)
    [IO.File]::WriteAllBytes($marker,$oldMarker)
    $markerLock=[IO.File]::Open($marker,'Open','Read','Read')
    try {
        $failed=$false
        try {& (Join-Path $candidate 'Install.ps1') -LarpRoot $root} catch {$failed=$true}
        if (!$failed -or (Hash $game) -ne $currentHash -or (Hash $marker) -ne $oldMarkerHash) {
            throw 'The locked marker did not produce the expected recoverable interrupted state'
        }
        $interrupted=@(Get-Tree)
        $failed=$false
        try {& (Join-Path $candidate 'Uninstall.ps1') -LarpRoot $root} catch {$failed=$true}
        if (!$failed) {throw 'Uninstall accepted an interrupted upgrade'}
        Assert-Same $interrupted @(Get-Tree) 'uninstall during interrupted upgrade'
    } finally {$markerLock.Dispose()}
    & (Join-Path $candidate 'Install.ps1') -LarpRoot $root
    Assert-Upgraded
    Assert-Same $stockAndUser @(Get-State $stockAndUser.path) 'recovery'
    $finished=@(Get-Tree)
    & (Join-Path $candidate 'Install.ps1') -LarpRoot $root
    Assert-Same $finished @(Get-Tree) 'completed retry'
    "Verified $Edition preview.2 upgrade, ownership, preserved files, protected edits, locked image and marker, rejected payloads, interrupted uninstall and retry."
} finally {
    if ([IO.Path]::GetDirectoryName([IO.Path]::GetFullPath($temp)) -eq $tempRoot -and
        [IO.Path]::GetFileName($temp) -match '^JoeUpgrade-[a-f0-9]{32}$') {
        Remove-Item -LiteralPath $temp -Recurse -Force
    }
}
