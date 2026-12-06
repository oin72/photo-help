# Quick facts about a few specific folders (read-only, fast). Run beside the first-time check.
# Changes nothing, deletes nothing, sends nothing. Writes photo-facts.txt on the Desktop and shows it on screen.
# It never opens the inside of E:\Photos (the big album): it only lists the names of the folders directly inside it.
param([switch]$NoPause)
$ErrorActionPreference = 'SilentlyContinue'
$ScriptVersion = '0.3'
$out = New-Object System.Collections.Generic.List[string]
function L($s) { $out.Add([string]$s); Write-Host $s }

$folders = @('C:\Bob Phone Pics', 'C:\Mary Phone Pics', 'E:\New Photos', 'E:\New Photos\Marys Phone', 'E:\Marys Photos Selected')
if ($env:PHOTOFACTS_FOLDERS) { $folders = $env:PHOTOFACTS_FOLDERS -split ';' }
$ext = '.jpg','.jpeg','.png','.heic','.heif','.webp','.gif','.dng','.mp4','.mov','.m4v','.3gp','.avi'
$skipDir = '\AppData\', '\CrossDevice\', '\$RECYCLE.BIN', '\node_modules', '\WindowsImageBackup', '\System Volume Information'

function Fmt($b) { if ($b -ge 1GB) { '{0:N1} GB' -f ($b / 1GB) } elseif ($b -ge 1MB) { '{0:N0} MB' -f ($b / 1MB) } else { '{0:N0} KB' -f ($b / 1KB) } }

