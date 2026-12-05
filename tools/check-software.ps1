# Looks at this PC (read-only) for photo folders, photo sync/backup software and remote-help setup.
# Changes nothing, deletes nothing, never reads passwords. Photos themselves are never copied or sent.
# Writes ONE zip file on the Desktop (summary, full photo listing, error report) and sends it to Owen automatically.
# Any problem it hits is recorded in errors.txt inside the zip, so nothing is lost silently.
$ErrorActionPreference = 'SilentlyContinue'   # keep the screen calm; every error is still saved in $Error and reported
$Error.Clear()

# ---- settings ----
# Upload target: a Backblaze B2 key that can only add files under results/ in one private bucket.
# The real values are put in by publish.sh from private/upload.conf; they are never kept in git.
$B2KeyId = '005ead5c91b42910000000005'
$B2Key = 'K005T78LPNDztRj/yZnJ51Wz4CXoNjU'
$B2BucketId = '0ecadd65dce921cba4220911'
$ScriptVersion = '0.7'
$PhotoExt = '.jpg','.jpeg','.png','.heic','.heif','.webp','.gif','.dng','.cr2','.nef','.arw','.mp4','.mov','.m4v','.3gp','.avi'
$CameraRe = '^(IMG[_-]?\d+|DSCN?[_-]?\d+|PXL_\d{8}_\d+|MVIMG_\d+|VID[_-]?\d+|PANO[_-]?\d+|P\d{7}|\d{8}[_-]\d{6}|Screenshot[_-]|\d{4}-\d{2}-\d{2}[ _]\d{2}[.:]\d{2}[.:]\d{2}|\d{13}$|WP_\d{8}|PHOTO-\d{4}-\d{2}-\d{2}|[A-Za-z]{3,4}_\d{4}$)'
$Skip = '\AppData\','\Windows\','\Program Files','$RECYCLE.BIN','\.stfolder','\WindowsApps\','\node_modules\'

$startTime = Get-Date
$work = Join-Path $env:TEMP ('photo-check-' + (Get-Date -Format 'yyyyMMddHHmmss'))
New-Item -ItemType Directory -Path $work | Out-Null
$out = New-Object System.Collections.Generic.List[string]
$problems = New-Object System.Collections.Generic.List[string]
$steps = New-Object System.Collections.Generic.List[string]
$hashFails = New-Object System.Collections.Generic.List[string]
function Add-Line($s) { $out.Add($s) }
function Say($s) { Write-Host $s }
function Step($n) { $steps.Add(('{0}  {1}' -f (Get-Date -Format 'HH:mm:ss'), $n)) }
function Problem($where, $err) {
  $msg = if ($err -is [System.Management.Automation.ErrorRecord]) { "$($err.Exception.Message)  (line $($err.InvocationInfo.ScriptLineNumber): $(([string]$err.InvocationInfo.Line).Trim()))" } else { [string]$err }
  $problems.Add("[$where] $msg")
}

Say ''
Say 'Photo check. Nothing on this computer is being changed.'
Say 'Please leave this window open. It can take a few minutes.'
Say ''

$roots = New-Object System.Collections.Generic.List[string]
$pinned = New-Object System.Collections.Generic.List[string]
$dirs = @{}
$script:total = 0; $script:totalBytes = 0; $script:cloud = 0; $script:enumErrors = 0
$csvPath = Join-Path $work 'photo-listing.csv'
$apps = @(); $store = @()

function Fmt($b) { if ($b -ge 1GB) { '{0:N1} GB' -f ($b/1GB) } elseif ($b -ge 1MB) { '{0:N0} MB' -f ($b/1MB) } else { '{0:N0} KB' -f ($b/1KB) } }
function Csv($s) { '"' + ([string]$s -replace '"','""') + '"' }
function Short($p) { $p = [string]$p; if ($p.Length -gt 70) { '...' + $p.Substring($p.Length - 67) } else { $p } }
# Network folders (and mapped network drives) are not searched: they are other computers' disks, can take hours, and would repeat photos found on their own drives.
$netLetters = @(); try { $netLetters = @(Get-CimInstance Win32_LogicalDisk -Filter 'DriveType=4' | ForEach-Object { $_.DeviceID.ToUpper() }) } catch { }
function Is-NetworkPath([string]$p) { if ($p.StartsWith('\\')) { return $true }; if ($p.Length -ge 2 -and $p[1] -eq ':') { return ($netLetters -contains $p.Substring(0, 2).ToUpper()) }; return $false }

