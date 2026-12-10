#requires -Version 5.1
[CmdletBinding()]
param()
$ErrorActionPreference = 'Stop'

Add-Type -AssemblyName System.IO.Compression
$builder = Join-Path (Split-Path $PSScriptRoot) 'Build-JoeDashSetup.ps1'
$scratchName = 'Joe Dash QA ' + [guid]::NewGuid().ToString('N')
$parent = [IO.Path]::GetFullPath([IO.Path]::GetTempPath()).TrimEnd('\')
$scratch = [IO.Directory]::CreateDirectory((Join-Path $parent $scratchName)).FullName
$local = [IO.Directory]::CreateDirectory((Join-Path $scratch 'Local Data')).FullName
$programs = [IO.Directory]::CreateDirectory((Join-Path $scratch 'Test Start Menu')).FullName
$exe = Join-Path $scratch 'Joe Dash Setup.exe'
$zip = Join-Path $scratch 'release package.zip'
$run = Join-Path $scratch 'Run fixture.ps1'
$marker = Join-Path $scratch 'runs.txt'
$ps = Join-Path ([Environment]::SystemDirectory) 'WindowsPowerShell\v1.0\powershell.exe'
$encoding = [Text.UTF8Encoding]::new($false)
$fixture = @'
$ErrorActionPreference = 'Stop'
if (($env:PSModulePath -split ';') -contains $env:JOEDASH_QA_FOREIGN_MODULES) {
    throw 'Windows PowerShell inherited the launching shell module search path.'
}
if ((Get-FileHash -LiteralPath $PSCommandPath -Algorithm SHA256).Hash.Length -ne 64) {
    throw 'The Windows PowerShell hashing cmdlet is unavailable.'
}
[IO.File]::AppendAllText($env:JOEDASH_QA_MARKER, 'original ' + [Threading.Thread]::CurrentThread.GetApartmentState() + [Environment]::NewLine)
if ($env:JOEDASH_QA_WAIT -eq '1') {
    $deadline = [DateTime]::UtcNow.AddSeconds(45)
    while (![IO.File]::Exists($env:JOEDASH_QA_MARKER + '.release') -and [DateTime]::UtcNow -lt $deadline) {
        [Threading.Thread]::Sleep(80)
    }
}
if ($env:JOEDASH_QA_CANCEL -eq '1') { exit 1223 }
exit 0
'@

function Assert-True($Condition, [string]$Text) { if (!$Condition) { throw $Text } }
function New-TestPackage([string]$Extra, [int]$Attributes = 0) {
    $stream = [IO.File]::Open($zip, [IO.FileMode]::Create, [IO.FileAccess]::Write)
    $archive = [IO.Compression.ZipArchive]::new($stream, [IO.Compression.ZipArchiveMode]::Create)
    try {
        foreach ($name in @('JoeDash.ps1','nested/fixture.bin',$Extra)) {
            if (!$name) { continue }
            $entry = $archive.CreateEntry($name)
            if ($Extra -and $name -eq $Extra) { $entry.ExternalAttributes = $Attributes }
            $bytes = if ($name -eq 'JoeDash.ps1') { $encoding.GetBytes($fixture) } else { [byte[]](1,2,3,4) }
            $data = $entry.Open()
            try { $data.Write($bytes, 0, $bytes.Length) } finally { $data.Dispose() }
        }
    } finally { $archive.Dispose(); $stream.Dispose() }
}
function Build-Fixture {
    $digest = (Get-FileHash -LiteralPath $zip -Algorithm SHA256).Hash
    $null = & $builder -Archive $zip -ExpectedSha256 $digest -Version '0.3.0-fixture' -OutputFile $exe
}
function Invoke-Fixture([string]$ExpectedError) {
    $messages = & $ps -NoProfile -ExecutionPolicy Bypass -File $run $exe $local $programs
    $code = $LASTEXITCODE
    if ($ExpectedError) {
        Assert-True ($code -ne 0 -and (($messages -join ' ') -like "*$ExpectedError*")) "Expected '$ExpectedError' and got $code, $messages"
    } else { Assert-True ($code -eq 0) "Fixture failed ($code) $messages" }
}
function Count-Runs { return @([IO.File]::ReadAllLines($marker)).Count }

$previousMarker = $env:JOEDASH_QA_MARKER
$previousWait = $env:JOEDASH_QA_WAIT
$previousCancel = $env:JOEDASH_QA_CANCEL
try {
    # Invoke the actual bootstrap with temporary known folders and surface its exceptions to the test.
    [IO.File]::WriteAllText($run, @'
param($Exe,$Local,$Programs)
$ErrorActionPreference = 'Stop'
try {
    $env:JOEDASH_QA_FOREIGN_MODULES = [IO.Path]::Combine($Local, 'Foreign Modules')
    $env:PSModulePath = $env:JOEDASH_QA_FOREIGN_MODULES + ';' + $env:PSModulePath
    $assembly = [Reflection.Assembly]::LoadFile($Exe)
    $method = $assembly.GetType('JoeDashSetup').GetMethod('Run', [Reflection.BindingFlags]'NonPublic,Static')
    $code = $method.Invoke($null, [object[]]@($Local,$Programs))
    exit ([int]$code)
} catch { Write-Output $_.Exception.GetBaseException().Message; exit 1 }
'@, $encoding)
    $env:JOEDASH_QA_MARKER = $marker
    $env:JOEDASH_QA_WAIT = $null
    $env:JOEDASH_QA_CANCEL = $null
    New-TestPackage
    $refused = $false
    try { $null = & $builder -Archive $zip -ExpectedSha256 ('0' * 64) -Version '0.3.0-fixture' -OutputFile $exe }
    catch { $refused = $_.Exception.Message -like '*expected SHA-256*' }
    Assert-True ($refused -and ![IO.File]::Exists($exe)) 'The builder accepted an incorrect ZIP digest.'
    Build-Fixture
    $shell = New-Object -ComObject WScript.Shell
    try {
        $unrelated = Join-Path $programs 'Joe Dash.lnk'
        $existing = $shell.CreateShortcut($unrelated)
        $existing.TargetPath = $ps
        $existing.Save()
        $before = (Get-FileHash -LiteralPath $unrelated).Hash
        Invoke-Fixture
        $linkPath = Join-Path $programs 'Joe Dash (Community).lnk'
        $shortcut = $shell.CreateShortcut($linkPath)
        Assert-True ([IO.File]::Exists($linkPath) -and ((Get-FileHash -LiteralPath ($shortcut.TargetPath)).Hash -eq (Get-FileHash -LiteralPath $exe).Hash)) 'The Start menu shortcut did not point to a verified persistent copy.'
        Assert-True ((Get-FileHash -LiteralPath $unrelated).Hash -eq $before) 'An unrelated Start menu shortcut changed.'
    } finally { [void][Runtime.InteropServices.Marshal]::FinalReleaseComObject($shell) }
    $releases = Join-Path $local 'JoeDash\Releases'
    $cache = @(Get-ChildItem -LiteralPath $releases -Directory)[0].FullName
    $script = Join-Path $cache 'JoeDash.ps1'
    $when = [IO.File]::GetLastWriteTimeUtc($script)
    Invoke-Fixture
    Assert-True ((Count-Runs) -eq 2 -and [IO.File]::GetLastWriteTimeUtc($script) -eq $when) 'A repeat launch failed to reuse the verified cache.'
    [IO.File]::WriteAllText($script, '[IO.File]::AppendAllText($env:JOEDASH_QA_MARKER,"TAMPERED")', $encoding)
    [IO.File]::WriteAllText((Join-Path $cache 'extra.txt'),'keep')
    Invoke-Fixture
    $saved = @(Get-ChildItem -LiteralPath $releases -Directory -Filter '.preserved-*')
    Assert-True ($saved.Count -eq 1 -and [IO.File]::Exists((Join-Path $saved[0].FullName 'extra.txt'))) 'An edited release was not preserved.'
    $env:JOEDASH_QA_CANCEL = '1'
    Invoke-Fixture
    $env:JOEDASH_QA_CANCEL = $null
    $count = Count-Runs
    $env:JOEDASH_QA_WAIT = '1'
    $argsText = '-NoProfile -ExecutionPolicy Bypass -File "{0}" "{1}" "{2}" "{3}"' -f $run,$exe,$local,$programs
    $first = Start-Process -FilePath $ps -ArgumentList $argsText -WindowStyle Hidden -PassThru
    try {
        $env:JOEDASH_QA_WAIT = $null
        $deadline = [DateTime]::UtcNow.AddSeconds(15)
        while ((Count-Runs) -eq $count -and !$first.HasExited -and [DateTime]::UtcNow -lt $deadline) { Start-Sleep -Milliseconds 60 }
        Assert-True ((Count-Runs) -eq ($count + 1)) 'Concurrent-launch fixture did not start.'
        Invoke-Fixture
        [IO.File]::WriteAllText($marker + '.release','done')
        Assert-True ($first.WaitForExit(10000) -and $first.ExitCode -eq 0 -and (Count-Runs) -eq ($count + 1)) 'Two simultaneous starts opened two dashboards.'
    } finally {
        [IO.File]::WriteAllText($marker + '.release','done')
        [void]$first.WaitForExit(10000)
        $first.Dispose()
    }
    $env:JOEDASH_QA_WAIT = $null
    Assert-True ((Count-Runs) -eq 5 -and @([IO.File]::ReadAllLines($marker) | Where-Object { $_ -cne 'original STA' }).Count -eq 0) 'The verified STA fixture was not the only script launched.'
    New-TestPackage '../outside.txt'
    Build-Fixture
    Invoke-Fixture 'Invalid ZIP path'
    New-TestPackage 'not-a-link' -1577123840 # Unix symlink mode 0xA1FF0000.
    Build-Fixture
    Invoke-Fixture 'Unsupported ZIP entry type'
    Write-Output 'Passed hash refusal, STA launch with Windows PowerShell modules, shortcut ownership and retention, cache reuse, tamper recovery, cancellation, single-instance behavior, traversal and symlink rejection.'
} finally {
    $env:JOEDASH_QA_MARKER = $previousMarker
    $env:JOEDASH_QA_WAIT = $previousWait
    $env:JOEDASH_QA_CANCEL = $previousCancel
    if ([IO.Path]::GetDirectoryName($scratch) -eq $parent -and [IO.Path]::GetFileName($scratch) -ceq $scratchName -and
        !([IO.File]::GetAttributes($scratch) -band [IO.FileAttributes]::ReparsePoint)) {
        Remove-Item -LiteralPath $scratch -Recurse -Force
    }
}
