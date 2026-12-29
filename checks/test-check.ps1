#Requires -Version 7.0
# Tests check.ps1 on made-up releases, signed with keys made for the occasion. Exit 1 on failure.
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$dir = Join-Path ([IO.Path]::GetTempPath()) "check-test-$([guid]::NewGuid().ToString('N').Substring(0, 8))"
$failed = 0
$sha = [Security.Cryptography.SHA256]::Create()
$keys = 1..2 | ForEach-Object { [Security.Cryptography.RSA]::Create(3072) }

function Invoke-Git {
  git -C $dir -c user.name=test -c user.email=test@example.com -c commit.gpgsign=false -c core.autocrlf=false @args
  if ($LASTEXITCODE) { throw "git $args failed." }
}
# The key as it lies in a signature: n, e, R^2 and M'. Only n and e are used
function Get-KeyPart($Key) {
  $public = $Key.ExportParameters($false)
  $part = [byte[]]::new(776)
  [array]::Reverse($public.Modulus); $public.Modulus.CopyTo($part, 0)
  [array]::Reverse($public.Exponent); $public.Exponent.CopyTo($part, 384)
  , $part
}
function New-Source([string]$Version, [string]$File = "elpris-skaerm-$Version/LICENSE", [string]$In = '', [string]$Name = 'elpris-skaerm') {
  $zip = [IO.Compression.ZipArchive]::new([IO.File]::Create("$dir/$In$Name-$Version-source.zip"), 'Create')
  $null = $zip.CreateEntry($File)
  $zip.Dispose()
}
function New-Release([string]$Version, [string]$Inside = $Version, $Key = $keys[0], [string]$Text = "`0https://skaerm.rvso.dev/`0update.txt`0", [int]$Size = 8192,
                     [string]$In = '', [string]$Name = 'elpris-skaerm', [string]$NameInside = $Name) {
  if ($In) { $null = New-Item -ItemType Directory "$dir/$In" -Force }
  $f = [byte[]]::new($Size)
  $f[0] = 0xE9; $f[1] = 1; $f[23] = 1
  [BitConverter]::GetBytes([uint32]($Size - 32 - 16 - 32)).CopyTo($f, 28)
  [BitConverter]::GetBytes([uint32]2882360370).CopyTo($f, 32)
  [Text.Encoding]::ASCII.GetBytes($Inside).CopyTo($f, 48)
  [Text.Encoding]::ASCII.GetBytes($NameInside).CopyTo($f, 80)
  [Text.Encoding]::ASCII.GetBytes($Text).CopyTo($f, 3000)
  $signature = $Key.SignHash($sha.ComputeHash($f), 'SHA256', [Security.Cryptography.RSASignaturePadding]::Pss)
  [array]::Reverse($signature)
  $block = [byte[]]::new(4096)
  $block[0] = 0xE7; $block[1] = 2
  (Get-KeyPart $Key).CopyTo($block, 36); $signature.CopyTo($block, 812)
  [IO.File]::WriteAllBytes("$dir/$In$Name-$Version.bin", [byte[]]($f + $block))
  New-Source $Version -In $In -Name $Name
  [IO.File]::WriteAllText("$dir/${In}update.txt", "version: $Version`nfile: $Name-$Version.bin`n")
}
# What a version puts here for all boards: in their folders, and at the top for displays that only look there
$e1002 = "`0https://skaerm.rvso.dev/e1002/`0update.txt`0"; $e1003 = "`0https://skaerm.rvso.dev/e1003/`0update.txt`0"
function New-Version([string]$Version) {
  New-Release $Version -Text $e1002
  New-Release $Version -Text $e1002 -In 'e1002/'
  New-Release $Version -Text $e1003 -In 'e1003/' -Name 'elpris-skaerm-e1003'
}
function Set-List([string]$Text) { [IO.File]::WriteAllText("$dir/update.txt", $Text) }
# Each case starts from what is published, changes something, and tells what check.ps1 must say
function Test-Case([string]$Name, [string]$Says, [scriptblock]$Change) {
  Invoke-Git checkout --quiet --detach $script:base
  & $Change
  Invoke-Git add --all; Invoke-Git commit --quiet --allow-empty -m test
  $said = try { & "$PSScriptRoot/check.ps1" -Base $script:base -Folder $dir -Trusted $trusted *>&1 | Out-String } catch { "STOPPED $($_.Exception.Message)" }
  if ($said -notmatch $Says) { $script:failed++; Write-Host "FAIL ${Name}: $said" }
}

