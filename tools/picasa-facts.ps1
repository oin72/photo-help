# Where is Picasa's face data? Read-only. Changes nothing, deletes nothing, sends nothing.
# Looks in every user profile for Picasa data folders and contacts.xml, counts the face tags kept
# inside the photo folders (.picasa.ini), and lists the system images on the photo drive.
# With -Backup <folder> it COPIES the Picasa data folders there (the originals stay where they are).
# Writes picasa-facts.txt in -ReportFolder (default: the Desktop) and shows it on screen.
param(
  [string]$UsersRoot = 'C:\Users',
  [string[]]$PhotoFolders = @('E:\Photos', 'E:\Marys Photos Selected', 'E:\New Photos'),
  [string]$ImageFolder = 'E:\WindowsImageBackup',
  [string]$Backup = '',
  [string]$ReportFolder = ''
)
$ErrorActionPreference = 'SilentlyContinue'
if (-not $ReportFolder) { $ReportFolder = [Environment]::GetFolderPath('Desktop') }
$out = New-Object System.Collections.Generic.List[string]
function L($s) { $out.Add([string]$s); Write-Host $s }
function Fmt($b) { if ($b -ge 1GB) { '{0:N1} GB' -f ($b / 1GB) } elseif ($b -ge 1MB) { '{0:N0} MB' -f ($b / 1MB) } else { '{0:N0} KB' -f ($b / 1KB) } }
function Size($p) { $s = (Get-ChildItem -LiteralPath $p -Recurse -File -Force | Measure-Object Length -Sum).Sum; if ($s) { [long]$s } else { 0 } }

L ("PICASA FACTS {0}  {1}" -f (Get-Date -Format 'yyyy-MM-dd HH:mm'), $env:COMPUTERNAME)
L 'Looked only. Nothing was changed.'
L ''

L '== 1. Picasa data in each user profile =='
$found = New-Object System.Collections.Generic.List[string]
$names = 'Google\Picasa3', 'Google\Picasa2', 'Google\Picasa2Albums', 'Google\Picasa'
foreach ($u in (Get-ChildItem -LiteralPath $UsersRoot -Directory -Force)) {
  foreach ($root in 'AppData\Local', 'AppData\Roaming') {
    foreach ($n in $names) {
      $p = Join-Path (Join-Path $u.FullName $root) $n
      if (Test-Path -LiteralPath $p) {
        $found.Add($p)
        $newest = (Get-ChildItem -LiteralPath $p -Recurse -File -Force | Sort-Object LastWriteTime -Descending | Select-Object -First 1)
        L ("  {0}  ({1}, newest change {2})" -f $p, (Fmt (Size $p)), $(if ($newest) { $newest.LastWriteTime.ToString('yyyy-MM-dd HH:mm') } else { 'empty' }))
      }
    }
  }
}
if ($found.Count -eq 0) { L '  none found' }
L ''

L '== 2. contacts.xml (the list of names behind the face tags) =='
$contacts = @()
foreach ($p in $found) { $contacts += Get-ChildItem -LiteralPath $p -Recurse -File -Force -Filter 'contacts*.xml' }
if ($contacts.Count -eq 0) { L '  none found' }
foreach ($c in $contacts) {
  $txt = [System.IO.File]::ReadAllText($c.FullName)
  $n = ([regex]::Matches($txt, '<contact ')).Count
  L ("  {0}  {1} bytes, {2} named people, changed {3}" -f $c.FullName, $c.Length, $n, $c.LastWriteTime.ToString('yyyy-MM-dd HH:mm'))
}
L ''

L '== 3. Face tags kept inside the photo folders (.picasa.ini) =='
foreach ($root in $PhotoFolders) {
  if (-not (Test-Path -LiteralPath $root)) { L ("  {0}: not found" -f $root); continue }
  $ini = @(Get-ChildItem -LiteralPath $root -Recurse -File -Force -Filter '.picasa.ini')
  $withFaces = 0; $tags = 0
  foreach ($f in $ini) {
    $m = ([regex]::Matches([System.IO.File]::ReadAllText($f.FullName), 'faces=')).Count
    if ($m -gt 0) { $withFaces++; $tags += $m }
  }
  L ("  {0}: {1} .picasa.ini files, {2} of them hold face tags ({3} photos with faces)" -f $root, $ini.Count, $withFaces, $tags)
}
L ''

L '== 4. System images on the photo drive (these may hold the OLD Picasa data) =='
if (Test-Path -LiteralPath $ImageFolder) {
  foreach ($v in (Get-ChildItem -LiteralPath $ImageFolder -Recurse -File -Force -Filter '*.vhd*' | Sort-Object LastWriteTime -Descending)) {
    L ("  {0}  {1}  {2}" -f $v.LastWriteTime.ToString('yyyy-MM-dd HH:mm'), (Fmt $v.Length), $v.FullName)
  }
} else { L ("  {0} not found" -f $ImageFolder) }
L ''

if ($Backup) {
  L "== 5. Copying Picasa data to $Backup (originals untouched) =="
  $i = 0
  foreach ($p in $found) {
    $i++
    $leaf = ($p -replace '[:\\]+', '_')
    $dest = Join-Path $Backup $leaf
    New-Item -ItemType Directory -Force -Path $dest | Out-Null
    Copy-Item -LiteralPath $p -Destination $dest -Recurse -Force
    L ("  copied {0} -> {1}" -f $p, $dest)
  }
  if ($i -eq 0) { L '  nothing to copy' }
  L ''
}

if (-not (Test-Path -LiteralPath $ReportFolder)) { New-Item -ItemType Directory -Force -Path $ReportFolder | Out-Null }
$file = Join-Path $ReportFolder 'picasa-facts.txt'
[System.IO.File]::WriteAllLines($file, $out, (New-Object System.Text.UTF8Encoding $true))
Write-Host "Saved: $file"