function Get-QuickHash($path, $size) {
  # Fingerprint = size + SHA-256 of the first and last 64 KB. Enough to spot copies; cheap to read.
  $fs = [System.IO.File]::Open($path, 'Open', 'Read', 'ReadWrite')
  try {
    $n = 65536
    $head = New-Object byte[] ([Math]::Min($n, $size)); $null = $fs.Read($head, 0, $head.Length)
    $tail = New-Object byte[] 0
    if ($size -gt $n) {
      $start = [Math]::Max($n, $size - $n); $fs.Seek($start, 'Begin') | Out-Null
      $tail = New-Object byte[] ($size - $start); $null = $fs.Read($tail, 0, $tail.Length)
    }
    $sha = [System.Security.Cryptography.SHA256]::Create()
    $h = $sha.ComputeHash([byte[]]($head + $tail))
    return "$size`:" + (($h[0..11] | ForEach-Object { $_.ToString('x2') }) -join '')
  } finally { $fs.Dispose() }
}

try {
  $os = Get-CimInstance Win32_OperatingSystem
  Add-Line "PHOTO CHECK  $(Get-Date -Format 'yyyy-MM-dd HH:mm')   (script version $ScriptVersion)"
  Add-Line "Windows: $($os.Caption) $($os.Version)"
  Add-Line "Computer: $env:COMPUTERNAME   User: $env:USERNAME"
  Add-Line ''
  Step 'start'

  # ---- 1. installed programs ----
  Say '1 of 5: looking at installed programs...'
  try {
    $known = [ordered]@{
      'Syncthing'='Syncthing (free wifi sync)'; 'Dropbox'='Dropbox'; 'OneDrive'='Microsoft OneDrive'; 'Google Drive'='Google Drive';
      'Backup and Sync'='Google Backup and Sync (old)'; 'Google Photos'='Google Photos'; 'Phone Link'='Microsoft Phone Link'; 'YourPhone'='Microsoft Phone Link';
      'Samsung'='Samsung (Smart Switch, Flow, Gallery)'; 'Nextcloud'='Nextcloud'; 'Resilio'='Resilio Sync'; 'FolderSync'='FolderSync'; 'iCloud'='iCloud';
      'Backblaze'='Backblaze'; 'rclone'='rclone'; 'Duplicati'='Duplicati'; 'AirDroid'='AirDroid'; 'Pushbullet'='Pushbullet'; 'SyncMate'='SyncMate';
      'MEGAsync'='MEGA'; 'pCloud'='pCloud'; 'Amazon Photos'='Amazon Photos'; 'Immich'='Immich'; 'Windows Photo'='Microsoft Photos'
    }
    $reg = 'HKLM:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*','HKLM:\Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*','HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*'
    $apps = @(Get-ItemProperty $reg | Where-Object { $_.DisplayName } | Select-Object -ExpandProperty DisplayName -Unique | Sort-Object)
    $store = @(Get-AppxPackage | Select-Object -ExpandProperty Name -Unique)
    Add-Line '== Sync or backup software found =='
    $found = 0
    foreach ($k in $known.Keys) {
      $hit = @($apps + $store) | Where-Object { $_ -like "*$k*" } | Select-Object -First 1
      if ($hit) { Add-Line "  FOUND  $($known[$k])  [$hit]"; $found++ }
    }
    if ($found -eq 0) { Add-Line '  none of the usual ones' }
    Add-Line ''
    Add-Line '== Running right now =='
    $run = Get-Process | Where-Object { $p = $_.ProcessName; $known.Keys | Where-Object { $p -like "*$($_ -replace ' ','')*" } } | Select-Object -ExpandProperty ProcessName -Unique
    if ($run) { $run | ForEach-Object { Add-Line "  $_" } } else { Add-Line '  nothing matching' }
    Add-Line ''
    Add-Line '== Starts when the computer starts =='
    Get-CimInstance Win32_StartupCommand | ForEach-Object { Add-Line "  $($_.Name): $($_.Command)" }
    Add-Line ''
    Add-Line '== Scheduled jobs (not Microsoft) =='
    Get-ScheduledTask | Where-Object { $_.TaskPath -notlike '\Microsoft\*' -and $_.State -ne 'Disabled' } | ForEach-Object { Add-Line "  $($_.TaskName)" }
    Add-Line ''
    Add-Line '== Browsers =='
    foreach ($b in 'Google Chrome','Microsoft Edge','Firefox') { if ($apps | Where-Object { $_ -like "*$b*" }) { Add-Line "  $b" } }
    Add-Line ''
  } catch { Problem 'programs' $_ }

  # ---- 1b. existing backups (look only) ----
  try {
    Add-Line '== Backup check: is anything already backing these photos up? =='
    $backupNames = 'Backblaze','iDrive','IDrive','Carbonite','CrashPlan','Acronis','Macrium','EaseUS','Veeam','Cobian','FreeFileSync','SyncBack','Duplicati','Duplicacy','Restic','rclone','Arq','Bvckup','AOMEI','Paragon','Norton','McAfee','Kaspersky','Seagate','Toolkit','WD Backup','WD Discovery','SmartWare','Western Digital','Toshiba','LaCie','Buffalo','SanDisk','Dropbox','Google Drive','Backup and Sync','OneDrive','MEGA','pCloud','Nextcloud','Syncthing','Resilio','Sync.com','Tresorit','Box Drive','SpiderOak','Amazon Photos','Samsung','Backup'
    $hits = @($apps + $store) | Where-Object { $n = $_; $backupNames | Where-Object { $n -like "*$_*" } } | Sort-Object -Unique
    if ($hits) { Add-Line '  Programs with a backup or sync purpose (by name):'; $hits | ForEach-Object { Add-Line "    $_" } } else { Add-Line '  No backup programs found by name.' }

    $svc = @(Get-Service | Where-Object { $_.DisplayName -match 'backup|sync|cloud storage' -or $_.Name -match 'backup|bzservice|fhsvc|syncthing|duplicati|veeam|acronis' } | Where-Object { $_.DisplayName -notmatch 'Microsoft Edge|Sync Host|Windows Backup$|Volume Shadow|Block Level|Offline Files|Sync Share' })
    Add-Line '  Background services that look like backup or sync:'
    if ($svc) { $svc | ForEach-Object { Add-Line "    $($_.DisplayName)  ($($_.Status), $($_.StartType))" } } else { Add-Line '    none' }

    $fh = Get-Service fhsvc -ErrorAction SilentlyContinue
    Add-Line "  Windows File History service: $(if ($fh) { "$($fh.Status), $($fh.StartType)" } else { 'not present' })  (running alone does not prove it is switched on)"
    $pics = [Environment]::GetFolderPath('MyPictures'); $docs = [Environment]::GetFolderPath('MyDocuments')
    Add-Line "  Pictures folder is at: $pics$(if ($pics -like '*OneDrive*') { '   <-- OneDrive is holding the Pictures folder' })"
    Add-Line "  Documents folder is at: $docs$(if ($docs -like '*OneDrive*') { '   <-- OneDrive is holding the Documents folder' })"

    Add-Line '  Backup traces on drives (top-level folders only):'
    $traces = 0
    foreach ($d in [System.IO.DriveInfo]::GetDrives()) {
      if ($d.DriveType -eq 'Network' -or -not $d.IsReady) { continue }
      Get-ChildItem -LiteralPath $d.RootDirectory.FullName -Directory -Force -ErrorAction SilentlyContinue |
        Where-Object { $_.Name -match 'backup|FileHistory|WindowsImageBackup|Acronis|Macrium|Seagate|WD ?Smart|Time ?Machine|Carbonite|iDrive|Duplicati|Veeam|Sync' } |
        ForEach-Object {
          $traces++
          $newest = Get-ChildItem -LiteralPath $_.FullName -Recurse -File -Force -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 1
          Add-Line "    $($_.FullName)   latest file: $(if ($newest) { $newest.LastWriteTime.ToString('yyyy-MM-dd') } else { 'empty' })"
        }
    }
    if ($traces -eq 0) { Add-Line '    none seen' }

    Add-Line '  Scheduled jobs that look like backups:'
    $bt = @(Get-ScheduledTask | Where-Object { $_.TaskPath -notlike '\Microsoft\Windows\*' -and ($_.TaskName -match 'backup|sync|copy|mirror|robocopy|update' -or $_.TaskPath -match 'backup|sync') })
    if ($bt) { foreach ($t in $bt) { $i = $t | Get-ScheduledTaskInfo -ErrorAction SilentlyContinue; Add-Line "    $($t.TaskName)  ($($t.State); last run $(if ($i -and $i.LastRunTime.Year -gt 2000) { $i.LastRunTime.ToString('yyyy-MM-dd') } else { 'never' }))" } } else { Add-Line '    none' }
    Add-Line ''
  } catch { Problem 'backup check' $_ }
  Step 'programs done'

  # ---- 2. Quick Access ----
  Say '2 of 5: looking at your Quick Access folders...'
  Add-Line '== Quick Access (the list on the left in File Explorer) =='
  $qaFolders = New-Object System.Collections.Generic.List[string]
  try {
    $shell = New-Object -ComObject Shell.Application
    $qaNs = $shell.Namespace('shell:::{679f85cb-0220-4080-b29b-5540cc05aab6}')
    $qaItems = @($qaNs.Items())
    Add-Line "  Items Windows lists: $($qaItems.Count)"
    # (We deliberately do not ask each item for its right-click menu: that wakes up other programs' add-ons and prints noise.)
    foreach ($it in $qaItems) {
      $p = [string]$it.Path
      $isDir = $p -and ($p -notmatch '^(shell:|::)') -and (Test-Path -LiteralPath $p -PathType Container)
      $what = if ($isDir) { 'folder' } elseif ($p -and (Test-Path -LiteralPath $p -PathType Leaf)) { 'file' } else { 'not found / special' }
      Add-Line "  [$what] $($it.Name)  ->  $p"
      if ($isDir) { $qaFolders.Add($p) }
    }
  } catch { Problem 'quick access (list)' $_ }
  # Second look: the file Windows keeps behind Quick Access. It also holds folders the list above can miss.
  try {
    $qaStore = Join-Path $env:APPDATA 'Microsoft\Windows\Recent\AutomaticDestinations\f01b4d95cf55d32a.automaticDestinations-ms'
    if (Test-Path -LiteralPath $qaStore) {
      $fsq = [System.IO.File]::Open($qaStore, 'Open', 'Read', 'ReadWrite')
      $bytes = New-Object byte[] $fsq.Length; $null = $fsq.Read($bytes, 0, $bytes.Length); $fsq.Dispose()
      $seen = @{}
      foreach ($off in 0,1) {
        $text = [System.Text.Encoding]::Unicode.GetString($bytes, $off, $bytes.Length - $off - (($bytes.Length - $off) % 2))
        foreach ($m in [regex]::Matches($text, '(?:[A-Za-z]:\\|\\\\[^\\\s\x00-\x1f]+\\)[^\x00-\x1f"<>|?*]{1,240}')) {
          $c = $m.Value
          for ($i = 0; $i -lt 40 -and $c.Length -gt 3; $i++) {
            if (Test-Path -LiteralPath $c -PathType Container) { $seen[$c.TrimEnd('\')] = $true; break }
            $cut = $c.LastIndexOf('\'); if ($cut -lt 3) { break }; $c = $c.Substring(0, $cut)
          }
        }
      }
      Add-Line "  Folders found in the Quick Access store file: $($seen.Count)"
      foreach ($k in ($seen.Keys | Sort-Object)) { Add-Line "    $k"; if ($k -notmatch '^[A-Za-z]:\\(Windows|Program Files)' ) { $qaFolders.Add($k) } }
    } else { Add-Line '  (no Quick Access store file found)' }
  } catch { Problem 'quick access (store file)' $_ }
  Add-Line ''
  Step 'quick access done'

  # ---- 3. remote help ----
  Say '3 of 5: checking remote help...'
  try {
    Add-Line '== Remote help =='
    $edition = (Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion').EditionID
    Add-Line "  Windows edition: $edition  (Core = Home: cannot be connected to with Remote Desktop; Professional can)"
    $qaOk = (Get-AppxPackage -Name '*QuickAssist*') -or (Test-Path "$env:SystemRoot\System32\quickassist.exe")
    Add-Line "  Quick Assist (built in, helper gets a 6-digit code each time): $(if ($qaOk) {'available'} else {'not found'})"
    $ra = (Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\Remote Assistance').fAllowToGetHelp
    Add-Line "  Windows Remote Assistance allowed: $(if ($ra -eq 1) {'yes'} else {'no'})"
    $rd = (Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\Terminal Server').fDenyTSConnections
    Add-Line "  Remote Desktop switched on: $(if ($rd -eq 0) {'yes'} else {'no'})"
    Add-Line ("  Home network address(es): " + ((Get-NetIPAddress -AddressFamily IPv4 | Where-Object { $_.IPAddress -notlike '169.*' -and $_.IPAddress -ne '127.0.0.1' } | ForEach-Object { $_.IPAddress }) -join ', '))
    $wifi = (netsh wlan show interfaces | Select-String '^\s+SSID\s+:' | Select-Object -First 1)
    if ($wifi) { Add-Line ("  Wifi name:" + ($wifi.ToString() -replace '^\s+SSID\s+:', '')) }
    $ts = Get-NetIPAddress -AddressFamily IPv4 | Where-Object { $_.IPAddress -like '100.*' -and $_.InterfaceAlias -like '*Tailscale*' }
    if ($ts) { Add-Line "  Tailscale address: $($ts.IPAddress)" }
    $adId = $null; if (Test-Path "$env:ProgramData\AnyDesk\system.conf") { $adId = (Select-String -Path "$env:ProgramData\AnyDesk\system.conf" -Pattern '^ad\.anynet\.id=(.+)$').Matches.Groups[1].Value }
    if ($adId) { Add-Line "  AnyDesk ID: $adId" }
    $tvId = (Get-ItemProperty 'HKLM:\SOFTWARE\WOW6432Node\TeamViewer').ClientID
    if ($tvId) { Add-Line "  TeamViewer ID: $tvId" }
    foreach ($t in 'Chrome Remote Desktop','RustDesk','AnyDesk','TeamViewer','Tailscale','Splashtop','LogMeIn','ScreenConnect','UltraViewer') {
      if ($apps | Where-Object { $_ -like "*$t*" }) { Add-Line "  Remote tool installed: $t" }
    }
    Add-Line '  (No passwords are read or sent.)'
    Add-Line ''
  } catch { Problem 'remote help' $_ }
  Step 'remote help done'

  # ---- 4. drives and disk space ----
  Say '4 of 5: finding your photo folders...'
  $drives = @()
  try {
    $drives = @([System.IO.DriveInfo]::GetDrives() | Where-Object { $_.IsReady })
    Add-Line '== Drives =='
    foreach ($d in $drives) { Add-Line ("  {0}  {1}  {2}  {3} GB free of {4} GB" -f $d.Name, $d.DriveType, $d.VolumeLabel, [math]::Round($d.TotalFreeSpace/1GB), [math]::Round($d.TotalSize/1GB)) }
    Add-Line ''
  } catch { Problem 'drives' $_ }

  $sysDrive = $env:SystemDrive
  $cand = New-Object System.Collections.Generic.List[string]
  # Quick Access folders count only if they are real folders: not a whole drive, the profile folder or Users.
  foreach ($p in $qaFolders) { $t = $p.TrimEnd('\'); if ($p -notmatch '^[A-Za-z]:\\?$' -and $t -ne $env:USERPROFILE -and $t -ne (Split-Path $env:USERPROFILE)) { $cand.Add($p) } }
  foreach ($p in @([Environment]::GetFolderPath('MyPictures'), $env:OneDrive, [Environment]::GetFolderPath('MyDocuments'), [Environment]::GetFolderPath('Desktop'), (Join-Path $env:USERPROFILE 'Downloads'))) { if ($p) { $cand.Add($p) } }
  foreach ($d in $drives) { if ($d.Name.TrimEnd('\') -ne $sysDrive -and $d.DriveType -ne 'CDRom') { $cand.Add($d.Name) } }
  $skippedNet = New-Object System.Collections.Generic.List[string]
  $includeNet = [bool]$env:PHOTOCHECK_INCLUDE_NETWORK
  $candOk = New-Object System.Collections.Generic.List[string]
  foreach ($c in $cand) { if ((Is-NetworkPath $c) -and -not $includeNet) { if (-not $skippedNet.Contains($c)) { $skippedNet.Add($c) } } elseif ($c) { $candOk.Add($c) } }
  foreach ($c in ($candOk | Where-Object { $_ -and (Test-Path -LiteralPath $_ -PathType Container) } | ForEach-Object { if ($_ -match '^[A-Za-z]:\\$') { $_ } else { $_.TrimEnd('\') } } | Sort-Object { $_.Length })) {
    $inside = $false
    foreach ($r in $roots) { if ($c.Equals($r, 'OrdinalIgnoreCase') -or $c.StartsWith($r.TrimEnd('\') + '\', 'OrdinalIgnoreCase')) { $inside = $true } }
    if (-not $inside) { $roots.Add($c) }
  }
  Add-Line '== Folders searched for photos =='
  foreach ($r in $roots) { Add-Line "  $r$(if ($qaFolders -contains $r) { '   (in Quick Access)' })" }
  if ($skippedNet.Count -gt 0) {
    Add-Line ''
    Add-Line '== Network folders found but NOT searched (other computers, and their photos would be counted twice) =='
    foreach ($n in $skippedNet) { Add-Line "  $n" }
    Add-Line '  (To include them, set the environment variable PHOTOCHECK_INCLUDE_NETWORK=1 and run again.)'
    Say "   Skipping $($skippedNet.Count) network folder(s); they are listed in the report."
  }
  Add-Line ''
  Step 'roots chosen'

  # ---- 5. photos: find every one, then fingerprint each ----
  Say '5 of 5: listing your photos. Two parts: first finding them, then checking each one.'
  Say '         You will see a progress bar with the time left during the second part.'
  Step 'find photos'
  $files = New-Object System.Collections.Generic.List[object]
  $ri = 0
  $script:lastP = [datetime]::UtcNow
  foreach ($root in $roots) {
    $ri++
    Say "   Part 1: looking in $root (folder $ri of $($roots.Count))"
    $enumErr = $null
    Get-ChildItem -LiteralPath $root -Recurse -File -Force -ErrorAction SilentlyContinue -ErrorVariable enumErr | ForEach-Object {
      try {
        $nowT = [datetime]::UtcNow
        if (($nowT - $script:lastP).TotalMilliseconds -ge 400) {
          $script:lastP = $nowT
          Write-Progress -Activity 'Part 1 of 2: finding your photos' -Status ("{0} photos found so far (drive or folder {1} of {2})" -f $files.Count, $ri, $roots.Count) -CurrentOperation ("Looking in: " + (Short $_.DirectoryName)) -PercentComplete -1
        }
        if ($PhotoExt -notcontains $_.Extension.ToLower()) { return }
        $path = $_.FullName
        foreach ($s in $Skip) { if ($path.IndexOf($s, [StringComparison]::OrdinalIgnoreCase) -ge 0) { return } }
        $files.Add([pscustomobject]@{ Path = $path; Size = [int64]$_.Length; Attr = [int]$_.Attributes; Modified = $_.LastWriteTime.ToString('yyyy-MM-dd HH:mm'); Base = $_.BaseName; Dir = $_.DirectoryName })
      } catch { Problem 'photo file (find)' $_ }
    }
    Say "   ...$($files.Count) photos found so far"
    if ($enumErr) {
      $script:enumErrors += @($enumErr).Count
      foreach ($e in (@($enumErr) | Select-Object -First 15)) { Problem "folder not readable ($root)" ([string]$e) }
    }
  }
  Write-Progress -Activity 'Part 1 of 2: finding your photos' -Completed
  Say "   Found $($files.Count) photos and videos."
  Step "found $($files.Count)"

  $sw = New-Object System.IO.StreamWriter($csvPath, $false, (New-Object System.Text.UTF8Encoding($false)))
  try {
    $sw.WriteLine('path,size,modified,hash,cameraName')
    $n = $files.Count; $i = 0
    $t0 = Get-Date; $lastShown = Get-Date '2000-01-01'; $nextMilestone = 10
    foreach ($f in $files) {
      $i++
      try {
        $path = $f.Path; $size = $f.Size
        # OneDrive "online only" files: reading them would download them, so never read those.
        $isCloud = ($f.Attr -band 0x400000) -or ($f.Attr -band 0x40000) -or ($f.Attr -band 0x1000)
        if ($isCloud) { $hash = "cloud-only:$path"; $script:cloud++ }
        else {
          try { $hash = Get-QuickHash $path $size }
          catch { $hash = "unreadable:$path"; if ($hashFails.Count -lt 50) { $hashFails.Add("$path : $($_.Exception.Message)") } }
        }
        $cam = [bool]($f.Base -match $CameraRe)
        $sw.WriteLine((@((Csv $path), $size, (Csv $f.Modified), (Csv $hash), $cam) -join ','))
        $d = $f.Dir
        if (-not $dirs.ContainsKey($d)) { $dirs[$d] = @{ n = 0; bytes = 0; cam = 0 } }
        $dirs[$d].n++; $dirs[$d].bytes += $size; if ($cam) { $dirs[$d].cam++ }
        $script:total++; $script:totalBytes += $size
      } catch { Problem 'photo file (check)' $_ }
      # progress bar and time left (at most twice a second)
      $now = Get-Date
      if (($now - $lastShown).TotalMilliseconds -ge 500 -or $i -eq $n) {
        $lastShown = $now
        $elapsedSec = ($now - $t0).TotalSeconds
        $pct = [int](100 * $i / $n)
        $left = if ($i -ge 20 -and $elapsedSec -gt 5) { [int]($elapsedSec / $i * ($n - $i)) } else { -1 }
        $leftText = if ($left -lt 0) { 'working out the time left...' } elseif ($left -ge 90) { "about $([int][math]::Ceiling($left / 60)) minutes left" } else { "about $left seconds left" }
        Write-Progress -Activity 'Part 2 of 2: checking your photos' -Status ("{0} of {1} photos ({2}%), {3}" -f $i, $n, $pct, $leftText) -CurrentOperation ("Checking: " + (Short $f.Dir)) -PercentComplete $pct -SecondsRemaining $left
        if ($pct -ge $nextMilestone) { Write-Host ("   {0}% done, {1}  (now in {2})" -f $pct, $leftText, (Short $f.Dir)); $nextMilestone = $pct - ($pct % 10) + 10 }
      }
    }
    Write-Progress -Activity 'Part 2 of 2: checking your photos' -Completed
  } finally { $sw.Dispose() }
  Step 'listing done'

  Add-Line '== Photos: totals =='
  Add-Line "  $($script:total) photos and videos, $(Fmt $script:totalBytes)"
  if ($script:cloud -gt 0) { Add-Line "  $($script:cloud) of them are online-only (OneDrive) and were not opened; they are not checked for copies" }
  if ($hashFails.Count -gt 0) { Add-Line "  $($hashFails.Count)+ files could not be read for the copy check (see errors.txt)" }
  if ($script:enumErrors -gt 0) { Add-Line "  $($script:enumErrors) folders or files could not be opened (see errors.txt)" }
  Add-Line '  Full list of every file is in photo-listing.csv (same zip)'
  Add-Line ''
  Add-Line '== Photos: every folder (photos | size | how many still have camera names) =='
  foreach ($k in ($dirs.Keys | Sort-Object)) {
    $d = $dirs[$k]
    Add-Line ("  {0} | {1} | {2} | {3} camera-named" -f $k, $d.n, (Fmt $d.bytes), $d.cam)
  }
} catch { Problem 'FATAL (script stopped early)' $_ }

# ---- error report ----
$elapsed = (Get-Date) - $startTime
$err = New-Object System.Collections.Generic.List[string]
$err.Add("Photo check error report  (script version $ScriptVersion)")
$err.Add("PowerShell $($PSVersionTable.PSVersion)   Windows build $([Environment]::OSVersion.Version)   Elapsed $([int]$elapsed.TotalMinutes) min $($elapsed.Seconds) s")
$err.Add("Steps reached:"); foreach ($s in $steps) { $err.Add("  $s") }
$err.Add('')
$err.Add("Problems the script caught: $($problems.Count)")
foreach ($p in ($problems | Select-Object -First 100)) { $err.Add("  $p") }
$err.Add('')
$err.Add("Files that could not be fingerprinted (first 50):")
foreach ($h in $hashFails) { $err.Add("  $h") }
$err.Add('')
$err.Add("Everything PowerShell recorded as an error: $($Error.Count) (first 80 shown)")
foreach ($e in ($Error | Select-Object -First 80)) {
  $line = if ($e.InvocationInfo) { $e.InvocationInfo.ScriptLineNumber } else { '?' }
  $err.Add(("  line {0}: {1}  | {2} | target: {3}" -f $line, ([string]$e.Exception.Message).Trim(), $e.CategoryInfo.Category, $e.TargetObject))
}
Add-Line ''
Add-Line "== Errors ==  $($problems.Count) caught, $($Error.Count) recorded. Details in errors.txt"

# ---- save and zip ----
$zip = Join-Path ([Environment]::GetFolderPath('Desktop')) 'photo-check-results.zip'
try {
  $txtPath = Join-Path $work 'photo-software-check.txt'
  $errPath = Join-Path $work 'errors.txt'
  ($out -join "`r`n") | Set-Content -Path $txtPath -Encoding UTF8
  ($err -join "`r`n") | Set-Content -Path $errPath -Encoding UTF8
  Remove-Item $zip -Force -ErrorAction SilentlyContinue
  $items = @($txtPath, $errPath); if (Test-Path $csvPath) { $items += $csvPath }
  Compress-Archive -Path $items -DestinationPath $zip -Force -ErrorAction Stop
  Remove-Item $work -Recurse -Force -ErrorAction SilentlyContinue
} catch { Say "Could not make the results file: $($_.Exception.Message)" }

Say ''
Write-Host 'All done. Nothing was changed on this computer.' -ForegroundColor Green
Say 'The results are saved on your Desktop in a file called photo-check-results.'

# ---- upload to Owen's private Backblaze bucket (the key can only ADD files there) ----
$sent = $false; $uploadError = ''
try {
  if (-not (Test-Path $zip)) { throw 'results file was not created' }
  [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
  $basic = [Convert]::ToBase64String([Text.Encoding]::ASCII.GetBytes("${B2KeyId}:${B2Key}"))
  $auth = Invoke-RestMethod -ErrorAction Stop -Method Get -Uri 'https://api.backblazeb2.com/b2api/v2/b2_authorize_account' -Headers @{ Authorization = "Basic $basic" }
  $up = Invoke-RestMethod -ErrorAction Stop -Method Post -Uri "$($auth.apiUrl)/b2api/v2/b2_get_upload_url" -Headers @{ Authorization = $auth.authorizationToken } -Body (@{ bucketId = $B2BucketId } | ConvertTo-Json)
  $name = 'results/' + ($env:COMPUTERNAME -replace '[^A-Za-z0-9_-]','') + '-' + (Get-Date -Format 'yyyyMMdd-HHmmss') + '.zip'
  $sha1 = (Get-FileHash -Algorithm SHA1 -Path $zip).Hash.ToLower()
  $res = Invoke-RestMethod -ErrorAction Stop -Method Post -Uri $up.uploadUrl -InFile $zip -ContentType 'application/zip' -Headers @{
    Authorization = $up.authorizationToken
    'X-Bz-File-Name' = [uri]::EscapeDataString($name)
    'X-Bz-Content-Sha1' = $sha1
  }
  if (-not $res.fileId) { throw 'the server did not confirm the upload' }
  $sent = $true
} catch { $uploadError = $_.Exception.Message }
if ($sent) {
  Write-Host 'The results have been sent to Owen. Thank you! You can close this window.' -ForegroundColor Green
} else {
  try { "Upload failed: $uploadError" | Set-Content -Path (Join-Path ([Environment]::GetFolderPath('Desktop')) 'photo-check-upload-problem.txt') } catch { }
  if (Test-Path $zip) { Start-Process explorer.exe "/select,`"$zip`"" }
  Write-Host 'The results could not be sent just now (maybe no internet).' -ForegroundColor Yellow
  Write-Host 'A window shows the file photo-check-results. Please tell Owen.' -ForegroundColor Yellow
}
Read-Host 'Press Enter to close'
