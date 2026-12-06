# One run for the remote session. Looks at everything we need, saves one report folder, and (only with -Apply
# and a typed YES) does the agreed safe changes. Never deletes anything.
#
#   LOOK stage (always, changes nothing; the Picasa safe copy only COPIES):
#     system and drives, programs and startup items (Samsung, Phone Link, OneDrive, Syncthing, TeamViewer, Picasa...),
#     photo facts, Picasa facts plus a safe copy of the Picasa data, OneDrive Pictures, the Syncthing landing folder,
#     duplicate batch 1 (16 folders) and the 5 link folders, each compared byte for byte.
#   APPLY stage (only with -Apply, after typing YES):
#     batch 1: identical copies are MOVED to a holding folder on C: (never deleted), only in folders that have nothing unique
#     links: the 5 identical folders are replaced by links (the old copy is kept in the holding folder)
#
# Run it with Picasa closed. The look stage can take 30 to 60 minutes. It keeps going if one step fails.
param(
  [switch]$Apply,
  [switch]$Yes,
  [switch]$SkipDuplicates,
  [switch]$SkipLinks,
  [switch]$SkipPicasaCopy,
  [string]$ReportRoot = [Environment]::GetFolderPath('Desktop'),
  [string]$AlbumRoot = 'E:\Photos',
  [string]$LeftoverRoot = 'C:\Users\John\Pictures\_Duplicate Photos - Check or Delete_',
  [string[]]$Batch1 = @('2016-12-03','2017-03-18','2017-06-23','2017-08-13','2017-02-19','2017-04-03','2017-07-21','2017-08-23','2017-01-17','2017-06-25','2017-07-06','2017-06-30','2017-10-13','2017-02-27','2017-11-11','2019-02'),
  [string]$LinkCopyRoot = 'C:\Users\John\Pictures',
  [string]$LinkOriginalRoot = 'E:\Photos\Photographs 2020 Mary phone',
  [string[]]$LinkFolders = @('2020-09','2020-02','2020-07','2019-09','2020-01'),
  [string]$LandingFolder = 'E:\New Photos\Mary A17 Camera',
  [string]$UsersRoot = 'C:\Users',
  [string]$OneDrivePictures = (Join-Path $env:USERPROFILE 'OneDrive\Pictures'),
  [string]$HoldingFolder = '',
  [string]$ToolsUrl = 'https://oin72.github.io/photo-help/tools'
)
$ErrorActionPreference = 'Continue'
$Batch1 = @($Batch1 | ForEach-Object { $_ -split ',' })
$LinkFolders = @($LinkFolders | ForEach-Object { $_ -split ',' })
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$stamp = Get-Date -Format 'yyyyMMdd-HHmm'
$dir = Join-Path $ReportRoot "remote-run-$stamp"
New-Item -ItemType Directory -Force -Path $dir | Out-Null
if (-not $HoldingFolder) { $HoldingFolder = 'C:\Duplicates held for review ' + (Get-Date -Format 'yyyy-MM-dd') }
$sum = New-Object System.Collections.Generic.List[string]
function L($s) { $sum.Add([string]$s); Write-Host $s }
function Fmt($b) { if ($b -ge 1GB) { '{0:N1} GB' -f ($b / 1GB) } elseif ($b -ge 1MB) { '{0:N0} MB' -f ($b / 1MB) } else { '{0:N0} KB' -f ($b / 1KB) } }
function Stage($name, [scriptblock]$body) {
  $sw = [Diagnostics.Stopwatch]::StartNew()
  L ''; L "=== $name ==="
  try { & $body } catch { L ("  This step failed and was skipped: " + $_.Exception.Message) }
  L ("  ({0:N0} min {1:N0} s)" -f [math]::Floor($sw.Elapsed.TotalMinutes), $sw.Elapsed.Seconds)
}
function Tool($name) {
  $p = Join-Path $here $name
  if (-not (Test-Path -LiteralPath $p)) {
    try { Invoke-WebRequest -UseBasicParsing "$ToolsUrl/$name" -OutFile $p } catch { }
  }
  return $p
}
function Num($text, $pattern) { $m = [regex]::Match($text, $pattern); if ($m.Success) { [int]$m.Groups[1].Value } else { -1 } }

