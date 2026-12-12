<#
  Packs My_Aura_Bars into a zip you can unpack into any game version's
  Interface\AddOns folder (the zip holds the My_Aura_Bars folder itself).

  Usage (from PowerShell, or right-click > Run with PowerShell):
    .\make_zip.ps1                          zip on your Desktop
    .\make_zip.ps1 -OutDir D:\Backups       zip somewhere else
    .\make_zip.ps1 -Install retail,ptr      also copy the addon into those game folders
                                            (retail, ptr, xptr, beta, ...: the _name_ folders)

  Left out: editor and tool settings (.vscode, .idea, .claude), git, the working
  copies (.work), scratch folders, old installs (--Install), zips, this script and
  other dev files.
#>
param(
    [string]$OutDir = [Environment]::GetFolderPath('Desktop'),
    [string[]]$Install = @()
)

$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.IO.Compression
Add-Type -AssemblyName System.IO.Compression.FileSystem

$src  = $PSScriptRoot
$name = Split-Path $src -Leaf
$toc  = Join-Path $src "$name.toc"
if (-not (Test-Path $toc)) { throw "No $name.toc next to this script." }

$version = (Select-String -Path $toc -Pattern '^##\s*Version:\s*(.+)$' | Select-Object -First 1).Matches.Groups[1].Value.Trim()
if (-not $version) { $version = 'dev' }

# what goes in
$skipDirs  = @('.vscode', '.git', '.idea', '.claude', '.work', 'scratch', '_scratch', '--Install')
$skipExt   = @('.zip', '.ps1', '.py', '.bak', '.tmp', '.gitignore', '.out')
$files = Get-ChildItem -Path $src -Recurse -File | Where-Object {
    $rel = $_.FullName.Substring($src.Length + 1)
    $top = ($rel -split '[\\/]')[0]
    -not ($skipDirs -contains $top) -and -not ($skipExt -contains $_.Extension.ToLower())
}

# the zip (entries use "/" so every unzip tool reads the folders right)
if (-not (Test-Path $OutDir)) { New-Item -ItemType Directory -Path $OutDir | Out-Null }
$zipPath = Join-Path $OutDir "$name-$version.zip"
if (Test-Path $zipPath) { Remove-Item $zipPath -Force }
$zip = [System.IO.Compression.ZipFile]::Open($zipPath, 'Create')
try {
    foreach ($f in $files) {
        $entry = "$name/" + $f.FullName.Substring($src.Length + 1).Replace('\', '/')
        [void][System.IO.Compression.ZipFileExtensions]::CreateEntryFromFile($zip, $f.FullName, $entry, 'Optimal')
    }
} finally {
    $zip.Dispose()
}
$size = [math]::Round((Get-Item $zipPath).Length / 1KB)
Write-Host "Made $zipPath  ($($files.Count) files, $size KB)" -ForegroundColor Green

# optional: copy into other game versions (replaces the addon folder there)
if ($Install.Count -gt 0) {
    $gameRoot = Split-Path (Split-Path (Split-Path (Split-Path $src -Parent) -Parent) -Parent) -Parent
    foreach ($v in $Install) {
        $folder = '_' + $v.Trim('_') + '_'
        $addons = Join-Path $gameRoot "$folder\Interface\AddOns"
        if (-not (Test-Path (Join-Path $gameRoot $folder))) {
            Write-Host "Skipped ${folder}: no such game folder" -ForegroundColor Yellow
            continue
        }
        $dest = Join-Path $addons $name
        if ($dest -eq $src) { Write-Host "Skipped ${folder}: that's this copy" -ForegroundColor Yellow; continue }
        if (-not (Test-Path $addons)) { New-Item -ItemType Directory -Path $addons -Force | Out-Null }
        if (Test-Path $dest) { Remove-Item $dest -Recurse -Force }
        [System.IO.Compression.ZipFile]::ExtractToDirectory($zipPath, $addons)
        Write-Host "Installed into $dest" -ForegroundColor Green
    }
}
