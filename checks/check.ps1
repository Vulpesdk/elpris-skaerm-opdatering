#Requires -Version 7.0
<#
.SYNOPSIS
  Checks the files the displays read, before they are published. Throws at the first fault.
.DESCRIPTION
  The displays check the signature themselves. This finds what would leave them without an update, or publish something that
  does not belong here. SignedImage.psm1 is a copy from the project, where it is tested.
.PARAMETER Base
  The commit to compare with: what the displays see now.
#>
param(
  [Parameter(Mandatory)][string]$Base,
  [string]$Folder = (Join-Path $PSScriptRoot '..'),
  # packages/update.yaml in the project
  [string[]]$Trusted = @('e49917544cc3aacfae3b48390e80b7ce2200e7d830d2c5c7f494619c542897be',
                         'ee970185cbf7308139f58ad485a10934d45504529a6b982da473c8385f17313c')
)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'SignedImage.psm1') -Force
$address = 'skaerm.rvso.dev'
$slot = 0x380000  # packages/partitions.csv

function Invoke-Git { $said = git -C $Folder @args; if ($LASTEXITCODE) { throw "git $args failed." }; $said }

$files = @(Invoke-Git ls-files)
$release = '^elpris-skaerm-([0-9]+(?:\.[0-9]+)*)(\.bin|-source\.zip)$'
$other = '^(README\.md|CNAME|OFL-Inter\.txt|\.nojekyll|\.gitattributes|update\.txt|checks/[\w-]+\.psm?1|\.github/workflows/check\.yml)$'
foreach ($file in $files) { if ($file -cnotmatch $release -and $file -cnotmatch $other) { throw "$file does not belong here." } }
if ('CNAME' -notin $files -or (Get-Content "$Folder/CNAME" -Raw).Trim() -cne $address) { throw "CNAME must be $address. The displays have it built in." }

$null = Invoke-Git rev-parse --verify --quiet "$Base^{commit}"
$published = @(Invoke-Git ls-tree --name-only $Base)
$changed = @(Invoke-Git diff --name-only --no-renames --diff-filter=M $Base HEAD | Where-Object { $_ -cmatch $release })
if ($changed) { throw "$($changed -join ', ') has been published and must not change. Raise the version." }

foreach ($file in $files) {
  if ($file -cnotmatch $release) { continue }
  $version = $Matches[1]
  foreach ($part in '.bin', '-source.zip') {
    if ("elpris-skaerm-$version$part" -cnotin $files) { throw "elpris-skaerm-$version$part is missing." }
  }
  if ($file -cnotlike '*.bin') { continue }
  $image = [IO.File]::ReadAllBytes((Resolve-Path "$Folder/$file"))
  if ($image.Length -gt $slot) { throw "$file is too large for the displays." }
  $null = Get-SigningKey $image $Trusted
  if ((Get-ImageVersion $image) -cne $version) { throw "$file is another version inside." }
}

$read = { param($Text) if ($Text -cnotmatch '\Aversion: ([0-9]+(?:\.[0-9]+)*)\nfile: elpris-skaerm-\1\.bin\n?\z') { throw 'update.txt cannot be read by the displays.' }; $Matches[1] }
if ('update.txt' -cnotin $files) {
  if ('update.txt' -cin $published) { throw 'update.txt is gone. The displays need it.' }
  Write-Host 'Nothing has been released yet.'
  return
}
$version = & $read ([IO.File]::ReadAllText((Resolve-Path "$Folder/update.txt")))
if ("elpris-skaerm-$version.bin" -cnotin $files) { throw "elpris-skaerm-$version.bin, which update.txt names, is missing." }
$image = [IO.File]::ReadAllBytes((Resolve-Path "$Folder/elpris-skaerm-$version.bin"))
foreach ($text in "https://$address/", 'update.txt') {
  if (-not (Test-ImageText $image $text)) { throw "The firmware does not look for $text. Displays with it would never find the next version." }
}
if ('update.txt' -cin $published) {
  $before = & $read ((Invoke-Git show "${Base}:update.txt") -join "`n")
  if ($version -cne $before -and -not (Test-NewerVersion $version $before)) { throw "Version $version is older than $before, which the displays may have." }
}
Write-Host "Version $version is ready for the displays."