L ("REMOTE RUN {0}  {1}  as {2}" -f (Get-Date -Format 'yyyy-MM-dd HH:mm'), $env:COMPUTERNAME, $env:USERNAME)
L ("Mode: {0}. Reports: {1}" -f $(if ($Apply) { 'LOOK, then APPLY if you type YES' } else { 'LOOK ONLY' }), $dir)
if (Get-Process -Name 'Picasa3', 'PicasaPhotoViewer' -ErrorAction SilentlyContinue) { L 'WARNING: Picasa is running. Close it first. The Picasa safe copy is skipped while it runs.' }

Stage '1. This computer and drives' {
  L ("  Windows: " + [Environment]::OSVersion.VersionString)
  L ("  Signed in: {0}\{1}" -f $env:USERDOMAIN, $env:USERNAME)
  foreach ($d in [IO.DriveInfo]::GetDrives()) {
    if ($d.IsReady -and $d.TotalSize -gt 0) { L ("  {0}  {1} free of {2}  ({3:N0}% free)" -f $d.Name, (Fmt $d.AvailableFreeSpace), (Fmt $d.TotalSize), (100 * $d.AvailableFreeSpace / $d.TotalSize)) }
  }
}

Stage '2. Programs, startup items and services that matter' {
  $pat = 'Samsung|Smart ?Switch|Phone ?Link|YourPhone|Photo Transfer|OneDrive|Syncthing|TeamViewer|Picasa|RoboForm|AnyDesk|Backblaze|Google (Drive|Photos|Chrome Remote)|Quick Share|AirDroid|Dropbox'
  $keys = 'HKLM:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*', 'HKLM:\Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*', 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*'
  $apps = Get-ItemProperty $keys -ErrorAction SilentlyContinue | Where-Object { $_.DisplayName -match $pat } | Sort-Object DisplayName -Unique
  L '  Installed programs:'
  if (-not $apps) { L '    none of the listed names found' }
  foreach ($a in $apps) { L ("    {0}  {1}" -f $a.DisplayName, $a.DisplayVersion) }
  $appx = @(); if (Get-Command Get-AppxPackage -ErrorAction SilentlyContinue) { $appx = Get-AppxPackage -ErrorAction SilentlyContinue | Where-Object { $_.Name -match $pat } }
  foreach ($a in $appx) { L ("    (Store app) {0}  {1}" -f $a.Name, $a.Version) }
  L '  Start with Windows:'
  $startup = @(); if (Get-Command Get-CimInstance -ErrorAction SilentlyContinue) { $startup = Get-CimInstance Win32_StartupCommand -ErrorAction SilentlyContinue | Where-Object { $_.Name -match $pat -or $_.Command -match $pat } }
  if (-not $startup) { L '    none of the listed names' }
  foreach ($s in $startup) { L ("    {0}  ->  {1}" -f $s.Name, $s.Command) }
  L '  Running now:'
  $procs = Get-Process -ErrorAction SilentlyContinue | Where-Object { $_.ProcessName -match $pat } | Select-Object -ExpandProperty ProcessName -Unique
  if ($procs) { L ("    " + ($procs -join ', ')) } else { L '    none of the listed names' }
  L '  Services:'
  $svc = Get-Service -ErrorAction SilentlyContinue | Where-Object { $_.Name -match $pat -or $_.DisplayName -match $pat }
  if (-not $svc) { L '    none of the listed names' }
  foreach ($s in $svc) { L ("    {0}  {1}  ({2})" -f $s.DisplayName, $s.Status, $s.StartType) }
  $sm = Join-Path $env:USERPROFILE 'Documents\Samsung\SmartSwitch'
  if (Test-Path -LiteralPath $sm) {
    $bytes = (Get-ChildItem -LiteralPath $sm -Recurse -File -Force -ErrorAction SilentlyContinue | Measure-Object Length -Sum).Sum
    L ("  Smart Switch backups folder exists: {0}  ({1})  KEEP it until the A12 is dealt with" -f $sm, (Fmt ([long]$bytes)))
  }
}