# Lists every file under a folder. A folder it cannot open is skipped, not fatal. Shortcuts to other folders are not followed.
function Get-AllFiles($root, $max, $extraSkip) {
  $result = New-Object System.Collections.Generic.List[string]
  $stack = New-Object System.Collections.Generic.Stack[string]
  $stack.Push($root)
  while ($stack.Count -gt 0) {
    $d = $stack.Pop()
    if ($result.Count -ge $max) { break }
    try { foreach ($f in [System.IO.Directory]::GetFiles($d)) { $result.Add($f) } } catch { }
    try {
      foreach ($s in [System.IO.Directory]::GetDirectories($d)) {
        $skip = $false
        foreach ($k in $skipDir) { if (($s + '\') -like "*$k*") { $skip = $true; break } }
        if (-not $skip -and $extraSkip -and ($s + '\') -like $extraSkip) { $skip = $true }
        if ($skip) { continue }
        try { if (([System.IO.File]::GetAttributes($s) -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) { continue } } catch { }
        $stack.Push($s)
      }
    } catch { }
  }
  return , $result
}

function Facts($path) {
  L ''
  L "== $path =="
  if (-not (Test-Path -LiteralPath $path -PathType Container)) { L '  not found'; return }
  $files = Get-AllFiles $path 400000 $null
  if ($files.Count -ge 400000) { L '  (stopped counting at 400,000 files)' }
  $photos = 0; $bytes = 0L; $newest = $null; $oldest = $null; $inis = 0; $orig = 0
  $extCount = @{}; $latest = New-Object System.Collections.Generic.List[object]
  foreach ($f in $files) {
    $name = [System.IO.Path]::GetFileName($f)
    if ($name -ieq '.picasa.ini' -or $name -ieq 'Picasa.ini') { $inis++ }
    if ($f -like '*\.picasaoriginals\*') { $orig++ }
    $e = [System.IO.Path]::GetExtension($f).ToLower()
    if ($ext -notcontains $e) { continue }
    $photos++
    $i = New-Object System.IO.FileInfo($f)
    $bytes += $i.Length
    $d = $i.LastWriteTime
    if (-not $newest -or $d -gt $newest) { $newest = $d }
    if (-not $oldest -or $d -lt $oldest) { $oldest = $d }
    $extCount[$e] = 1 + [int]$extCount[$e]
    if ($latest.Count -lt 5 -or $d -gt $latest[4].D) {
      $latest.Add([pscustomobject]@{ D = $d; F = $f })
      $latest.Sort([System.Comparison[object]] { param($a, $b) $b.D.CompareTo($a.D) })
      if ($latest.Count -gt 5) { $latest.RemoveAt(5) }
    }
  }
  L "  photos and videos: $photos   size: $(Fmt $bytes)   (all files: $($files.Count))"
  if ($newest) { L "  newest file date: $($newest.ToString('yyyy-MM-dd'))   oldest: $($oldest.ToString('yyyy-MM-dd'))" }
  if ($extCount.Count) { L ('  types: ' + (($extCount.GetEnumerator() | Sort-Object Value -Descending | Select-Object -First 5 | ForEach-Object { "$($_.Key) $($_.Value)" }) -join ', ')) }
  L "  Picasa settings files (.picasa.ini): $inis   Picasa originals files: $orig"
  if ($latest.Count) { L '  newest five:'; $latest | ForEach-Object { L "    $($_.D.ToString('yyyy-MM-dd HH:mm'))  $($_.F)" } }
  L '  folders directly inside (newest first):'
  Get-ChildItem -LiteralPath $path -Directory -Force | Sort-Object LastWriteTime -Descending | Select-Object -First 25 | ForEach-Object { L "    $($_.LastWriteTime.ToString('yyyy-MM-dd'))  $($_.Name)" }
}

L "PHOTO FACTS $(Get-Date -Format 'yyyy-MM-dd HH:mm')  (version $ScriptVersion)  $env:COMPUTERNAME"

foreach ($f in $folders) { Facts $f }

# ---- OneDrive Pictures for each user ----
foreach ($u in Get-ChildItem 'C:\Users' -Directory -Force) {
  foreach ($od in Get-ChildItem $u.FullName -Directory -Force -Filter 'OneDrive*') {
    $p = Join-Path $od.FullName 'Pictures'
    if (Test-Path -LiteralPath $p) { Facts $p }
  }
}

# ---- the big album: names only, never opened ----
L ''
L '== E:\Photos: folders directly inside (names and dates only) =='
if (Test-Path 'E:\Photos') {
  Get-ChildItem 'E:\Photos' -Directory -Force | Sort-Object Name | ForEach-Object {
    $ini = Test-Path -LiteralPath (Join-Path $_.FullName '.picasa.ini')
    $or = Test-Path -LiteralPath (Join-Path $_.FullName '.picasaoriginals')
    L ('  {0}  {1}{2}{3}' -f $_.LastWriteTime.ToString('yyyy-MM-dd'), $_.Name, $(if ($ini) { '  [picasa.ini]' }), $(if ($or) { '  [picasa originals]' }))
  }
} else { L '  E:\Photos not found' }

# ---- Windows backup folders on E: (names only) ----
L ''
L '== Backups on E: (top level only) =='
foreach ($b in 'E:\WindowsImageBackup', 'E:\FileHistory') {
  if (Test-Path $b) { Get-ChildItem $b -Directory -Force | ForEach-Object { L "  $b\$($_.Name)   changed $($_.LastWriteTime.ToString('yyyy-MM-dd HH:mm'))" } } else { L "  $b not found" }
}

# ---- Picasa and Phone Link ----
L ''
L '== Picasa and Phone Link =='
$apps = Get-ItemProperty 'HKLM:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*', 'HKLM:\Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*' | Where-Object { $_.DisplayName -match 'Picasa' }
if ($apps) { $apps | ForEach-Object { L "  installed: $($_.DisplayName) $($_.DisplayVersion)" } } else { L '  Picasa not in the installed list' }
foreach ($u in Get-ChildItem 'C:\Users' -Directory -Force) {
  $db = Join-Path $u.FullName 'AppData\Local\Google\Picasa3'
  if (Test-Path $db) { $m = Get-ChildItem $db -Force | Measure-Object Length -Sum; L "  Picasa database for $($u.Name): $($m.Count) files, $(Fmt $m.Sum), changed $((Get-Item $db -Force).LastWriteTime.ToString('yyyy-MM-dd'))" }
}
# Not -AllUsers: that needs administrator rights and stopped the whole run with "Access is denied" (6 Dec 2026).
$pl = $null
try { if (Get-Command Get-AppxPackage -ErrorAction SilentlyContinue) { $pl = Get-AppxPackage -ErrorAction Stop | Where-Object { $_.Name -match 'YourPhone|PhoneLink|CrossDevice' } } } catch { L "  (could not list Windows apps: $($_.Exception.Message.Trim()))" }
if ($pl) { $pl | Select-Object -Unique Name, Version | ForEach-Object { L "  Windows app: $($_.Name) $($_.Version)" } } else { L '  Phone Link app not found' }

# ---- documents that might describe the old workflow (names only) ----
L ''
L '== Documents that might describe the workflow (date, path) =='
$docExt = '.doc', '.docx', '.odt', '.rtf', '.pdf', '.txt'
$hit = 0
foreach ($r in 'C:\Users', 'E:\New Photos', 'E:\Marys Photos Selected', 'C:\Bob Phone Pics', 'C:\Mary Phone Pics') {
  if (-not (Test-Path -LiteralPath $r)) { continue }
  foreach ($f in (Get-AllFiles $r 300000 $null)) {
    $e = [System.IO.Path]::GetExtension($f).ToLower()
    if ($docExt -notcontains $e) { continue }
    $name = [System.IO.Path]::GetFileNameWithoutExtension($f)
    if ($name -match 'photo|picture|workflow|process|picasa|backup|instruction|howto|how to|guide|procedure|sync|phone|download|notes') {
      $hit++; if ($hit -le 60) { L ('  {0}  {1}' -f ([System.IO.File]::GetLastWriteTime($f).ToString('yyyy-MM-dd')), $f) }
    }
  }
}
# E: top level and the album's top level (not inside the folders)
foreach ($r in 'E:\', 'E:\Photos') {
  if (Test-Path $r) { Get-ChildItem $r -File -Force | Where-Object { $docExt -contains $_.Extension.ToLower() } | ForEach-Object { $hit++; if ($hit -le 60) { L ('  {0}  {1}' -f $_.LastWriteTime.ToString('yyyy-MM-dd'), $_.FullName) } } }
}
if ($hit -eq 0) { L '  none with a matching name' } elseif ($hit -gt 60) { L "  ...and $($hit - 60) more" }

# ---- free space ----
L ''
L '== Drives =='
[System.IO.DriveInfo]::GetDrives() | Where-Object { $_.IsReady -and $_.DriveType -ne 'Network' } | ForEach-Object { L ('  {0}  {1}  {2} free of {3}' -f $_.Name, $_.VolumeLabel, (Fmt $_.AvailableFreeSpace), (Fmt $_.TotalSize)) }

$file = Join-Path ([Environment]::GetFolderPath('Desktop')) 'photo-facts.txt'
$out | Set-Content -Path $file -Encoding UTF8
Write-Host ''
Write-Host "Done. Saved as: $file"
if (-not $NoPause) { Read-Host 'Press Enter to close this window' }
