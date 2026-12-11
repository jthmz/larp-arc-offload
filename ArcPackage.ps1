# Internal helpers shared by the three Windows PowerShell 5.1 front doors.
$LarpEditions = @{
    NVIDIA = @{
        Name = 'NVIDIA'
        StockExe = '486050EC3B81A4688138F298DB549116249FFE67E558EEB55B51638903C4115C'
        StockLauncher = 'C872E9D2D4F1FA6C5E4B82ABDDC3EE48DF928258699A9C418159EC27A8093349'
        ArchiveHash = '4B8E5AA91FEB90FF199679624EFEF402DC9864D11773533FC7D075D734873BE7'
        Payload = 'payload\larp.exe'
        Preview2Exe = 'AC95FEF13B94C12D20E7A2B1B1635BC97FDE270C625A36C9BF94197E56CFA0F9'
        Preview4Exe = 'DBB3D78512153D1F4E337295AC98DC9083DB7CDF533F62CC4AC8C61760B83ABA'
    }
    AMD = @{
        Name = 'AMD'
        StockExe = '31DC46A7A7C46732B7B8BCA0A7E2EFE91008FC9C763ECA566B15E85564D41E4B'
        StockLauncher = '56B0A72429835D9C599F827AC9A366633CC299478AB5B810A2D97F9AE4CB809F'
        ArchiveHash = 'E767D83F171E1FBBE5526382F6FC766B973D24FCB01E4C45D59FA1BDEA256F73'
        Payload = 'payload\amd\larp.exe'
        Preview2Exe = '5E1691F68470F09EA82C478971D31C0465906115714311298183B0C9937624C9'
        Preview4Exe = '4E75D17FD2D55E0E85117CAE69E4C645AA8FC13E2C78D44DEAABF3CB73AC22EB'
    }
}
$ArcOwner = 'larp-joe-dash/windows-1.3.0/v1'
$ArcMarker = '.larp-joe-dash-install.json'
$ArcBinName = 'bin-joe-dash'
$ArcEntryName = 'series-x-joe-dash.cmd'
$ArcEntryText = "@echo off`r`n`"%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe`" -NoProfile -ExecutionPolicy Bypass -File `"%~dp0$ArcBinName\launch.ps1`" %*`r`nexit /b %errorlevel%`r`n"

function Get-ArcRoot([string]$Path) {
    if (!$Path) {
        foreach ($name in 'CNF-Larp-Community','LarpCity-JoeDash','LarpCity-Secondary','LarpCity-Arc') {
            $candidate = Join-Path $env:LOCALAPPDATA $name
            if ([IO.File]::Exists((Join-Path $candidate 'bin\larp.exe')) -and [IO.File]::Exists((Join-Path $candidate 'bin\launch.ps1'))) {
                $Path = $candidate
                break
            }
        }
        if (!$Path) {
            Add-Type -AssemblyName System.Windows.Forms
            $dialog = New-Object Windows.Forms.FolderBrowserDialog
            try {
                $dialog.Description = 'Select your Windows NVIDIA or AMD Larp v1.3.0 folder containing bin. For a fresh setup, cancel and use New-Setup.cmd.'
                $dialog.ShowNewFolderButton = $false
                if ($dialog.ShowDialog() -ne 'OK') { throw 'Folder selection cancelled.' }
                $Path = $dialog.SelectedPath
            } finally { $dialog.Dispose() }
        }
    }
    if (!(Test-Path -LiteralPath $Path -PathType Container)) { throw "Larp folder missing: $Path. For a fresh setup, use New-Setup.cmd." }
    $item = Get-Item -LiteralPath $Path -ErrorAction Stop
    if (!($item -is [IO.DirectoryInfo])) { throw "Expected a Larp installation folder: $Path" }
    return $item.FullName
}

function Get-ArcHash([string]$Path) {
    return (Get-FileHash -LiteralPath $Path -Algorithm SHA256 -ErrorAction Stop).Hash
}

function Get-LarpEdition([string]$StockExe, [string]$StockLauncher) {
    $exeHash = Get-ArcHash $StockExe
    $launcherHash = Get-ArcHash $StockLauncher
    foreach ($edition in $LarpEditions.Values) {
        if ($exeHash -eq $edition.StockExe -and $launcherHash -eq $edition.StockLauncher) { return $edition }
    }
    throw 'Choose the original Windows NVIDIA v1.3.0 or AMD v1.3.0-amd installation. The stock binary and launcher must match the same edition.'
}

function Get-ArcTextHash([string]$Text) {
    $sha = [Security.Cryptography.SHA256]::Create()
    try { return [BitConverter]::ToString($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($Text))).Replace('-','') }
    finally { $sha.Dispose() }
}

# Resolve beneath an existing root; never follow a directory junction or symlink
# in the installation data. Also catches junctions introduced after installation.
function Get-ArcChild([string]$Root, [string]$Relative) {
    $path = $Root
    foreach ($part in ($Relative -split '[\\/]')) {
        if (!$part -or $part -eq '.' -or $part -eq '..' -or $part.IndexOfAny([IO.Path]::GetInvalidFileNameChars()) -ge 0 -or $part -match '[. ]$') {
            throw "Invalid relative installation path: $Relative"
        }
        $path = [IO.Path]::Combine($path, $part)
        $item = Get-Item -LiteralPath $path -Force -ErrorAction SilentlyContinue
        if ($item -and ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
            throw "Unexpected link or junction: $path"
        }
    }
    return $path
}

function Get-ArcManifest([string]$ArcDir) {
    $file = Get-ArcChild $ArcDir $ArcMarker
    if (![IO.File]::Exists($file)) { throw "Cannot identify ownership of $ArcDir. Move it aside before retrying." }
    $m = [IO.File]::ReadAllText($file) | ConvertFrom-Json
    if ($m.owner -cne $ArcOwner -or $m.edition -notin 'NVIDIA','AMD' -or $m.entryHash -notmatch '^[a-f0-9]{64}$' -or !$m.files -or $m.files.Count -gt 10000) {
        throw "Invalid secondary GPU installation record: $file"
    }
    $seen = @{}
    foreach ($f in $m.files) {
        $null = Get-ArcChild $ArcDir $f.path
        if ($seen.ContainsKey($f.path) -or $f.path -eq $ArcMarker -or $f.sha256 -notmatch '^[a-f0-9]{64}$') {
            throw "Invalid ownership record for $($f.path)"
        }
        $seen[$f.path] = $true
    }
    if (!$seen.ContainsKey('larp.exe') -or !$seen.ContainsKey('launch.ps1')) { throw "Incomplete ownership record: $file" }
    return $m
}

function Enter-ArcLock([string]$Root) {
    $sha = [Security.Cryptography.SHA256]::Create()
    try { $id = [BitConverter]::ToString($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($Root.ToUpperInvariant()))).Replace('-','') }
    finally { $sha.Dispose() }
    $mutex = [Threading.Mutex]::new($false, "Local\LarpJoeDashPackage-$id")
    try {
        if (!$mutex.WaitOne(0)) { throw 'Another secondary GPU install or uninstall is in progress.' }
    } catch [Threading.AbandonedMutexException] {
        # Ownership transfers to this process after the previous holder exits.
    } catch { $mutex.Dispose(); throw }
    return $mutex
}
