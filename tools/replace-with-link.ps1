# Replaces a folder that is an exact copy of another folder with a link to the original.
#   - LOOKS ONLY by default: it compares every byte and says what it would do.
#   - Add -Apply to do it: the copy is MOVED (not deleted) into a holding folder on the same drive, then a link
#     (a Windows junction) takes its place. Programs see a normal folder, but no photos are stored twice.
#   - Refuses unless EVERY photo in the copy has an identical file (same bytes) in the original.
#   - Refuses if the original holds extra files the copy does not (the link would show them), unless -AllowExtra.
#   - If the link cannot be made, the copy is moved straight back.
# Example (look only):
#   powershell -ExecutionPolicy Bypass -File replace-with-link.ps1 -Copy "C:\Users\John\Pictures\2020-09" -Original "E:\Photos\Photographs 2020 Mary phone\2020-09"
# Undo: delete the link only (rmdir "<copy path>", never rd /s), then move the folder back from the holding folder.
# Do not use inside OneDrive. Writes replace-with-link-<date>.txt to the Desktop.
param(
  [Parameter(Mandatory = $true)][string]$Copy,
  [Parameter(Mandatory = $true)][string]$Original,
  [string]$HoldingFolder = '',
  [string]$ReportFolder = [Environment]::GetFolderPath('Desktop'),
  [switch]$Apply,
  [switch]$AllowExtra
)
$ErrorActionPreference = 'Stop'
function Full([string]$p) { [IO.Path]::GetFullPath($p).TrimEnd('\', '/') }
$copyPath = Full $Copy
$origPath = Full $Original
foreach ($p in @($copyPath, $origPath)) { if (-not (Test-Path -LiteralPath $p -PathType Container)) { throw "Folder not found: $p" } }
$sep = [IO.Path]::DirectorySeparatorChar
if ($copyPath -eq $origPath -or $copyPath.StartsWith($origPath + $sep) -or $origPath.StartsWith($copyPath + $sep)) { throw 'The copy and the original must be separate folders, neither inside the other.' }
foreach ($p in @($copyPath, $origPath)) {
  if ((Get-Item -LiteralPath $p -Force).Attributes -band [IO.FileAttributes]::ReparsePoint) { throw "$p is already a link. Nothing to do." }
}
if ($copyPath -match '\\OneDrive(\\|$)') { throw 'Links inside OneDrive are not supported. Choose another folder.' }

# Byte comparison in compiled code: a plain PowerShell loop over every byte is far too slow for big folders.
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

$origFiles = @(Get-ChildItem -LiteralPath $origPath -Recurse -File -Force -ErrorAction SilentlyContinue)
$copyFiles = @(Get-ChildItem -LiteralPath $copyPath -Recurse -File -Force -ErrorAction SilentlyContinue)
$bySize = @{}
foreach ($f in $origFiles) { $k = [string]$f.Length; if (-not $bySize.ContainsKey($k)) { $bySize[$k] = New-Object System.Collections.ArrayList }; [void]$bySize[$k].Add($f.FullName) }

Write-Host ("Comparing {0} files in the copy with {1} in the original..." -f $copyFiles.Count, $origFiles.Count)
$missing = New-Object System.Collections.ArrayList
$used = @{}
foreach ($f in $copyFiles) {
  $found = $false
  $cands = $bySize[[string]$f.Length]
  if ($cands) {
    foreach ($c in @($cands | Sort-Object { if ([IO.Path]::GetFileName($_) -ieq $f.Name) { 0 } else { 1 } })) {
      if (Same-Bytes $f.FullName $c) { $found = $true; $used[$c] = $true; break }
    }
  }
  if (-not $found) { [void]$missing.Add($f.FullName) }
}
$extra = $origFiles.Count - $used.Count

$lines = New-Object System.Collections.ArrayList
[void]$lines.Add("Replace folder with link  $(Get-Date -Format 'yyyy-MM-dd HH:mm')")
[void]$lines.Add("Copy     : $copyPath ($($copyFiles.Count) files)")
[void]$lines.Add("Original : $origPath ($($origFiles.Count) files)")
$ok = $true
if ($missing.Count -gt 0) {
  $ok = $false
  [void]$lines.Add("NOT SAFE: $($missing.Count) files in the copy have no identical file in the original. Nothing was changed. First ones:")
  $missing | Select-Object -First 20 | ForEach-Object { [void]$lines.Add("  $_") }
}
if ($ok -and $extra -gt 0 -and -not $AllowExtra) {
  $ok = $false
  [void]$lines.Add("STOPPED: the original holds $extra files that are not in the copy; the link would show them. Use -AllowExtra if that is fine. Nothing was changed.")
}
if ($ok -and -not $Apply) { [void]$lines.Add('SAFE: every file in the copy is identical to one in the original. LOOKED ONLY. Add -Apply to replace the copy with a link.') }
if ($ok -and $Apply) {
  if (-not $HoldingFolder) { $HoldingFolder = Join-Path ([IO.Path]::GetPathRoot($copyPath)) ('Duplicates held for review ' + (Get-Date -Format 'yyyy-MM-dd')) }
  New-Item -ItemType Directory -Force -Path $HoldingFolder | Out-Null
  $dest = Join-Path $HoldingFolder ([IO.Path]::GetFileName($copyPath))
  if (Test-Path -LiteralPath $dest) { $dest = $dest + ' ' + [Guid]::NewGuid().ToString('N').Substring(0, 6) }
  Move-Item -LiteralPath $copyPath -Destination $dest
  $linkType = 'Junction'
  if ($PSVersionTable.PSEdition -eq 'Core' -and -not $IsWindows) { $linkType = 'SymbolicLink' }
  try {
    New-Item -ItemType $linkType -Path $copyPath -Target $origPath | Out-Null
    [void]$lines.Add("DONE: $copyPath is now a link to $origPath. The old copy is in $dest (delete it later when you are happy).")
  } catch {
    Move-Item -LiteralPath $dest -Destination $copyPath
    $ok = $false
    [void]$lines.Add("Could not make the link ($($_.Exception.Message)). The copy was moved back. Nothing changed.")
  }
}
$report = Join-Path $ReportFolder ('replace-with-link-' + (Get-Date -Format 'yyyyMMdd-HHmmss') + '.txt')
$lines | Set-Content -LiteralPath $report -Encoding UTF8
$lines | ForEach-Object { Write-Host $_ }
Write-Host "Report: $report"
if (-not $ok) { exit 2 }