Stage '3. Photo facts (newest photos in each folder)' {
  $s = Tool 'photo-facts.ps1'
  & $s -NoPause | Out-Null
  $f = Join-Path ([Environment]::GetFolderPath('Desktop')) 'photo-facts.txt'
  if (Test-Path -LiteralPath $f) { Copy-Item -LiteralPath $f -Destination $dir -Force; L "  saved photo-facts.txt in the report folder" }
}

Stage '4. Picasa face data (look, plus a safe COPY if Picasa is closed)' {
  $s = Tool 'picasa-facts.ps1'
  $running = [bool](Get-Process -Name 'Picasa3' -ErrorAction SilentlyContinue)
  if ($running) { & $s -UsersRoot $UsersRoot -ReportFolder $dir | Out-Null; L '  looked only (Picasa is running, so nothing was copied)' }
  elseif ($SkipPicasaCopy) { & $s -UsersRoot $UsersRoot -ReportFolder $dir | Out-Null; L '  looked only (-SkipPicasaCopy: the 10 GB safe copy is not repeated)' }
  else { & $s -UsersRoot $UsersRoot -ReportFolder $dir -Backup (Join-Path $dir 'picasa-safe-copy') | Out-Null; L '  Picasa data copied into picasa-safe-copy in the report folder; originals untouched' }
  L '  see picasa-facts.txt: compare the contacts.xml dates and how many named people each holds'
}

Stage '5. OneDrive Pictures and the Syncthing landing folder' {
  if (Test-Path -LiteralPath $OneDrivePictures) {
    $files = Get-ChildItem -LiteralPath $OneDrivePictures -Recurse -File -Force -ErrorAction SilentlyContinue
    L ("  OneDrive Pictures: {0} files, {1}" -f @($files).Count, (Fmt ([long]($files | Measure-Object Length -Sum).Sum)))
    foreach ($d in (Get-ChildItem -LiteralPath $OneDrivePictures -Directory -Force -ErrorAction SilentlyContinue)) {
      $in = Get-ChildItem -LiteralPath $d.FullName -Recurse -File -Force -ErrorAction SilentlyContinue
      L ("    folder {0}: {1} files, {2}, changed {3}" -f $d.Name, @($in).Count, (Fmt ([long]($in | Measure-Object Length -Sum).Sum)), $d.LastWriteTime.ToString('yyyy-MM-dd'))
    }
  } else { L "  not found: $OneDrivePictures" }
  if (Test-Path -LiteralPath $LandingFolder) {
    $f = Get-ChildItem -LiteralPath $LandingFolder -Recurse -File -Force -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending
    L ("  Syncthing landing folder: {0} files, newest {1}" -f @($f).Count, $(if ($f) { $f[0].LastWriteTime.ToString('yyyy-MM-dd HH:mm') } else { 'none' }))
  } else { L "  Syncthing landing folder not there yet: $LandingFolder (expected until Syncthing is set up; the phone photos so far are in E:\New Photos\Marys Phone)" }
  $mp = 'E:\New Photos\Marys Phone'
  if (Test-Path -LiteralPath $mp) {
    $f = Get-ChildItem -LiteralPath $mp -Recurse -File -Force -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending
    L ("  Phone photos folder (A12 and A17, copied by cable): {0} files, {1}, newest {2}" -f @($f).Count, (Fmt ([long]($f | Measure-Object Length -Sum).Sum)), $(if ($f) { $f[0].LastWriteTime.ToString('yyyy-MM-dd HH:mm') } else { 'none' }))
  } else { L "  not found: $mp" }
}

