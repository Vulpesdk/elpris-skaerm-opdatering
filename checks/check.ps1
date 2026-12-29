#Requires -Version 7.0
<#
.SYNOPSIS
  Checks the files the displays read, before they are published. Throws at the first fault.
.DESCRIPTION
  The displays check the signature themselves. This finds what would leave them without an update, or publish something that
  does not belong here. Every kind of display has a folder; those with version 1.0.13 or older look at the top. SignedImage.psm1 is a copy from the project, where it is tested.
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

# Where displays look, and which firmware is for them. The top: the E1002 up to version 1.0.13. Its last files must stay there
# also when new versions no longer go there, or a display that has been switched off for long never finds the folder.
$places = [ordered]@{ '' = 'elpris-skaerm'; 'e1002/' = 'elpris-skaerm'; 'e1003/' = 'elpris-skaerm-e1003' }

$files = @(Invoke-Git ls-files)
$release = '^((?:e[0-9]+/)?)(elpris-skaerm(?:-e[0-9]+)?)-([0-9]+(?:\.[0-9]+)*)(\.bin|-source\.zip)$'
$other = '^(README\.md|CNAME|OFL-Inter\.txt|\.nojekyll|\.gitattributes|checks/[\w-]+\.psm?1|\.github/workflows/check\.yml)$'
$lists = @($places.Keys | ForEach-Object { "${_}update.txt" })
foreach ($file in $files) {
  $belongs = $file -cmatch $release ? $places[$Matches[1]] -ceq $Matches[2] : ($file -cmatch $other -or $file -cin $lists)
  if (-not $belongs) { throw "$file does not belong here." }
}
if ('CNAME' -notin $files -or (Get-Content "$Folder/CNAME" -Raw).Trim() -cne $address) { throw "CNAME must be $address. The displays have it built in." }

$null = Invoke-Git rev-parse --verify --quiet "$Base^{commit}"
$published = @(Invoke-Git ls-tree -r --name-only $Base)
$changed = @(Invoke-Git diff --name-only --no-renames --diff-filter=MT $Base HEAD | Where-Object { $_ -cmatch $release })
if ($changed) { throw "$($changed -join ', ') has been published and must not change. Raise the version." }

foreach ($file in $files) {
  if ($file -cnotmatch $release) { continue }
  $place, $program, $version = $Matches[1..3]
  foreach ($part in '.bin', '-source.zip') {
    if ("$place$program-$version$part" -cnotin $files) { throw "$place$program-$version$part is missing." }
  }
  if ($file -clike '*.zip') {
    $zip = try { [IO.Compression.ZipFile]::OpenRead((Resolve-Path "$Folder/$file")) } catch { throw "$file cannot be opened." }
    try { if (-not $zip.GetEntry("elpris-skaerm-$version/LICENSE")) { throw "$file is not the source of version $version." } } finally { $zip.Dispose() }
    continue
  }
  $image = [IO.File]::ReadAllBytes((Resolve-Path "$Folder/$file"))
  if ($image.Length -gt $slot) { throw "$file is too large for the displays." }
  $null = Get-SigningKey $image $Trusted
  if ((Get-ImageVersion $image) -cne $version) { throw "$file is another version inside." }
  if ((Get-ImageName $image) -cne $program) { throw "$file is for $(Get-ImageName $image), not for $program." }
}

$newest = { param($Versions) $top = $null; foreach ($v in $Versions) { if (-not $top -or (Test-NewerVersion $v $top)) { $top = $v } }; $top }
$versions = { param($Names, $Place) foreach ($name in $Names) { if ($name -cmatch $release -and $Matches[1] -ceq $Place -and $Matches[4] -ceq '.bin') { $Matches[3] } } }
$ready = [ordered]@{}
foreach ($place in $places.Keys) {
  $program, $listed = $places[$place], "${place}update.txt"
  $here, $before = (& $newest (& $versions $files $place)), (& $newest (& $versions $published $place))
  if ($listed -cnotin $files) {
    if ($here -or $listed -cin $published) { throw "$listed is missing. The displays need it." }
    continue
  }
  # The bytes as they are: the displays do not skip a byte order mark, as ReadAllText does
  $list = [Text.Encoding]::Latin1.GetString([IO.File]::ReadAllBytes((Resolve-Path "$Folder/$listed")))
  if ($list -cnotmatch "\Aversion: ([0-9]+(?:\.[0-9]+)*)\nfile: $program-\1\.bin\n?\z") { throw "$listed cannot be read by the displays." }
  $version = $Matches[1]
  if ("$place$program-$version.bin" -cnotin $files) { throw "$place$program-$version.bin, which $listed names, is missing." }
  if ($version -cne $here) { throw "$listed names $version, but $here is here too." }
  if ($before -and (Test-NewerVersion $before $version)) { throw "Version $version is older than $before, which the displays may have." }
  $image = [IO.File]::ReadAllBytes((Resolve-Path "$Folder/$place$program-$version.bin"))
  # It must look for the next one where there is something for it
  $good = @($places.Keys | Where-Object { $places[$_] -ceq $program -and "${_}update.txt" -cin $files -and (Test-ImageText $image "https://$address/$_") })
  if (-not $good.Count) { throw "$place$program-$version.bin does not look for https://$address/ or a folder here with firmware for it. Displays with it would never find the next version." }
  if (-not (Test-ImageText $image 'update.txt')) { throw "The firmware does not look for update.txt. Displays with it would never find the next version." }
  $ready[$place] = $version
}
if (-not $ready.Count) {
  Write-Host 'Nothing has been released yet.'
  return
}
# While both are in use. To stop putting new versions at the top, take this out
if ($ready['e1002/'] -and $ready['e1002/'] -cne $ready['']) { throw "e1002/ has version $($ready['e1002/']), but the top, where older displays look, has $($ready[''])." }
Write-Host "Version $($ready['']) is ready for the displays."
foreach ($place in $ready.Keys) { if ($place) { Write-Host "$place has version $($ready[$place])." } }
