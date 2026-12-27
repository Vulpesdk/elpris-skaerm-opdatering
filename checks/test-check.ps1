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
function New-Release([string]$Version, [string]$Inside = $Version, $Key = $keys[0], [string]$Text = "`0https://skaerm.rvso.dev/`0update.txt`0", [int]$Size = 8192) {
  $f = [byte[]]::new($Size)
  $f[0] = 0xE9; $f[1] = 1; $f[23] = 1
  [BitConverter]::GetBytes([uint32]($Size - 32 - 16 - 32)).CopyTo($f, 28)
  [BitConverter]::GetBytes([uint32]2882360370).CopyTo($f, 32)
  [Text.Encoding]::ASCII.GetBytes($Inside).CopyTo($f, 48)
  [Text.Encoding]::ASCII.GetBytes($Text).CopyTo($f, 3000)
  $signature = $Key.SignHash($sha.ComputeHash($f), 'SHA256', [Security.Cryptography.RSASignaturePadding]::Pss)
  [array]::Reverse($signature)
  $block = [byte[]]::new(4096)
  $block[0] = 0xE7; $block[1] = 2
  (Get-KeyPart $Key).CopyTo($block, 36); $signature.CopyTo($block, 812)
  [IO.File]::WriteAllBytes("$dir/elpris-skaerm-$Version.bin", [byte[]]($f + $block))
  [IO.File]::WriteAllText("$dir/elpris-skaerm-$Version-source.zip", 'zip')
  [IO.File]::WriteAllText("$dir/update.txt", "version: $Version`nfile: elpris-skaerm-$Version.bin`n")
}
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
  Test-Case 'the first release' '^Version 1\.0\.1 is ready' { New-Release '1.0.1' }

  New-Release '1.0.9'
  Invoke-Git add --all; Invoke-Git commit --quiet -m first
  $base = Invoke-Git rev-parse HEAD
  Test-Case 'the next release' '^Version 1\.0\.10 is ready' { New-Release '1.0.10' }
  Test-Case 'another text' '^Version 1\.0\.9 is ready' { [IO.File]::WriteAllText("$dir/README.md", 'x') }
  Test-Case 'an older version' '^STOPPED .*older than 1\.0\.9' { New-Release '1.0.2' }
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
  Test-Case 'update.txt that is gone' '^STOPPED update\.txt is gone' { Remove-Item "$dir/update.txt" }
  Test-Case 'a file that does not belong here' '^STOPPED signing\.pem does not belong' { [IO.File]::WriteAllText("$dir/signing.pem", 'x') }
  Test-Case 'another address' '^STOPPED CNAME must be' { [IO.File]::WriteAllText("$dir/CNAME", 'example.com') }
} catch {
  $failed++; Write-Host "FAIL unexpected: $($_.Exception.Message) $($_.ScriptStackTrace)"
} finally { Remove-Item -Recurse -Force $dir -ErrorAction SilentlyContinue }
if ($failed) { Write-Host "test-check: $failed failed"; exit 1 }
Write-Host 'test-check: all passed'
