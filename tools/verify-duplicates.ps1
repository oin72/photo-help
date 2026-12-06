# Checks, byte for byte, whether the photos in one folder already exist somewhere better.
#   - LOOKS ONLY by default. Nothing is changed, moved or deleted.
#   - Add -Apply to MOVE the verified copies into a holding folder (same drive, so it is instant and reversible). Never deletes.
#   - A photo counts as a copy only if a file of the same size has every byte identical.
#   - Windows backup folders (FileHistory, WindowsImageBackup) never count as the "better" copy.
# Example (look only):
#   powershell -ExecutionPolicy Bypass -File verify-duplicates.ps1 -Check "C:\Users\John\Pictures\_Duplicate Photos - Check or Delete_" -Against "E:\Photos"
# Writes verify-duplicates-<date>.csv and .txt to the Desktop. Slow on a big folder (it reads both copies): leave it running.
param(
  [Parameter(Mandatory = $true)][string]$Check,
  [Parameter(Mandatory = $true)][string[]]$Against,
  [string]$ReportFolder = [Environment]::GetFolderPath('Desktop'),
  [switch]$Apply,
  [string]$HoldingFolder = ''
)
$ErrorActionPreference = 'Stop'
$Skip = '\\(WindowsImageBackup|FileHistory|System Volume Information|\$RECYCLE\.BIN)(\\|$)'