try {
  $trusted = @([Convert]::ToHexString($sha.ComputeHash((Get-KeyPart $keys[0]))).ToLowerInvariant())
  New-Item -ItemType Directory $dir | Out-Null
  Invoke-Git init --quiet
  [IO.File]::WriteAllText("$dir/CNAME", 'skaerm.rvso.dev')
  Invoke-Git add --all; Invoke-Git commit --quiet -m empty
  $base = Invoke-Git rev-parse HEAD
  Test-Case 'nothing released' '^Nothing has been released' { }
  Test-Case 'a first release without update.txt' '^STOPPED update\.txt is missing' { New-Release '1.0.1'; Remove-Item "$dir/update.txt" }
  Test-Case 'the first release' '^Version 1\.0\.1 is ready' { New-Release '1.0.1' }

  New-Release '1.0.9'
  Invoke-Git add --all; Invoke-Git commit --quiet -m first
  $base = Invoke-Git rev-parse HEAD
  Test-Case 'the next release' '^Version 1\.0\.10 is ready' { New-Release '1.0.10' }
  Test-Case 'another text' '^Version 1\.0\.9 is ready' { [IO.File]::WriteAllText("$dir/README.md", 'x') }
  Test-Case 'an older version' '^STOPPED .*older than 1\.0\.9' { New-Release '1.0.2'; Remove-Item "$dir/elpris-skaerm-1.0.9*" }
  Test-Case 'a release that update.txt does not name' '^STOPPED .*names 1\.0\.9, but 1\.0\.10' { New-Release '1.0.10'; Set-List "version: 1.0.9`nfile: elpris-skaerm-1.0.9.bin`n" }
  Test-Case 'an old release that is cleared away' '^Version 1\.0\.10 is ready' { New-Release '1.0.10'; Remove-Item "$dir/elpris-skaerm-1.0.9*" }
  Test-Case 'a published source that changes' '^STOPPED .*must not change' { New-Source '1.0.9' 'elpris-skaerm-1.0.9/other/LICENSE' }
  Test-Case 'an empty source' '^STOPPED .*source\.zip' { New-Release '1.1'; [IO.File]::WriteAllText("$dir/elpris-skaerm-1.1-source.zip", '') }
  Test-Case 'the source of another version' '^STOPPED .*source\.zip' { New-Release '1.1'; New-Source '1.1' 'elpris-skaerm-1.0/LICENSE' }
  Test-Case 'update.txt with a byte order mark' '^STOPPED update\.txt cannot be read' {
    New-Release '1.1'; [IO.File]::WriteAllText("$dir/update.txt", (Get-Content "$dir/update.txt" -Raw), [Text.UTF8Encoding]::new($true))
  }
  Test-Case 'a published file that changes' '^STOPPED .*must not change' { New-Release '1.0.9' -Text "`0https://skaerm.rvso.dev/`0update.txt`0x" }
  Test-Case 'a key nobody trusts' '^STOPPED The signature is not valid' { New-Release '1.1' -Key $keys[1] }
  Test-Case 'a file that was damaged' '^STOPPED The signature is not valid' {
    New-Release '1.1'; $f = [IO.File]::ReadAllBytes("$dir/elpris-skaerm-1.1.bin"); $f[2000] = 1; [IO.File]::WriteAllBytes("$dir/elpris-skaerm-1.1.bin", $f)
  }
  Test-Case 'another version inside' '^STOPPED .*another version inside' { New-Release '1.1' -Inside '1.2' }
  Test-Case 'a firmware that looks elsewhere' '^STOPPED .*does not look for https' { New-Release '1.1' -Text "`0https://example.com/`0update.txt`0" }
  Test-Case 'a firmware without update.txt' '^STOPPED .*does not look for update' { New-Release '1.1' -Text "`0https://skaerm.rvso.dev/`0" }
  Test-Case 'a firmware that is too large' '^STOPPED .*too large' { New-Release '1.1' -Size 0x380000 }
  Test-Case 'a release without its source' '^STOPPED .*source\.zip is missing' { New-Release '1.1'; Remove-Item "$dir/elpris-skaerm-1.1-source.zip" }
  Test-Case 'a source without its firmware' '^STOPPED .*1\.1\.bin is missing' { New-Release '1.1'; Remove-Item "$dir/elpris-skaerm-1.1.bin" }
  Test-Case 'update.txt that names nothing' '^STOPPED .*names, is missing' { [IO.File]::WriteAllText("$dir/update.txt", "version: 1.1`nfile: elpris-skaerm-1.1.bin`n") }
  Test-Case 'update.txt with another file' '^STOPPED update\.txt cannot be read' { [IO.File]::WriteAllText("$dir/update.txt", "version: 1.1`nfile: elpris-skaerm-1.0.9.bin`n") }
  Test-Case 'update.txt that is gone' '^STOPPED update\.txt is missing' { Remove-Item "$dir/update.txt" }

  # A folder for each board
  Test-Case 'the folder of the E1002, with what is at the top' '^Version 1\.0\.9 is ready' {
    $null = New-Item -ItemType Directory "$dir/e1002"; Copy-Item "$dir/update.txt", "$dir/elpris-skaerm-1.0.9*" "$dir/e1002" }
  Test-Case 'a version for every board' '(?s)^Version 1\.1 is ready.*e1002/.*e1003/' { New-Version '1.1' }
  Test-Case 'a folder nobody looks in' '^STOPPED .*does not belong' { New-Release '1.1' -In 'e1009/' }
  Test-Case 'a firmware that looks in a folder with nothing in it' '^STOPPED .*does not look for' { New-Release '1.1' -Text $e1002 }
  Test-Case 'the E1003 with a firmware that looks in the folder of the E1002' '^STOPPED .*does not look for' { New-Version '1.1'; New-Release '1.1' -Text $e1002 -In 'e1003/' -Name 'elpris-skaerm-e1003' }
  Test-Case 'a file of the E1002 in the folder of the E1003' '^STOPPED .*does not belong' { New-Version '1.1'; Copy-Item "$dir/elpris-skaerm-1.1.bin" "$dir/e1003/" }
  Test-Case 'a file of the E1003 at the top' '^STOPPED .*does not belong' { New-Version '1.1'; Copy-Item "$dir/e1003/elpris-skaerm-e1003-1.1.bin" $dir }
  Test-Case 'the firmware of the E1002 under the name of the E1003' '^STOPPED .*is for elpris-skaerm,' { New-Version '1.1'; New-Release '1.1' -Text $e1003 -In 'e1003/' -Name 'elpris-skaerm-e1003' -NameInside 'elpris-skaerm' }
  Test-Case 'update.txt of the E1002 in the folder of the E1003' '^STOPPED e1003/update\.txt cannot be read' { New-Version '1.1'; Copy-Item "$dir/update.txt" "$dir/e1003/" -Force }
  Test-Case 'the top forgotten' '^STOPPED .*e1002/ has version 1\.1, but the top' { New-Release '1.1' -Text $e1002 -In 'e1002/' }
  Invoke-Git checkout --quiet --detach $base
  New-Version '1.1'
  Invoke-Git add --all; Invoke-Git commit --quiet -m folders
  $good, $base = $base, (Invoke-Git rev-parse HEAD)
  Test-Case 'the next version for every board' '^Version 1\.2 is ready' { New-Version '1.2' }
  Test-Case 'a published file in a folder that changes' '^STOPPED .*must not change' { New-Release '1.1' -Text "${e1003}x" -In 'e1003/' -Name 'elpris-skaerm-e1003' }
  Test-Case 'a folder that is emptied' '^STOPPED e1003/update\.txt is missing' { Remove-Item -Recurse "$dir/e1003" }
  Test-Case 'an older version in a folder' '^STOPPED .*older than 1\.1' { New-Release '1.0.8' -Text $e1003 -In 'e1003/' -Name 'elpris-skaerm-e1003'; Remove-Item "$dir/e1003/*-1.1*" }
  Test-Case 'the top emptied, where a display from a drawer looks' '^STOPPED update\.txt is missing' { Remove-Item "$dir/update.txt", "$dir/*.bin", "$dir/*.zip" }
  $base = $good

  # Published before this check, or past it: it must be possible to repair
  Invoke-Git checkout --quiet --detach $base
  Set-List 'nonsense'
  Invoke-Git add --all; Invoke-Git commit --quiet -m broken
  $good, $base = $base, (Invoke-Git rev-parse HEAD)
  Test-Case 'a repair of update.txt' '^Version 1\.0\.9 is ready' { Invoke-Git checkout --quiet $good -- update.txt }
  $base = $good
  Test-Case 'a file that does not belong here' '^STOPPED signing\.pem does not belong' { [IO.File]::WriteAllText("$dir/signing.pem", 'x') }
  Invoke-Git checkout --quiet --detach $base
  $good, $base = $base, ('0' * 40)
  $said = try { & "$PSScriptRoot/check.ps1" -Base $base -Folder $dir -Trusted $trusted *>&1 | Out-String } catch { "STOPPED $($_.Exception.Message)" }
  if ($said -notmatch '^STOPPED git rev-parse') { $failed++; Write-Host "FAIL a base that does not exist: $said" }
  $base = $good
  Test-Case 'another address' '^STOPPED CNAME must be' { [IO.File]::WriteAllText("$dir/CNAME", 'example.com') }
} catch {
  $failed++; Write-Host "FAIL unexpected: $($_.Exception.Message) $($_.ScriptStackTrace)"
} finally { Remove-Item -Recurse -Force $dir -ErrorAction SilentlyContinue }
if ($failed) { Write-Host "test-check: $failed failed"; exit 1 }
Write-Host 'test-check: all passed'
