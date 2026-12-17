<#
  Checks, splits and packs NairodCDM (PowerShell 5.1 or later).

  NairodCDM.toc is the only file list. Parts that ship as their own addon
  are marked in it with plain comments (the game ignores them, so the repo
  folder still loads everything as one addon):

      ## X-Module-Options: NairodCDM_Options, LoadOnDemand
      #@module Options
      UI\UIKit.lua
      #@end

  Usage:
    .\build.ps1 -Check                    checks only (non-zero exit on a failure)
    .\build.ps1                           checks, builds into --Build\, zip on your Desktop
    .\build.ps1 -OutDir D:\Backups        zip somewhere else
    .\build.ps1 -Install xptr             also copy every built part into that game folder
                                          (_xptr_\Interface\AddOns), replacing the folders there
    .\build.ps1 -Install xptr -GameRoot "D:\Games\World of Warcraft"
                                          the same, for a game installed elsewhere
    .\build.ps1 -Release                  a release package: the plain version (see below)

  Build name (T-580): a test build stamps "## Version: <version>-<git short SHA>" into
  the four packed .tocs (plus "-dirty" when a shipped file has uncommitted changes)
  and names the zip the same way, so two test zips never overwrite each other and a
  pasted /ncdm debug names its build. -Release keeps the plain version in the .tocs
  and the zip name, and stops when a shipped file has uncommitted changes. The
  repo's own .toc is never rewritten: ## Version there stays the one version.
  Every packed .toc also gets the root .toc's ## Category (the AddOns list's tree
  node, Blizzard_AddOnList/AddonList.lua).

  -Install takes only the names in $installTargets (today: xptr; retail is to be
  added later as one more entry). Any other name stops the script before it
  checks, builds or copies anything. Before the first copy it prints the game
  folder it found and every folder it is about to replace.
    .\build.ps1 -Toc _scratch\test.toc    use another .toc (file paths stay relative to this folder)

  Where -Install finds the game (the folder that holds _retail_, _xptr_, ...),
  first match wins:
    1. -GameRoot "C:\Program Files (x86)\World of Warcraft"
    2. the environment variable NCDM_GAME_ROOT (set it once for a repo kept
       outside the game, e.g. setx NCDM_GAME_ROOT "C:\Program Files (x86)\World of Warcraft");
       the old name MAB_GAME_ROOT is still read when NCDM_GAME_ROOT is not set (T-627)
    3. this folder itself sitting in <game>\_name_\Interface\AddOns\ (the old way)
  None of them: -Install stops (exit 1) and copies nothing. There is no guessed
  default, so a worktree or a test run never writes into a live game by itself.
  The script says which one it used. Whatever the source, it never replaces
  this folder, a folder inside it or one holding it, and never deletes through
  a junction or symlink.

  The addon's name (NairodCDM) is the one .toc next to this script, so the
  repo folder itself may have any name (a worktree, a clone elsewhere).

  The checks: every listed file exists; every .lua/.xml in the code folders is
  listed; no file is listed twice or in two parts; markers are well formed;
  luac -p (Lua 5.1) on each .lua when a luac is on PATH; a warning for core
  lines that index a part's NS table (NS.Options.Open()) without a guard on
  the same line (a rough regex: it lists file:line to look at, it never fails);
  a settings-writes scan of the part files (writes to saved settings that do
  not go through NS.Set / NS.SetEach / NS.Edit, Core/Settings.lua; an error,
  file:line each, rules in the code below). A part declared with the flag
  CoreOwned (## X-Module-Setup: NairodCDM_Setup, LoadOnDemand, CoreOwned)
  is the core's own logic loaded on demand and is not scanned (T-507).
  A part's NS tables are not listed by hand: they are read from the part's own
  files, every line that starts with "NS.<Name> =" (UIKit's NS.UI, Options'
  NS.Options, ...), so the list follows the .toc markers and can't go stale.

  Lint (T-572, after luac -p; details at "lint" below): a globals-written scan
  (luac -l, only NairodCDMDB and SLASH_NAIRODCDM1/2 may be set), luacheck
  (.luacheckrc) and LuaLS (.luarc.json, findings counted against
  .lint-baseline.json). Each tool that isn't found is skipped with a warning.
  Where they are found, first match wins (the old MAB_* names are read when
  the NCDM_* one is not set, T-627):
    luacheck: NCDM_LUACHECK (the full path of luacheck.exe), then PATH
    LuaLS:    NCDM_LUALS (the full path of lua-language-server.exe), then PATH,
              then the newest VS Code extension sumneko.lua-*
    .\build.ps1 -Check -SkipLint            no luacheck / LuaLS (LuaLS takes about 20 s)
    .\build.ps1 -Check -UpdateLintBaseline  rewrite .lint-baseline.json from today's
                                            LuaLS findings (after fixing some: it may only shrink)

  Left out of the build: editor and tool settings (.vscode, .idea, .claude),
  git, the working copies (.work), scratch folders, --Build and --Install,
  zips, scripts, every file or folder whose name starts with a dot
  (.editorconfig, .luarc.json, .luacheckrc, .lint-baseline.json) and other
  dev files.
#>
param(
    [switch]$Check,
    [string]$OutDir = [Environment]::GetFolderPath('Desktop'),
    [string[]]$Install = @(),
    [string]$Toc = '',
    [string]$GameRoot = '',
    [switch]$SkipLint,
    [switch]$UpdateLintBaseline,
    [switch]$Release
)

$ErrorActionPreference = 'Stop'
# "-Install a,b" arrives as one string through powershell -File
$Install = @($Install | ForEach-Object { $_ -split ',' } | ForEach-Object { $_.Trim().Trim('_') } | Where-Object { $_ })
# the game folders -Install may write into (user, T-345: xptr only for now; add 'retail' here later)
$installTargets = @('xptr')
$refused = @($Install | Where-Object { $installTargets -notcontains $_.ToLower() })
if ($refused.Count -gt 0) {
    Write-Host "-Install refused: $($refused -join ', '). Allowed: $($installTargets -join ', '). Nothing was built or copied." -ForegroundColor Red
    exit 1
}

$src  = $PSScriptRoot
# the addon's name: the one .toc next to this script (the folder's own name when there isn't exactly one)
$rootTocs = @(Get-ChildItem -LiteralPath $src -Filter '*.toc' -File)
if ($rootTocs.Count -eq 1) { $name = $rootTocs[0].BaseName } else { $name = Split-Path $src -Leaf }
if (-not $Toc) { $Toc = Join-Path $src "$name.toc" }
elseif (-not [IO.Path]::IsPathRooted($Toc)) { $Toc = Join-Path (Get-Location).Path $Toc }
if (-not (Test-Path -LiteralPath $Toc -PathType Leaf)) { Write-Host "No .toc at $Toc" -ForegroundColor Red; exit 1 }
$Toc = (Resolve-Path -LiteralPath $Toc).Path

$skipDirs  = @('.vscode', '.git', '.idea', '.claude', '.work', 'scratch', '_scratch', '--Build', '--Install')
$skipExt   = @('.zip', '.ps1', '.py', '.bak', '.tmp', '.gitignore', '.out')
$buildDir  = Join-Path $src '--Build'
# the NS tables of the parts (a core line indexing one needs a guard) are read
# from the part files after the .toc (see "guard check" below)

# ---------------------------------------------------------------- helpers

$RP = [IO.FileAttributes]::ReparsePoint
function Test-Link($info) { return [bool]($info.Attributes -band $RP) }

# every file under $root, never entering a junction or symlink; top-level
# folders in $skipDirs are left out. Links found are returned in $script:links.
function Get-TreeFiles([string]$root, [string[]]$skip) {
    $script:links = @()
    $out = New-Object System.Collections.Generic.List[System.IO.FileInfo]
    $stack = New-Object System.Collections.Stack
    $stack.Push((Get-Item -LiteralPath $root -Force))
    while ($stack.Count -gt 0) {
        $d = $stack.Pop()
        foreach ($c in $d.GetFileSystemInfos()) {
            if ($d.FullName -eq $root -and $skip -contains $c.Name) { continue }
            if (Test-Link $c) { $script:links += $c.FullName; continue }
            if ($c -is [IO.DirectoryInfo]) { $stack.Push($c) } else { $out.Add($c) }
        }
    }
    return ,$out
}

# the first junction / symlink at or under $path (without following any), or $null
function Find-Link([string]$path) {
    $item = Get-Item -LiteralPath $path -Force
    if (Test-Link $item) { return $item.FullName }
    if (-not $item.PSIsContainer) { return $null }
    $stack = New-Object System.Collections.Stack
    $stack.Push($item)
    while ($stack.Count -gt 0) {
        $d = $stack.Pop()
        foreach ($c in $d.GetFileSystemInfos()) {
            if (Test-Link $c) { return $c.FullName }
            if ($c -is [IO.DirectoryInfo]) { $stack.Push($c) }
        }
    }
    return $null
}

# deletes a folder only when nothing in it is a link; returns an error text or $null
function Remove-TreeSafe([string]$path) {
    if (-not (Test-Path -LiteralPath $path)) { return $null }
    $link = Find-Link $path
    if ($link) { return "it holds a junction or symlink ($link); remove it by hand" }
    Remove-Item -LiteralPath $path -Recurse -Force
    return $null
}

# the real path behind junctions / symlinks (GetFinalPathNameByHandle), for
# paths that don't exist yet: the real path of the nearest existing parent
if (-not ('MabBuildPath' -as [type])) {
    Add-Type -TypeDefinition @'
using System; using System.Text; using System.Runtime.InteropServices; using Microsoft.Win32.SafeHandles;
public static class MabBuildPath {
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    static extern SafeFileHandle CreateFileW(string name, uint access, uint share, IntPtr sec, uint disp, uint flags, IntPtr tmpl);
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    static extern uint GetFinalPathNameByHandleW(SafeFileHandle h, StringBuilder buf, uint len, uint flags);
    public static string Final(string path) {
        // FILE_SHARE_READ|WRITE|DELETE, OPEN_EXISTING, FILE_FLAG_BACKUP_SEMANTICS (opens folders)
        using (SafeFileHandle h = CreateFileW(path, 0, 7, IntPtr.Zero, 3, 0x02000000, IntPtr.Zero)) {
            if (h.IsInvalid) return null;
            StringBuilder sb = new StringBuilder(2048);
            uint n = GetFinalPathNameByHandleW(h, sb, 2048, 0);
            if (n == 0 || n >= 2048) return null;
            string s = sb.ToString();
            if (s.StartsWith(@"\\?\UNC\")) return @"\\" + s.Substring(8);
            if (s.StartsWith(@"\\?\")) return s.Substring(4);
            return s;
        }
    }
}
'@
}
function Resolve-RealPath([string]$path) {
    $full = [IO.Path]::GetFullPath($path).TrimEnd('\')
    $cur, $rest = $full, @()
    while (-not (Test-Path -LiteralPath $cur)) {
        $rest = @(Split-Path $cur -Leaf) + $rest
        $cur = Split-Path $cur -Parent
        if (-not $cur) { return $full }
    }
    $real = [MabBuildPath]::Final($cur)
    if (-not $real) { $real = $cur }
    foreach ($r in $rest) { $real = Join-Path $real $r }
    return $real.TrimEnd('\')
}
function Test-Inside([string]$a, [string]$b) {
    # $a is $b or under it (case-insensitive, real paths)
    return ($a -ieq $b) -or $a.StartsWith($b + '\', [StringComparison]::OrdinalIgnoreCase)
}

function Rel([string]$full) { return $full.Substring($src.Length + 1) }

# ---------------------------------------------------------------- 1. read the .toc

$errors   = New-Object System.Collections.Generic.List[string]
$warnings = New-Object System.Collections.Generic.List[string]

$lines    = Get-Content -LiteralPath $Toc -Encoding UTF8
$header   = @{}                 # field -> value (first one wins)
$modules  = [ordered]@{}        # Name -> @{ folder; lod; line; files = List }
$coreOut  = New-Object System.Collections.Generic.List[string]   # core .toc lines
$coreFiles = New-Object System.Collections.Generic.List[string]
$listed   = @{}                 # lower-case path -> "part, line n"
$listedPath = @{}               # lower-case path -> path as written
$blockNames = @{}               # Name -> first #@module line
$open = $null; $openLine = 0

for ($i = 0; $i -lt $lines.Count; $i++) {
    $ln = $i + 1
    $raw = $lines[$i]
    $t = $raw.Trim()

    if ($t -match '^##\s*X-Module-([A-Za-z0-9_]+)\s*:\s*(.*)$') {
        $mName, $parts = $Matches[1], ($Matches[2] -split ',')
        $folder = $parts[0].Trim()
        $lod = $false
        $coreOwned = $false                         # (T-507) see the settings-writes scan below
        foreach ($p in ($parts | Select-Object -Skip 1)) {
            $p = $p.Trim()
            if ($p -ieq 'LoadOnDemand') { $lod = $true }
            elseif ($p -ieq 'CoreOwned') { $coreOwned = $true }
            elseif ($p) { $errors.Add("toc line ${ln}: unknown X-Module flag '$p' (only LoadOnDemand, CoreOwned)") }
        }
        if ($folder -notmatch '^[A-Za-z0-9_]+$') { $errors.Add("toc line ${ln}: X-Module-$mName folder '$folder' is not a plain folder name") }
        elseif ($folder -ieq $name) { $errors.Add("toc line ${ln}: X-Module-$mName can't use the core folder name") }
        if ($modules.Contains($mName)) { $errors.Add("toc line ${ln}: X-Module-$mName is declared twice") }
        else { $modules[$mName] = @{ folder = $folder; lod = $lod; coreOwned = $coreOwned; line = $ln; files = (New-Object System.Collections.Generic.List[string]) } }
        continue                                    # never in the core .toc
    }
    if ($t -match '^##\s*([^:]+?)\s*:\s*(.*)$') {
        if (-not $header.ContainsKey($Matches[1])) { $header[$Matches[1]] = $Matches[2].Trim() }
    }
    if ($t -match '^#@module\b\s*(.*)$') {
        $mName = $Matches[1].Trim()
        if ($open) { $errors.Add("toc line ${ln}: #@module $mName inside #@module $open (line $openLine): no nesting") }
        if ($mName -notmatch '^[A-Za-z0-9_]+$') { $errors.Add("toc line ${ln}: #@module needs a plain name (got '$mName')") }
        $open, $openLine = $mName, $ln
        if (-not $blockNames.ContainsKey($mName)) { $blockNames[$mName] = $ln }
        continue
    }
    if ($t -match '^#@end\b') {
        if (-not $open) { $errors.Add("toc line ${ln}: #@end without a #@module") }
        $open = $null
        continue
    }
    if ($t -match '^#@') { $errors.Add("toc line ${ln}: unknown marker '$t' (only #@module and #@end)"); continue }

    $isFile = $t -and -not $t.StartsWith('#')
    if (-not $open) { $coreOut.Add($raw) }
    if (-not $isFile) { continue }

    $path = $t.Replace('/', '\')
    $part = 'core'
    if ($open) { $part = $open }
    $key = $path.ToLower()
    if ($listed.ContainsKey($key)) {
        $errors.Add("toc line ${ln}: $path is already listed ($($listed[$key])); now in $part")
    } else {
        $listed[$key] = "$part, line $ln"
        $listedPath[$key] = $path
    }
    if ($open) {
        if ($modules.Contains($open)) { $modules[$open].files.Add($path) }
        else {
            # no X-Module line (yet): an error below; keep the file somewhere for the checks
            if (-not $script:orphan) { $script:orphan = @{} }
            if (-not $script:orphan.ContainsKey($open)) { $script:orphan[$open] = New-Object System.Collections.Generic.List[string] }
            $script:orphan[$open].Add($path)
        }
    } else {
        $coreFiles.Add($path)
    }
}
if ($open) { $errors.Add("toc line ${openLine}: #@module $open has no #@end") }
foreach ($b in $blockNames.Keys) {
    if (-not $modules.Contains($b)) { $errors.Add("toc line $($blockNames[$b]): #@module $b has no '## X-Module-${b}: <Folder>' line") }
}
foreach ($m in $modules.Keys) {
    if (-not $blockNames.ContainsKey($m)) { $warnings.Add("toc line $($modules[$m].line): X-Module-$m has no #@module $m block (nothing to build)") }
}
$folders = @{}
foreach ($m in $modules.Keys) {
    $f = $modules[$m].folder.ToLower()
    if ($folders.ContainsKey($f)) { $errors.Add("X-Module-$m uses the folder of X-Module-$($folders[$f])") } else { $folders[$f] = $m }
}

$version = $header['Version']; if (-not $version) { $version = 'dev' }
$title   = $header['Title'];   if (-not $title)   { $title = $name }

# ---------------------------------------------------------------- 2. checks

# listed files exist
foreach ($k in $listed.Keys) {
    $p = Join-Path $src $k
    if (-not (Test-Path -LiteralPath $p -PathType Leaf)) { $errors.Add("listed but missing: $($listedPath[$k]) ($($listed[$k]))") }
}

# every .lua / .xml in the folder is listed
$all = Get-TreeFiles $src $skipDirs
foreach ($l in $script:links) { $warnings.Add("not entered (junction or symlink): $(Rel $l)") }
foreach ($f in $all) {
    $ext = $f.Extension.ToLower()
    if ($ext -ne '.lua' -and $ext -ne '.xml') { continue }
    $r = Rel $f.FullName
    if (-not $listed.ContainsKey($r.ToLower())) { $errors.Add("not listed in the .toc: $r") }
}

# luac -p
$luac = $null
foreach ($c in @('luac5.1', 'luac51', 'luac')) {
    $cmd = Get-Command $c -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($cmd) { $luac = $cmd.Source; break }
}
$luacNote = 'skipped (no luac on PATH)'
if ($luac) {
    # PowerShell 5.1 turns a native tool's stderr into errors: don't stop on them
    $ErrorActionPreference = 'Continue'
    $ver = ((& $luac -v 2>&1 | ForEach-Object { "$_" }) -join ' ').Trim()
    if ($ver -notmatch 'Lua 5\.1') {
        $luacNote = "skipped ($luac is not Lua 5.1: $ver)"
    } else {
        $n = 0
        foreach ($k in $listed.Keys) {
            if (-not $k.EndsWith('.lua')) { continue }
            $p = Join-Path $src $listedPath[$k]
            if (-not (Test-Path -LiteralPath $p -PathType Leaf)) { continue }
            $res = (& $luac -p $p 2>&1 | ForEach-Object { "$_" }) -join ' '
            if ($LASTEXITCODE -ne 0) { $errors.Add("luac: $($res.Trim())") }
            $n++
        }
        $luacNote = "$n files with $ver"
    }
    $ErrorActionPreference = 'Stop'
}

# ---------------------------------------------------------------- lint (T-572)
# Three steps after luac -p. Rules and allow-list: .luacheckrc and .luarc.json
# (the same globals in both); the code standard skill, rows K1-K9.
#   globals written: luac -l lists every SETGLOBAL; only the names in
#     $allowedSet may be set (an error, file:line each). Runs whenever luac does.
#   luacheck (NCDM_LUACHECK or the old MAB_LUACHECK, then PATH): syntax errors and globals (E*, W111,
#     W112, W113, W121, W122) fail; any other code is a warning.
#   LuaLS (NCDM_LUALS or the old MAB_LUALS, then PATH, then the newest VS Code sumneko.lua-*
#     extension) with Ketho's WoW API annotations: undefined-global and
#     lowercase-global fail; every other code is counted per file and code
#     against .lint-baseline.json. A count above its baseline fails; a count
#     below it is a warning to shrink the baseline (-UpdateLintBaseline).
# A tool that is not found is skipped with a warning; -SkipLint skips both.
$lintFiles = @(@(foreach ($k in $listed.Keys) {
    if ($k.EndsWith('.lua') -and (Test-Path -LiteralPath (Join-Path $src $listedPath[$k]) -PathType Leaf)) { $listedPath[$k] }
}) | Sort-Object)
$lintHits = New-Object System.Collections.Generic.List[string]
function Get-DirVersion([string]$n) {
    if ($n -match '-(\d+(?:\.\d+){1,3})') { return [version]$Matches[1] }
    return [version]'0.0'
}
function Get-NewestExt([string]$pattern) {
    $root = Join-Path $env:USERPROFILE '.vscode\extensions'
    if (-not (Test-Path -LiteralPath $root -PathType Container)) { return @() }
    return @(Get-ChildItem -LiteralPath $root -Directory -Filter $pattern -ErrorAction SilentlyContinue |
        Sort-Object { Get-DirVersion $_.Name } -Descending)
}
# (T-627) a tool path from the environment: NCDM_<suffix>, else the old MAB_<suffix>; returns (name, value) or ($null, $null)
function Get-ToolEnv([string]$suffix) {
    foreach ($envName in @("NCDM_$suffix", "MAB_$suffix")) {
        $envValue = [Environment]::GetEnvironmentVariable($envName)
        if ($envValue) { return @($envName, $envValue) }
    }
    return @($null, $null)
}

# globals written
$allowedSet = @('NairodCDMDB', 'SLASH_NAIRODCDM1', 'SLASH_NAIRODCDM2')
$setNote = 'skipped (needs the Lua 5.1 luac)'
if ($luac -and $luacNote -notlike 'skipped*') {
    $ErrorActionPreference = 'Continue'
    $setBad = 0
    foreach ($rel in $lintFiles) {
        $listing = & $luac -p -l (Join-Path $src $rel) 2>$null
        foreach ($l in $listing) {
            if ("$l" -match '\[(\d+)\]\s+SETGLOBAL\s.*;\s*(\S+)\s*$' -and $allowedSet -cnotcontains $Matches[2]) {
                $errors.Add("global written: ${rel}:$($Matches[1]): $($Matches[2]) (only $($allowedSet -join ', '); use a local or NS)")
                $setBad++
            }
        }
    }
    $ErrorActionPreference = 'Stop'
    $setNote = "$($lintFiles.Count) files, $setBad write(s) outside $($allowedSet -join ', ')"
}

# luacheck
$luacheckNote = 'skipped (-SkipLint)'
if (-not $SkipLint) {
    $luacheck = $null
    $lcVar, $lcPath = Get-ToolEnv 'LUACHECK'
    if ($lcPath) {
        if (Test-Path -LiteralPath $lcPath -PathType Leaf) { $luacheck = $lcPath }
        else { $warnings.Add("$lcVar points to a missing file: $lcPath") }
    }
    if (-not $luacheck) {
        $cmd = Get-Command 'luacheck' -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($cmd) { $luacheck = $cmd.Source }
    }
    if (-not $luacheck) {
        $luacheckNote = 'skipped (not found)'
        $warnings.Add('luacheck skipped: not found (set NCDM_LUACHECK to luacheck.exe, or put luacheck on PATH: luarocks install luacheck)')
    } else {
        $ErrorActionPreference = 'Continue'
        Push-Location -LiteralPath $src
        $res = @(& $luacheck --codes --no-color --formatter plain --config (Join-Path $src '.luacheckrc') @lintFiles 2>&1 | ForEach-Object { "$_" })
        $code = $LASTEXITCODE
        Pop-Location
        $ErrorActionPreference = 'Stop'
        $failCodes = @('W111', 'W112', 'W113', 'W121', 'W122')
        $nFail = 0; $nWarn = 0; $shown = 0
        foreach ($l in $res) {
            if ($l -notmatch '^(?<f>.+?):(?<ln>\d+):\d+(?:-\d+)?: \((?<c>[EW]\d+)\) (?<m>.*)$') { continue }
            $hit = "$($Matches.f -replace '\\', '/'):$($Matches.ln) ($($Matches.c)) $($Matches.m)"
            if ($Matches.c.StartsWith('E') -or $failCodes -contains $Matches.c) { $errors.Add("luacheck: $hit"); $nFail++ }
            else {
                $nWarn++
                if ($shown -lt 40) { $lintHits.Add("luacheck: $hit"); $shown++ }
            }
        }
        if ($nWarn -gt $shown) { $lintHits.Add("luacheck: ... and $($nWarn - $shown) more (run luacheck for the full list)") }
        if ($code -ge 3) { $errors.Add("luacheck could not run (exit $code): $(($res | Select-Object -Last 3) -join ' ')") }
        $luacheckNote = "$($lintFiles.Count) files, $nFail failing, $nWarn warning(s)"
    }
}

# LuaLS
$lualsNote = 'skipped (-SkipLint)'
$baselinePath = Join-Path $src '.lint-baseline.json'
if (-not $SkipLint) {
    $luals = $null; $lualsFrom = ''
    $lsVar, $lsPath = Get-ToolEnv 'LUALS'
    if ($lsPath) {
        if (Test-Path -LiteralPath $lsPath -PathType Leaf) { $luals = $lsPath; $lualsFrom = $lsVar }
        else { $warnings.Add("$lsVar points to a missing file: $lsPath") }
    }
    if (-not $luals) {
        $cmd = Get-Command 'lua-language-server' -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($cmd) { $luals = $cmd.Source; $lualsFrom = 'PATH' }
    }
    if (-not $luals) {
        foreach ($d in (Get-NewestExt 'sumneko.lua-*')) {
            $exe = Join-Path $d.FullName 'server\bin\lua-language-server.exe'
            if (Test-Path -LiteralPath $exe -PathType Leaf) { $luals = $exe; $lualsFrom = "VS Code $($d.Name)"; break }
        }
    }
    # Ketho's WoW API annotations: the library in .luarc.json, else the newest installed one
    $cfg = Get-Content -LiteralPath (Join-Path $src '.luarc.json') -Raw -Encoding UTF8 | ConvertFrom-Json
    $libs = @(foreach ($p in @($cfg.'workspace.library')) {
        $x = "$p" -replace '^~', $env:USERPROFILE
        if (Test-Path -LiteralPath $x -PathType Container) { (Resolve-Path -LiteralPath $x).Path }
    })
    if ($libs.Count -eq 0) {
        foreach ($d in (Get-NewestExt 'ketho.wow-api-*')) {
            $x = Join-Path $d.FullName 'Annotations\Core'
            if (Test-Path -LiteralPath $x -PathType Container) { $libs = @($x); break }
        }
    }
    if (-not $luals) {
        $lualsNote = 'skipped (not found)'
        $warnings.Add('LuaLS skipped: not found (set NCDM_LUALS to lua-language-server.exe, put it on PATH, or install the VS Code extension sumneko.lua)')
    } elseif ($libs.Count -eq 0) {
        $lualsNote = 'skipped (no WoW API annotations)'
        $warnings.Add('LuaLS skipped: no WoW API annotations found (install the VS Code extension ketho.wow-api); the baseline counts assume them')
    } else {
        $cfg.'workspace.library' = $libs
        $tmp = Join-Path $env:TEMP ('mab-lint-' + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $tmp | Out-Null
        $cfgPath = Join-Path $tmp 'luarc.json'
        [IO.File]::WriteAllText($cfgPath, ($cfg | ConvertTo-Json -Depth 6), (New-Object System.Text.UTF8Encoding $false))
        $outPath = Join-Path $tmp 'check.json'
        Write-Host "LuaLS: checking $($lintFiles.Count) files (about 20 s)..." -ForegroundColor DarkGray
        $ErrorActionPreference = 'Continue'
        $lualsVer = ((& $luals --version 2>&1 | ForEach-Object { "$_" }) -join ' ').Trim()
        $res = @(& $luals "--check=$src" "--configpath=$cfgPath" "--logpath=$tmp" '--checklevel=Warning' '--check_format=json' "--check_out_path=$outPath" 2>&1 | ForEach-Object { "$_" })
        $code = $LASTEXITCODE
        $ErrorActionPreference = 'Stop'
        $found = New-Object System.Collections.Generic.List[object]
        $ran = $true
        if (Test-Path -LiteralPath $outPath -PathType Leaf) {
            $j = Get-Content -LiteralPath $outPath -Raw -Encoding UTF8 | ConvertFrom-Json
            foreach ($prop in @($j.PSObject.Properties)) {
                $full = ([Uri]::UnescapeDataString($prop.Name) -replace '^file:///', '') -replace '/', '\'
                if (-not $full.StartsWith("$src\", [StringComparison]::OrdinalIgnoreCase)) { continue }
                $rel = $full.Substring($src.Length + 1)
                if (-not $listed.ContainsKey($rel.ToLower())) { continue }
                $relFwd = $listedPath[$rel.ToLower()].Replace('\', '/')
                foreach ($dg in @($prop.Value)) {
                    $msg = ("$($dg.message)" -replace '\s+', ' ').Trim()
                    $found.Add((New-Object PSObject -Property @{ file = $relFwd; line = ([int]$dg.range.start.line + 1); code = "$($dg.code)"; msg = $msg }))
                }
            }
        } elseif (($res -join ' ') -notmatch 'no problems found') {
            $ran = $false
            $errors.Add("LuaLS wrote no result (exit $code): $(($res | Select-Object -Last 3) -join ' ')")
        }
        Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
        if ($ran) {
            $alwaysFail = @('undefined-global', 'lowercase-global')
            $cur = @{}; $curHits = @{}
            foreach ($h in $found) {
                $hit = "$($h.file):$($h.line) [$($h.code)] $($h.msg)"
                if ($alwaysFail -contains $h.code) { $errors.Add("LuaLS: $hit"); continue }
                $key = "$($h.file)|$($h.code)"
                if (-not $cur.ContainsKey($key)) { $cur[$key] = 0; $curHits[$key] = New-Object System.Collections.Generic.List[string] }
                $cur[$key]++
                $curHits[$key].Add($hit)
            }
            $nBase = 0
            foreach ($v in $cur.Values) { $nBase += $v }
            if ($UpdateLintBaseline) {
                [string[]]$keys = @($cur.Keys)
                [Array]::Sort($keys, [StringComparer]::Ordinal)
                $bl = New-Object System.Collections.Generic.List[string]
                $bl.Add('{')
                $bl.Add('    "_about": "LuaLS findings per file|code that build.ps1 -Check accepts (T-572). It may only shrink: fix findings, then run build.ps1 -Check -UpdateLintBaseline.",')
                $bl.Add('    "luals": {')
                for ($i = 0; $i -lt $keys.Count; $i++) {
                    $sep = ','; if ($i -eq $keys.Count - 1) { $sep = '' }
                    $bl.Add("        `"$($keys[$i])`": $($cur[$keys[$i]])$sep")
                }
                $bl.Add('    }')
                $bl.Add('}')
                [IO.File]::WriteAllText($baselinePath, (($bl -join "`n") + "`n"), (New-Object System.Text.UTF8Encoding $false))
                $lualsNote = "$lualsVer ($lualsFrom), $($found.Count) findings; baseline written ($nBase in $($keys.Count) file|code pairs)"
            } elseif (-not (Test-Path -LiteralPath $baselinePath -PathType Leaf)) {
                $errors.Add('LuaLS: no .lint-baseline.json (write it once with build.ps1 -Check -UpdateLintBaseline)')
                $lualsNote = "$lualsVer ($lualsFrom), $($found.Count) findings, no baseline"
            } else {
                $base = @{}
                $bj = Get-Content -LiteralPath $baselinePath -Raw -Encoding UTF8 | ConvertFrom-Json
                foreach ($p in @($bj.luals.PSObject.Properties)) { $base[$p.Name] = [int]$p.Value }
                $over = 0
                foreach ($key in ($cur.Keys | Sort-Object)) {
                    $b = 0; if ($base.ContainsKey($key)) { $b = $base[$key] }
                    if ($cur[$key] -gt $b) {
                        $over++
                        $errors.Add("LuaLS: $key has $($cur[$key]) finding(s), baseline $b (fix the new one, the list is above)")
                        foreach ($hit in $curHits[$key]) { $lintHits.Add("LuaLS: $hit") }
                    }
                }
                foreach ($key in ($base.Keys | Sort-Object)) {
                    $c = 0; if ($cur.ContainsKey($key)) { $c = $cur[$key] }
                    if ($c -lt $base[$key]) { $warnings.Add("LuaLS baseline can shrink: $key $($base[$key]) -> $c (run build.ps1 -Check -UpdateLintBaseline)") }
                }
                $lualsNote = "$lualsVer ($lualsFrom), $($found.Count) findings, $over file|code pair(s) above .lint-baseline.json"
            }
        }
    }
}

# core lines that call a part's API without a guard on the same line
$guardNote = 'skipped (no #@module blocks: every file is core)'
$partApis = @()
if ($blockNames.Count -gt 0) {
    # the part's NS tables: every "NS.<Name> =" at the start of a line of a part file
    $partFiles = @(foreach ($m in $modules.Keys) { $modules[$m].files })
    if ($script:orphan) { foreach ($o in $script:orphan.Keys) { $partFiles += @($script:orphan[$o]) } }
    foreach ($k in $partFiles) {
        if (-not $k.ToLower().EndsWith('.lua')) { continue }
        $p = Join-Path $src $k
        if (-not (Test-Path -LiteralPath $p -PathType Leaf)) { continue }
        foreach ($line in [IO.File]::ReadAllLines($p)) {
            if ($line -match '^NS\.([A-Za-z_][A-Za-z0-9_]*)\s*=(?!=)' -and $partApis -notcontains $Matches[1]) {
                $partApis += $Matches[1]
            }
        }
    }
}
if ($blockNames.Count -gt 0 -and $partApis.Count -eq 0) {
    $guardNote = 'skipped (no part file sets an NS table)'
} elseif ($blockNames.Count -gt 0) {
    $hits = 0
    # only uses that index the table (NS.Options.Open(), NS.UI[x]); a plain
    # read like "local W = NS.Welcome" is fine when the part isn't loaded
    $api = '\bNS\.(' + ($partApis -join '|') + ')\b(?=\s*[\.:\[])'
    foreach ($k in $coreFiles) {
        if (-not $k.ToLower().EndsWith('.lua')) { continue }
        $p = Join-Path $src $k
        if (-not (Test-Path -LiteralPath $p -PathType Leaf)) { continue }
        $no = 0
        foreach ($line in [IO.File]::ReadAllLines($p)) {
            $no++
            $code = $line.Trim()
            if ($code.StartsWith('--')) { continue }
            foreach ($m in [regex]::Matches($code, $api)) {
                $x = [regex]::Escape('NS.' + $m.Groups[1].Value)
                $guarded = $code -match "(\bif|\band|\bor|\bnot|\btype\()\s*\(?\s*$x\b" -or
                           $code -match "$x\s*(\band\b|\bthen\b|~=|==)" -or
                           $code -match "^$x\s*="
                if (-not $guarded) { $warnings.Add("unguarded NS.$($m.Groups[1].Value) in core: ${k}:$no"); $hits++; break }
            }
        }
    }
    $guardNote = "$hits unguarded line(s) (part tables: NS.$($partApis -join ', NS.'))"
}

# settings-writes scan (T-357, plan T-354): only the core writes NairodCDMDB (arch.ownership); the
# part writes through NS.Set / NS.SetEach / NS.Edit (Core/Settings.lua). A rough, line-based scan of
# the part files (an error since T-360):
#   1. a write to NS.db... / NS.acct... (assignment, table.insert / table.remove / tinsert / tremove / wipe);
#   2. a write whose target starts with a getter call: Style().x = v, NS.StyleOf(gid)[k] = v, R()[t][k] = v;
#   3. a write through a local bound to a getter or to NS.db / NS.acct (local c = Sel() ... c.x = v),
#      or to a field of such a local (local e = layout and layout[key]); a loop variable over
#      NS.BarList / NS.SharedBars counts too. The local's scope: the rest of its line, and the lines
#      after it indented at least as deep (a local bound inside a one-line function: that line only);
#   4. a line with "-- settings-ok: <reason>" is skipped (a frame table that shares a name).
# The NS.Edit handle is named w and is never flagged: NS.Edit(t, function(w) w.x = 1 end, "res").
# Strings and comments are blanked before matching; the files have no long brackets ([[ ]]).
#   5. an NS.Looks mutator (ScaleStyle, SetIconSize, FromUtility, ToBuffs, FromBuffs) called on such a table.
# A write target must start a statement (line start, ";", then, do, else, end or ")"), so a field of a
# table constructor ({ x = e.pos, y = 1 }) is not one. Item counts only as Item(key, ...) (the
# resource list editor's; the resource sample has an Item(i) of its own frames).
$scanGetters = 'Style|Sel|R|RR|T|E|DBc|Cfg|Tbl|PointsTbl|Home|List|Item(?=\(\s*key\b)|Folded|Grp|NS\.StyleOf|NS\.Group|NS\.BarList|NS\.SharedBars|NS\.SpecData'
$scanStart   = '(?<=(^|;|\bthen|\bdo|\belse|\bend|\))\s*)'
$scanTarget  = '(\.[A-Za-z_]\w*|\[[^\]]*\])+'
$scanMore    = '(\s*,\s*[A-Za-z_][\w\.]*(\[[^\]]*\])*)*\s*=(?!=)'
$scanTblFn   = '\b(table\.insert|table\.remove|tinsert|tremove|wipe)\(\s*'
$scanLooksFn = '\bNS\.Looks\.(ScaleStyle|SetIconSize|FromUtility|ToBuffs|FromBuffs)\(\s*'
function Get-ScanCode([string]$line) {
    # the line with string contents blanked and the comment cut off
    $sb = New-Object System.Text.StringBuilder
    $q = [char]0
    for ($i = 0; $i -lt $line.Length; $i++) {
        $c = $line[$i]
        if ($q -ne [char]0) {
            if ($c -eq '\') { $i++; continue }
            if ($c -eq $q) { $q = [char]0; [void]$sb.Append($c) }
            continue
        }
        if ($c -eq '"' -or $c -eq "'") { $q = $c; [void]$sb.Append($c); continue }
        if ($c -eq '-' -and $i + 1 -lt $line.Length -and $line[$i + 1] -eq '-') { break }
        [void]$sb.Append($c)
    }
    return $sb.ToString()
}
function Get-Indent([string]$line) { return ($line.Length - $line.TrimStart().Length) }
$settingsHits = New-Object System.Collections.Generic.List[string]
$settingsNote = 'skipped (no #@module blocks)'
if ($blockNames.Count -gt 0) {
    # (T-363) every variable here has a scan name of its own: this block runs in script scope, and a
    # plain name ($all, $k, $p, $n, $m...) would overwrite the build's own (T-357 replaced $all, the
    # file list of step 3, with the lines of the last scanned file, and every build crashed in Rel)
    # (T-507) a CoreOwned part is the core's own logic loaded on demand (the setup's build steps, export / import:
    # they wrote saved data before they moved and redraw what they change themselves): not scanned. Every other
    # part (the options window, the diagnostics) is.
    $scanFiles = @(foreach ($scanMod in $modules.Keys) { if (-not $modules[$scanMod].coreOwned) { $modules[$scanMod].files } })
    $scanSkipped = @(foreach ($scanMod in $modules.Keys) { if ($modules[$scanMod].coreOwned) { $scanMod } })
    if ($script:orphan) { foreach ($scanOrphan in $script:orphan.Keys) { $scanFiles += @($script:orphan[$scanOrphan]) } }
    $rule1 = $scanStart + 'NS\.(db|acct)' + $scanTarget + $scanMore
    $rule1t = '(' + $scanTblFn + '|' + $scanLooksFn + ')NS\.(db|acct)\b'
    $rule2 = $scanStart + '(' + $scanGetters + ')\([^()]*(\([^()]*\)[^()]*)*\)' + $scanTarget + $scanMore
    $rule2t = '(' + $scanTblFn + '|' + $scanLooksFn + ')(' + $scanGetters + ')\('
    $bindRx = '\blocal\s+([A-Za-z_]\w*(\s*,\s*[A-Za-z_]\w*)*)\s*=\s*([^;]*)'
    $loopRx = '\bfor\s+[A-Za-z_]\w*\s*,\s*([A-Za-z_]\w*)\s+in\s+i?pairs\(\s*(NS\.BarList|NS\.SharedBars)\('
    $getterStart = '^\s*\(?\s*((' + $scanGetters + ')\(|NS\.(db|acct)\b)'
    foreach ($scanFile in $scanFiles) {
        if (-not $scanFile.ToLower().EndsWith('.lua')) { continue }
        $scanPath = Join-Path $src $scanFile
        if (-not (Test-Path -LiteralPath $scanPath -PathType Leaf)) { continue }
        $scanLines = [IO.File]::ReadAllLines($scanPath)
        $scanBound = @()                           # @{ name; indent; line; inline }
        for ($scanNo = 0; $scanNo -lt $scanLines.Count; $scanNo++) {
            $scanRaw = $scanLines[$scanNo]
            $scanCode = Get-ScanCode $scanRaw
            if (-not $scanCode.Trim()) { continue }
            $scanInd = Get-Indent $scanRaw
            # locals out of scope: a later line indented less than the binding, or any later line for an inline one
            $scanBound = @($scanBound | Where-Object { $_.line -eq $scanNo -or (-not $_.inline -and $scanInd -ge $_.indent) })
            if ($scanRaw -match '--\s*settings-ok:') { continue }
            $scanHit = $null
            if ($scanCode -match $rule1 -or $scanCode -match $rule1t) { $scanHit = 'NS.db / NS.acct' }
            elseif ($scanCode -match $rule2 -or $scanCode -match $rule2t) { $scanHit = 'getter call' }
            # new bindings on this line (a write later on the same line is caught below)
            foreach ($scanBind in [regex]::Matches($scanCode, $bindRx)) {
                $scanRhs = $scanBind.Groups[3].Value
                $scanNames = @($scanBind.Groups[1].Value -split '\s*,\s*')
                $scanIsGetter = $scanRhs -match $getterStart
                if (-not $scanIsGetter) {
                    # a field of a bound local: "local e = layout and layout[key]", "local g = c.glowAura or {}"
                    foreach ($scanB in $scanBound) {
                        $scanBx = [regex]::Escape($scanB.name)
                        if ($scanRhs -match ('^\s*\(?\s*' + $scanBx + '(\s*[\.\[]|\s+and\s+' + $scanBx + '\s*[\.\[])')) { $scanIsGetter = $true; break }
                    }
                }
                $scanInline = $scanCode.Substring(0, $scanBind.Index).Trim().Length -gt 0
                foreach ($scanNm in $scanNames) {
                    $scanBound = @($scanBound | Where-Object { $_.name -ne $scanNm })       # a new local hides an older one
                    if ($scanIsGetter -and $scanNm -ne 'w' -and $scanNm -ne '_') {
                        $scanBound += @{ name = $scanNm; indent = $scanInd; line = $scanNo; inline = $scanInline; at = $scanBind.Index }
                    }
                }
            }
            $scanLoop = [regex]::Match($scanCode, $loopRx)
            if ($scanLoop.Success) { $scanBound += @{ name = $scanLoop.Groups[1].Value; indent = $scanInd + 1; line = $scanNo; inline = $false; at = $scanLoop.Index } }
            if (-not $scanHit) {
                foreach ($scanB in $scanBound) {
                    $scanX = [regex]::Escape($scanB.name)
                    $scanRx = $scanStart + $scanX + $scanTarget + $scanMore
                    $scanRxt = '(' + $scanTblFn + '|' + $scanLooksFn + ')' + $scanX + '\b'
                    $scanText = $scanCode
                    if ($scanB.line -eq $scanNo) { $scanText = $scanCode.Substring($scanB.at) }       # only after the binding
                    if ($scanText -match $scanRx -or $scanText -match $scanRxt) { $scanHit = "local $($scanB.name)"; break }
                }
            }
            if ($scanHit) { $settingsHits.Add("${scanFile}:$($scanNo + 1) ($scanHit): $($scanRaw.Trim())") }
        }
    }
    $settingsNote = "$($settingsHits.Count) direct saved-setting writes in the options part"
    if ($scanSkipped.Count -gt 0) { $settingsNote += " (not scanned, CoreOwned: $($scanSkipped -join ', '))" }
    # (T-360) an error since the part writes through NS.Set / NS.SetEach / NS.Edit everywhere
    if ($settingsHits.Count -gt 0) { $errors.Add("$($settingsHits.Count) direct saved-setting write(s) in the options part: use NS.Set / NS.SetEach / NS.Edit (Core/Settings.lua), or add '-- settings-ok: <reason>' for a frame table") }
}

# (T-538, design T-528 step 7) packed-store reads: a profile or a spec's bar list may be kept packed (Core/Core.lua's
# store), so a part file never indexes .profiles[ or .specs[ itself; it goes through NS.ProfileTable /
# ProfileExists / ProfileList / ProfileSnapshot and NS.PeekSpec / SpecData / SpecBarCount / SpecHasBars. Every part
# is scanned (CoreOwned too). Exempt by name: the export / import payload tables (t.specs[, d.specs[, data.specs[,
# payload.specs[), which are plain data, never the saved store; and a line with "-- packed-ok: <reason>".
# $packedPending: lines a parallel task is changing (a warning until it lands; then remove the entry).
$packedPending = @()      # empty since T-542 (the Options name check uses NS.ProfileExists); add @{ file; text; why } while a task lands
$packedHits = New-Object System.Collections.Generic.List[string]
$packedNote = 'skipped (no #@module blocks)'
if ($blockNames.Count -gt 0) {
    $packedFiles = @(foreach ($packedMod in $modules.Keys) { $modules[$packedMod].files })
    if ($script:orphan) { foreach ($packedOrphan in $script:orphan.Keys) { $packedFiles += @($script:orphan[$packedOrphan]) } }
    $packedRx = '(?<recv>[A-Za-z_]\w*)?\s*\.\s*(?<key>profiles|specs)\s*\['
    $packedExempt = @('t', 'd', 'data', 'payload')
    foreach ($packedFile in $packedFiles) {
        if (-not $packedFile.ToLower().EndsWith('.lua')) { continue }
        $packedPath = Join-Path $src $packedFile
        if (-not (Test-Path -LiteralPath $packedPath -PathType Leaf)) { continue }
        $packedLines = [IO.File]::ReadAllLines($packedPath)
        for ($packedNo = 0; $packedNo -lt $packedLines.Count; $packedNo++) {
            $packedRaw = $packedLines[$packedNo]
            if ($packedRaw -match '--\s*packed-ok:') { continue }
            $packedCode = Get-ScanCode $packedRaw
            foreach ($packedM in [regex]::Matches($packedCode, $packedRx)) {
                if ($packedExempt -contains $packedM.Groups['recv'].Value) { continue }
                $packedRel = $packedFile -replace '\\', '/'
                $packedWait = $packedPending | Where-Object { $_.file -ieq $packedRel -and $_.text -eq $packedRaw.Trim() } | Select-Object -First 1
                if ($packedWait) { $warnings.Add("packed-store read ${packedRel}:$($packedNo + 1) left for $($packedWait.why)") }
                else { $packedHits.Add("${packedRel}:$($packedNo + 1): $($packedRaw.Trim())") }
                break
            }
        }
    }
    $packedNote = "$($packedHits.Count) part line(s) indexing .profiles[ / .specs["
    if ($packedHits.Count -gt 0) { $errors.Add("$($packedHits.Count) part line(s) index .profiles[ / .specs[ (the data may be packed): use NS.ProfileTable / ProfileSnapshot or NS.PeekSpec / SpecData, or add '-- packed-ok: <reason>'") }
}

Write-Host "Check $Toc"
Write-Host "  parts: core ($($coreFiles.Count) files)$(foreach ($m in $modules.Keys) { ", $m -> $($modules[$m].folder) ($($modules[$m].files.Count) files$(if ($modules[$m].lod) { ', LoadOnDemand' }))" })"
Write-Host "  luac -p: $luacNote"
Write-Host "  globals written: $setNote"
Write-Host "  luacheck: $luacheckNote"
Write-Host "  LuaLS: $lualsNote"
Write-Host "  guard check: $guardNote"
Write-Host "  settings writes: $settingsNote"
Write-Host "  packed-store reads: $packedNote"
foreach ($w in $warnings) { Write-Host "  warning: $w" -ForegroundColor Yellow }
foreach ($h in $lintHits) { Write-Host "  lint: $h" -ForegroundColor Yellow }
foreach ($h in $settingsHits) { Write-Host "  settings write: $h" -ForegroundColor Yellow }
foreach ($h in $packedHits) { Write-Host "  packed-store read: $h" -ForegroundColor Yellow }
foreach ($e in $errors)   { Write-Host "  FAIL: $e" -ForegroundColor Red }
if ($errors.Count -gt 0) { Write-Host "Check failed: $($errors.Count) problem(s)." -ForegroundColor Red; exit 1 }
Write-Host "Check passed." -ForegroundColor Green
if ($Check) { exit 0 }

# ---------------------------------------------------------------- 3. build into --Build\

# the build name (T-580): <version>-<git short SHA>[-dirty] for a test build, the plain version for -Release
$buildVersion = $version
$shipPaths = @(@($listedPath.Values | ForEach-Object { $_.Replace('\', '/') }) + @((Rel $Toc).Replace('\', '/'), 'Media'))
$git = Get-Command 'git' -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
$sha = $null; $dirty = $null
if ($git) {
    $ErrorActionPreference = 'Continue'
    $sha = "$(& $git.Source -C $src rev-parse --short HEAD 2>$null | Select-Object -First 1)".Trim()
    if ($LASTEXITCODE -ne 0) { $sha = $null }
    if ($sha) { $dirty = @(& $git.Source -C $src status --porcelain -- @shipPaths 2>$null).Count -gt 0 }
    $ErrorActionPreference = 'Stop'
}
if ($Release) {
    if ($dirty) {
        Write-Host "-Release refused: a shipped file has uncommitted changes (git status). Commit first; nothing was built." -ForegroundColor Red
        exit 1
    }
    if (-not $sha) { Write-Host "  warning: no git here, so -Release can't tell if shipped files changed" -ForegroundColor Yellow }
    Write-Host "Release build: version $buildVersion"
} elseif ($sha) {
    $buildVersion = "$version-$sha"
    if ($dirty) { $buildVersion += '-dirty' }
    Write-Host "Test build: version $buildVersion (-Release for the plain $version)"
} else {
    $buildVersion = "$version-local"
    Write-Host "  warning: no git commit found, test build named $buildVersion" -ForegroundColor Yellow
}
$category = $header['Category']
if (-not $category) { Write-Host "  warning: no ## Category in $(Split-Path $Toc -Leaf): the packed .tocs get none" -ForegroundColor Yellow }

$err = Remove-TreeSafe $buildDir
if ($err) { Write-Host "Can't clear --Build: $err" -ForegroundColor Red; exit 1 }
New-Item -ItemType Directory -Path $buildDir | Out-Null
$utf8 = New-Object System.Text.UTF8Encoding $false

function Copy-Into([string]$part, [string]$rel) {
    $to = Join-Path (Join-Path $buildDir $part) $rel
    $dir = Split-Path $to -Parent
    if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    Copy-Item -LiteralPath (Join-Path $src $rel) -Destination $to
}

# files that go into a part instead of the core
$inPart = @{}
foreach ($m in $modules.Keys) { foreach ($f in $modules[$m].files) { $inPart[$f.ToLower()] = $m } }

# core: every file that isn't skipped or in a part (like make_zip.ps1), and its .toc
$tocName = (Split-Path $Toc -Leaf)
$coreCount = 0
foreach ($f in $all) {
    $r = Rel $f.FullName
    if ($skipExt -contains $f.Extension.ToLower()) { continue }
    if ($r -match '(^|\\)\.') { continue }                 # dot files and folders: .editorconfig, .luarc.json, .luacheckrc, .lint-baseline.json (T-572)
    if ($inPart.ContainsKey($r.ToLower())) { continue }
    if ($f.Extension -ieq '.toc') { continue }            # written below
    Copy-Into $name $r
    $coreCount++
}
# the core .toc: the root .toc's core lines, with the build name in ## Version (the root .toc itself is not touched)
$coreToc = @($coreOut | ForEach-Object { if ($_ -match '^\s*##\s*Version\s*:') { "## Version: $buildVersion" } else { $_ } })
[IO.File]::WriteAllText((Join-Path (Join-Path $buildDir $name) "$name.toc"), (($coreToc -join "`r`n") + "`r`n"), $utf8)
$coreCount++
$built = @($name)
Write-Host "Built $name ($coreCount files)" -ForegroundColor Green

foreach ($m in $modules.Keys) {
    $mod = $modules[$m]
    if ($mod.files.Count -eq 0) { continue }
    $folder = $mod.folder
    $out = New-Object System.Collections.Generic.List[string]
    if ($header['Interface']) { $out.Add("## Interface: $($header['Interface'])") }
    $out.Add("## Title: $title $m")
    $out.Add("## Notes: The $m part of $name; loads when it is needed.")
    $out.Add("## Version: $buildVersion")
    if ($category) { $out.Add("## Category: $category") }
    $out.Add("## Dependencies: $name")
    if ($mod.lod) { $out.Add('## LoadOnDemand: 1') }
    $out.Add("## Group: $name")
    $out.Add('')
    foreach ($f in $mod.files) { $out.Add($f); Copy-Into $folder $f }
    New-Item -ItemType Directory -Path (Join-Path $buildDir $folder) -Force | Out-Null
    [IO.File]::WriteAllText((Join-Path (Join-Path $buildDir $folder) "$folder.toc"), (($out -join "`r`n") + "`r`n"), $utf8)
    $built += $folder
    Write-Host "Built $folder ($($mod.files.Count + 1) files)" -ForegroundColor Green
}

# ---------------------------------------------------------------- 4. zip (one top folder per part, "/" in entries)

Add-Type -AssemblyName System.IO.Compression
Add-Type -AssemblyName System.IO.Compression.FileSystem
if (-not (Test-Path -LiteralPath $OutDir)) { New-Item -ItemType Directory -Path $OutDir | Out-Null }
$zipPath = Join-Path (Resolve-Path -LiteralPath $OutDir).Path "$name-$buildVersion.zip"
if (Test-Path -LiteralPath $zipPath) { Remove-Item -LiteralPath $zipPath -Force }
$zipFiles = Get-TreeFiles $buildDir @()
$zip = [System.IO.Compression.ZipFile]::Open($zipPath, 'Create')
try {
    foreach ($f in $zipFiles) {
        $entry = $f.FullName.Substring($buildDir.Length + 1).Replace('\', '/')
        [void][System.IO.Compression.ZipFileExtensions]::CreateEntryFromFile($zip, $f.FullName, $entry, 'Optimal')
    }
} finally {
    $zip.Dispose()
}
$size = [math]::Round((Get-Item -LiteralPath $zipPath).Length / 1KB)
Write-Host "Made $zipPath  ($($zipFiles.Count) files, $size KB)" -ForegroundColor Green

# ---------------------------------------------------------------- 5. -Install (replaces each part's folder)

if ($Install.Count -gt 0) {
    $srcReal  = Resolve-RealPath $src
    # the game folder (holds _retail_, _xptr_, ...): -GameRoot, then NCDM_GAME_ROOT (or the old
    # MAB_GAME_ROOT), then the folder this repo sits in (<game>\_name_\Interface\AddOns\<repo>);
    # nothing else is guessed.
    # (PowerShell names ignore case: $root, never $gameRoot, or the -GameRoot value is lost)
    $root, $from = $null, $null
    $grVar, $grPath = Get-ToolEnv 'GAME_ROOT'
    if ($GameRoot) { $root, $from = $GameRoot, '-GameRoot' }
    elseif ($grPath) { $root, $from = $grPath, $grVar }
    else {
        $addonsDir = Split-Path $src -Parent
        $ifaceDir  = Split-Path $addonsDir -Parent
        $flavor    = Split-Path $ifaceDir -Parent
        if ((Split-Path $addonsDir -Leaf) -ieq 'AddOns' -and (Split-Path $ifaceDir -Leaf) -ieq 'Interface' -and
            $flavor -and (Split-Path $flavor -Leaf) -match '^_.+_$') {
            $root, $from = (Split-Path $flavor -Parent), 'the game folder this repo is in'
        }
        # no guessed default: a repo elsewhere (a clone, a worktree) installs only where it is told
    }
    if (-not $root -or -not (Test-Path -LiteralPath $root -PathType Container)) {
        $why = 'none found'
        if ($root) { $why = "$root (from $from) doesn't exist" }
        Write-Host "Install skipped: no game folder ($why). Give -GameRoot <folder holding _retail_, _xptr_...> or set NCDM_GAME_ROOT." -ForegroundColor Red
        exit 1
    }
    $root = (Resolve-Path -LiteralPath $root).Path
    Write-Host "Game folder: $root (from $from)"

    # first the plan: every target folder, and why one is skipped; nothing is touched yet
    $plan = New-Object System.Collections.Generic.List[object]
    foreach ($v in $Install) {
        $gf = '_' + $v + '_'
        if (-not (Test-Path -LiteralPath (Join-Path $root $gf))) {
            Write-Host "Skipped ${gf}: no such game folder" -ForegroundColor Yellow
            continue
        }
        $addons = Join-Path $root "$gf\Interface\AddOns"
        $selfThere = $false
        $mine = New-Object System.Collections.Generic.List[object]   # this game folder's copies
        $blocked = $false
        foreach ($part in $built) {             # the core comes first
            $dest = Join-Path $addons $part
            $destReal = Resolve-RealPath $dest
            if ((Test-Inside $destReal $srcReal) -or (Test-Inside $srcReal $destReal)) {
                Write-Host "Skipped ${gf}\${part}: that's this copy" -ForegroundColor Yellow
                if ($part -eq $name) { $selfThere = $true }
                continue
            }
            # this repo is that game's core: it loads every file already, so a part
            # copied next to it would load its files a second time
            if ($selfThere) {
                Write-Host "Skipped ${gf}\${part}: this repo is ${gf}'s $name and loads every file itself" -ForegroundColor Yellow
                continue
            }
            if (Test-Path -LiteralPath $dest) {
                $link = Find-Link $dest
                if ($link) { Write-Host "Skipped ${gf}\${part}: it holds a junction or symlink ($link); remove it by hand" -ForegroundColor Yellow; $blocked = $true; continue }
            }
            $mine.Add(@{ gf = $gf; part = $part; dest = $dest; addons = $addons })
        }
        # all parts or none: a new core next to an old part (or the reverse) would not work together
        if ($blocked -and $mine.Count -gt 0) {
            Write-Host "Skipped ${gf}: one of its folders can't be replaced, so none is" -ForegroundColor Yellow
        } else {
            foreach ($m in $mine) { $plan.Add($m) }
        }
        # a part this build doesn't make would still load there (left alone)
        $known = @("${name}_Options") + @(foreach ($m in $modules.Keys) { $modules[$m].folder }) | Select-Object -Unique
        foreach ($f in $known) {
            if ($built -notcontains $f -and (Test-Path -LiteralPath (Join-Path $addons $f))) {
                Write-Host "  note: ${gf} still has $f, which this build doesn't make" -ForegroundColor Yellow
            }
        }
        # (T-627) the folders from before the rename to NairodCDM: never deleted here (rule install.targets), but
        # if they are still there the old addon loads next to this one (two sets of bars, the old settings)
        foreach ($f in @('My_Aura_Bars', 'My_Aura_Bars_Options', 'My_Aura_Bars_Diag', 'My_Aura_Bars_Setup')) {
            if (Test-Path -LiteralPath (Join-Path $addons $f)) {
                Write-Host "  WARNING: ${gf} still has $f (the addon before the rename): delete or disable it, or both versions run" -ForegroundColor Yellow
            }
        }
    }
    if ($plan.Count -eq 0) { Write-Host "Nothing to install."; exit 0 }
    Write-Host "Folders to replace:"
    foreach ($p in $plan) {
        $state = 'new'
        if (Test-Path -LiteralPath $p.dest) { $state = 'replaced' }
        Write-Host "  $($p.dest)  ($state)"
    }

    # then the copies
    foreach ($p in $plan) {
        $err = Remove-TreeSafe $p.dest
        if ($err) { Write-Host "Skipped $($p.gf)\$($p.part): $err" -ForegroundColor Yellow; continue }
        if (-not (Test-Path -LiteralPath $p.addons)) { New-Item -ItemType Directory -Path $p.addons -Force | Out-Null }
        Copy-Item -LiteralPath (Join-Path $buildDir $p.part) -Destination $p.dest -Recurse
        Write-Host "Installed into $($p.dest)" -ForegroundColor Green
    }
}
exit 0