$script:safe1 = @(); $script:safeLinks = @()
if (-not $SkipDuplicates) {
  Stage '6. Duplicate batch 1: look, byte for byte' {
    $v = Tool 'verify-duplicates.ps1'
    foreach ($n in $Batch1) {
      $p = Join-Path $LeftoverRoot $n
      if (-not (Test-Path -LiteralPath $p)) { L ("  {0}: not found (already moved?)" -f $n); continue }
      try { & $v -Check $p -Against $AlbumRoot -ReportFolder $dir *> $null } catch { L ("  {0}: failed: {1}" -f $n, $_.Exception.Message); continue }
      $t = Get-ChildItem -LiteralPath $dir -Filter 'verify-duplicates-*.txt' | Sort-Object LastWriteTime -Descending | Select-Object -First 1
      $txt = [IO.File]::ReadAllText($t.FullName)
      $same = Num $txt 'every byte the same\):\s+(\d+) files'; $only = Num $txt 'keep these\):\s+(\d+) files'; $err = Num $txt 'errors\):\s+(\d+)'
      $ok = ($same -ge 0 -and $only -eq 0 -and $err -eq 0)
      if ($ok) { $script:safe1 += $n }
      L ("  {0}: {1} identical, {2} only here, {3} errors  -> {4}" -f $n, $same, $only, $err, $(if ($ok) { 'SAFE' } else { 'NOT moved: keep' }))
    }
  }
  Stage '7. The 5 link folders: look' {
    if ($SkipLinks) { L '  skipped (-SkipLinks)'; return }
    $r = Tool 'replace-with-link.ps1'
    foreach ($n in $LinkFolders) {
      $c = Join-Path $LinkCopyRoot $n; $o = Join-Path $LinkOriginalRoot $n
      if (-not (Test-Path -LiteralPath $c)) { L ("  {0}: not found (already linked?)" -f $n); continue }
      $res = (& $r -Copy $c -Original $o -ReportFolder $dir *>&1 | Out-String)
      $ok = $res -match 'SAFE:'
      if ($ok) { $script:safeLinks += $n }
      L ("  {0}: {1}" -f $n, $(if ($ok) { 'SAFE' } else { 'NOT safe: left alone' }))
    }
  }
}

if ($Apply -and -not $SkipDuplicates) {
  Stage '8. APPLY: move identical copies, make links (nothing is deleted)' {
    L ("  Will move batch 1 folders: {0}" -f $(if ($script:safe1) { $script:safe1 -join ', ' } else { 'none' }))
    L ("  Will replace with links:  {0}" -f $(if ($script:safeLinks) { $script:safeLinks -join ', ' } else { 'none' }))
    L ("  Old copies go to: {0}" -f $HoldingFolder)
    $go = $Yes
    if (-not $go) { $go = ((Read-Host 'Type YES to do this, or just press Enter to stop') -eq 'YES') }
    if (-not $go) { L '  Stopped. Nothing was changed.'; return }
    $v = Tool 'verify-duplicates.ps1'; $r = Tool 'replace-with-link.ps1'
    foreach ($n in $script:safe1) {
      & $v -Check (Join-Path $LeftoverRoot $n) -Against $AlbumRoot -ReportFolder $dir -Apply -HoldingFolder $HoldingFolder *> $null
      L ("  moved {0}" -f $n)
    }
    foreach ($n in $script:safeLinks) {
      & $r -Copy (Join-Path $LinkCopyRoot $n) -Original (Join-Path $LinkOriginalRoot $n) -ReportFolder $dir -HoldingFolder $HoldingFolder -Apply *> $null
      L ("  linked {0}" -f $n)
    }
    L '  Done. Check E:\Photos looks the same, then leave the holding folder until Owen has looked.'
  }
}

L ''
L 'Finished. Send Owen the whole report folder (the summary is remote-run-summary.txt).'
[IO.File]::WriteAllLines((Join-Path $dir 'remote-run-summary.txt'), $sum, (New-Object Text.UTF8Encoding $true))
Write-Host ("Saved: " + (Join-Path $dir 'remote-run-summary.txt'))
