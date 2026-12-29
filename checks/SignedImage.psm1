# Reads firmware files: the version inside, whether one of the trusted keys has signed it, where it looks for the next one, and
# whether anything secret is in it. Used by release.ps1. The signature check is the same as the display's (ESPHome, ota_signature_esp_idf.cpp).
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$script:Sector = 4096      # the signature lies in a sector of its own after the image, which is filled up to a whole one
$script:BlockSize = 1216   # one signature; there is room for three

<# The version in esp_app_desc_t, which follows the image's two headers #>
function Get-ImageVersion([byte[]]$Image) {
  if ($Image.Length -lt 112 -or $Image[0] -ne 0xE9 -or [BitConverter]::ToUInt32($Image, 32) -ne 2882360370) {  # 0xABCD5432, which PowerShell reads as negative
    throw 'This is not a firmware file for the display.'
  }
  [Text.Encoding]::ASCII.GetString($Image, 48, 32).Split([char]0)[0]
}

<# The name of the program in it, which tells the board (Get-BoardProgram). A display refuses another name than its own #>
function Get-ImageName([byte[]]$Image) {
  $null = Get-ImageVersion $Image
  [Text.Encoding]::ASCII.GetString($Image, 80, 32).Split([char]0)[0]
}

<# What the firmware of a board is called, in it and as a file, and its YAML file. Displays know theirs by it: never change one #>
function Get-BoardProgram([string]$Board) { $Board -eq 'e1002' ? 'elpris-skaerm' : "elpris-skaerm-$Board" }

<# How long the image is, without what fills up the last sector and the signature #>
function Get-ImageLength([byte[]]$Image) {
  $at = 24
  for ($k = 0; $k -lt $Image[1]; $k++) {
    if ($at + 8 -gt $Image.Length) { throw 'The firmware file is cut off.' }
    $at += 8 + [long][BitConverter]::ToUInt32($Image, $at + 4)
  }
  $at = [Math]::Floor(($at + 16) / 16) * 16           # the checksum ends a line of 16 bytes
  if ($Image[23]) { $at += 32 }                       # and SHA-256 after it
  if ($at -gt $Image.Length) { throw 'The firmware file is cut off.' }
  [long]$at
}

<#
.SYNOPSIS
  Returns the digest of the trusted key that has signed the file. Throws if none has.
#>
function Get-SigningKey([byte[]]$File, [string[]]$Trusted) {
  $signed = [long]([Math]::Ceiling((Get-ImageLength $File) / $script:Sector) * $script:Sector)
  if ($File.Length -lt $signed + $script:Sector) { throw 'The firmware file has no signature.' }
  $hash = [Security.Cryptography.SHA256]::Create().ComputeHash($File, 0, $signed)
  $found = $false
  foreach ($k in 0..2) {
    $from = $signed + $k * $script:BlockSize
    if ($File[$from] -ne 0xE7 -or $File[$from + 1] -ne 2) { continue }
    $found = $true
    $digest = [Convert]::ToHexString([Security.Cryptography.SHA256]::Create().ComputeHash($File, $from + 36, 776)).ToLowerInvariant()
    if ($Trusted -notcontains $digest) { continue }
    $reversed = { param($Offset, $Length) $part = [byte[]]$File[($from + $Offset)..($from + $Offset + $Length - 1)]; [array]::Reverse($part); , $part }
    $key = [Security.Cryptography.RSAParameters]::new()
    $key.Modulus = & $reversed 36 384
    $key.Exponent = & $reversed 420 4
    while ($key.Exponent[0] -eq 0) { $key.Exponent = [byte[]]$key.Exponent[1..($key.Exponent.Length - 1)] }
    $rsa = [Security.Cryptography.RSA]::Create($key)
    try {
      $signature = & $reversed 812 384
      if ($rsa.VerifyHash($hash, $signature, [Security.Cryptography.HashAlgorithmName]::SHA256, [Security.Cryptography.RSASignaturePadding]::Pss)) {
        return $digest
      }
    } finally { $rsa.Dispose() }
  }
  if ($found) { throw 'The signature is not valid, or the key is not one the displays trust.' }
  throw 'The firmware file has no signature.'
}

<# The digests in packages/update.yaml #>
function Get-TrustedKey([string]$Yaml) {
  $digests = @([regex]::Matches((Get-Content $Yaml -Raw), '(?m)^\s+- "([0-9a-f]{64})"') | ForEach-Object { $_.Groups[1].Value })
  if (-not $digests) { throw "No trusted keys in $Yaml." }
  $digests
}

<# Where the displays of a board look for new firmware: a folder, always over https #>
function Get-UpdateAddress([string]$Yaml, [string]$Board) {
  $found = [regex]::Matches((Get-Content $Yaml -Raw), '(?m)^  update_address: "([^"\r\n]*)"')
  $address = $found.Count -eq 1 ? $found[0].Groups[1].Value.Replace('${board}', $Board) : ''
  if ($address -cnotmatch '\Ahttps://[A-Za-z0-9.-]+(:[0-9]+)?/([A-Za-z0-9._~-]+/)*\z') {
    throw "update_address in $Yaml must be https://.../, with the slash at the end, but is '$address'. Displays with this firmware would never find the next one."
  }
  $address
}

<# Is this in the firmware as a text of its own, not only as a part of a longer one? #>
function Test-ImageText([byte[]]$Image, [string]$Text) {
  [regex]::IsMatch([Text.Encoding]::Latin1.GetString($Image), '(?<![!-~])' + [regex]::Escape($Text) + '\x00')
}

<# The NAMES of the values in a secrets file whose text is in the firmware file. Never shows a value. #>
function Find-Secret([byte[]]$File, [string]$SecretsFile) {
  $text = [Text.Encoding]::Latin1.GetString($File)
  foreach ($line in [IO.File]::ReadAllLines((Convert-Path -LiteralPath $SecretsFile))) {
    if ($line -notmatch '^\s*([\w-]+)\s*:\s*(.+?)\s*$') { continue }
    $name = $Matches[1]
    $value = $Matches[2]
    if ($value -match '^"((?:[^"\\]|\\.)*)"' -or $value -match "^'((?:[^']|'')*)'") { $value = $Matches[1] }
    else { $value = ($value -replace '\s+#.*$').Trim() }
    if ($value.Length -lt 4) { continue }  # a short word is in every file by chance
    $bytes = [Text.Encoding]::Latin1.GetString([Text.Encoding]::UTF8.GetBytes($value))
    if ($text.Contains($bytes, [StringComparison]::Ordinal)) { $name }
  }
}

function Test-NewerVersion([string]$Candidate, [string]$Than) {
  $a = @($Candidate.Split('.')); $b = @($Than.Split('.'))
  for ($k = 0; $k -lt [Math]::Max($a.Count, $b.Count); $k++) {
    $x = $k -lt $a.Count ? [long]$a[$k] : 0; $y = $k -lt $b.Count ? [long]$b[$k] : 0
    if ($x -ne $y) { return $x -gt $y }
  }
  $false
}

Export-ModuleMember -Function Get-ImageVersion, Get-ImageName, Get-BoardProgram, Get-SigningKey, Get-TrustedKey, Get-UpdateAddress, Test-ImageText, Find-Secret, Test-NewerVersion