function Full([string]$p) { [IO.Path]::GetFullPath($p).TrimEnd('\') }
$checkRoot = Full $Check
if (-not (Test-Path -LiteralPath $checkRoot -PathType Container)) { throw "Folder not found: $checkRoot" }
$againstRoots = @($Against | ForEach-Object { Full $_ })
foreach ($a in $againstRoots) {
  if (-not (Test-Path -LiteralPath $a -PathType Container)) { throw "Folder not found: $a" }
  if ($checkRoot -eq $a -or $checkRoot.StartsWith($a + '\') -or $a.StartsWith($checkRoot + '\')) { throw "-Check and -Against must be separate folders ($checkRoot, $a)." }
}
if ($Apply -and -not $HoldingFolder) {
  $drive = [IO.Path]::GetPathRoot($checkRoot)
  $HoldingFolder = Join-Path $drive ('Duplicates held for review ' + (Get-Date -Format 'yyyy-MM-dd'))
}

$stamp = Get-Date -Format 'yyyyMMdd-HHmm'
$csv = Join-Path $ReportFolder "verify-duplicates-$stamp.csv"
$txt = Join-Path $ReportFolder "verify-duplicates-$stamp.txt"

Write-Host 'Reading the folders to compare against...'
$bySize = @{}
foreach ($root in $againstRoots) {
  Get-ChildItem -LiteralPath $root -Recurse -File -Force -ErrorAction SilentlyContinue | ForEach-Object {
    if ($_.FullName -match $Skip) { return }
    $k = [string]$_.Length
    if (-not $bySize.ContainsKey($k)) { $bySize[$k] = New-Object System.Collections.ArrayList }
    [void]$bySize[$k].Add($_.FullName)
  }
}
Write-Host ("  {0} sizes of file indexed." -f $bySize.Count)

# Byte comparison in compiled code: a plain PowerShell loop over every byte is far too slow for hundreds of GB.
if (-not ('PhotoCmp' -as [type])) {
  Add-Type -TypeDefinition 'public static class PhotoCmp { public static bool Eq(byte[] a, byte[] b, int n) { for (int i = 0; i < n; i++) { if (a[i] != b[i]) return false; } return true; } }'
}
function Same-Bytes([string]$a, [string]$b) {
  $bufA = New-Object byte[] 1048576; $bufB = New-Object byte[] 1048576
  $fa = [IO.File]::Open($a, 'Open', 'Read', 'ReadWrite'); $fb = [IO.File]::Open($b, 'Open', 'Read', 'ReadWrite')
  try {
    while ($true) {
      $na = $fa.Read($bufA, 0, $bufA.Length)
      $nb = 0
      while ($nb -lt $na) { $r = $fb.Read($bufB, $nb, $na - $nb); if ($r -le 0) { break }; $nb += $r }
      if ($na -ne $nb) { return $false }
      if ($na -eq 0) { return $true }
      if (-not [PhotoCmp]::Eq($bufA, $bufB, $na)) { return $false }
    }
  } finally { $fa.Dispose(); $fb.Dispose() }
}

$files = @(Get-ChildItem -LiteralPath $checkRoot -Recurse -File -Force -ErrorAction SilentlyContinue)
Write-Host ("Checking {0} files in {1}" -f $files.Count, $checkRoot)
'Status,Size,File,IdenticalCopy,Moved' | Set-Content -LiteralPath $csv -Encoding UTF8
$identical = 0; $only = 0; $errors = 0; $moved = 0; $bytesIdentical = [int64]0; $bytesOnly = [int64]0; $i = 0
foreach ($f in $files) {
  $i++
  if ($i % 25 -eq 0) { Write-Progress -Activity 'Comparing photos' -Status "$i of $($files.Count)" -PercentComplete (100 * $i / $files.Count) }
  $status = 'OnlyHere'; $match = ''; $movedTo = ''
  try {
    $cands = $bySize[[string]$f.Length]
    if ($cands -and $f.Length -gt 0) {
      $ordered = @($cands | Sort-Object { if ([IO.Path]::GetFileName($_) -ieq $f.Name) { 0 } else { 1 } })
      foreach ($c in $ordered) {
        if (Same-Bytes $f.FullName $c) { $status = 'Identical'; $match = $c; break }
      }
    }
    if ($status -eq 'Identical' -and $Apply) {
      $rel = $f.FullName.Substring($checkRoot.Length).TrimStart('\')
      $dest = Join-Path $HoldingFolder $rel
      New-Item -ItemType Directory -Force -Path ([IO.Path]::GetDirectoryName($dest)) | Out-Null
      if (Test-Path -LiteralPath $dest) { $dest = $dest + '.' + [Guid]::NewGuid().ToString('N').Substring(0, 6) }
      Move-Item -LiteralPath $f.FullName -Destination $dest
      $movedTo = $dest; $moved++
    }
  } catch { $status = 'Error'; $match = $_.Exception.Message }
  if ($status -eq 'Identical') { $identical++; $bytesIdentical += $f.Length }
  elseif ($status -eq 'OnlyHere') { $only++; $bytesOnly += $f.Length }
  else { $errors++ }
  ('"{0}",{1},"{2}","{3}","{4}"' -f $status, $f.Length, $f.FullName.Replace('"', '""'), $match.Replace('"', '""'), $movedTo.Replace('"', '""')) | Add-Content -LiteralPath $csv -Encoding UTF8
}
Write-Progress -Activity 'Comparing photos' -Completed

$mode = if ($Apply) { 'MOVED the identical copies to ' + $HoldingFolder } else { 'LOOKED ONLY. Nothing was changed.' }
@(
  "Duplicate check  $(Get-Date -Format 'yyyy-MM-dd HH:mm')",
  "Checked folder : $checkRoot",
  "Compared with : $($againstRoots -join '; ')",
  "Mode           : $mode",
  '',
  ("Identical copy exists elsewhere (every byte the same): {0} files, {1:N1} GB" -f $identical, ($bytesIdentical / 1GB)),
  ("NOT found elsewhere (keep these):                      {0} files, {1:N1} GB" -f $only, ($bytesOnly / 1GB)),
  ("Could not be compared (errors):                        {0}" -f $errors),
  ("Moved to the holding folder:                           {0}" -f $moved),
  '',
  "Full list: $csv"
) | Set-Content -LiteralPath $txt -Encoding UTF8
Get-Content -LiteralPath $txt | Write-Host
