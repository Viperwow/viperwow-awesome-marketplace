# Installs the plugins of viperwow-awesome-marketplace for Claude Code and Codex, user-wide,
# with the tools they need. Tools come from mise at the versions and sha256 sums in install/mise.lock.
#
#   irm https://raw.githubusercontent.com/Viperwow/viperwow-awesome-marketplace/main/install.ps1 | iex
#   & ([scriptblock]::Create((irm .../install.ps1))) -Yes      install without the question
#   & ([scriptblock]::Create((irm .../install.ps1))) -DryRun   only show what would be installed
#
# VIPERWOW_SOURCE: a checkout of the repository to install from instead of GitHub.
# VIPERWOW_YES=1 works like -Yes. A tool that is already there and meets the plugins' needs stays as it is.
# Windows PowerShell 5.1 or PowerShell 7. It never calls exit, so `irm | iex` cannot close your window.
param([switch]$Yes, [switch]$DryRun)

& {
param([bool]$Yes, [bool]$DryRun)
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version 2
$ProgressPreference = 'SilentlyContinue'
try { [Console]::OutputEncoding = [Text.Encoding]::UTF8 } catch { }
[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
if ($env:VIPERWOW_YES -eq '1') { $Yes = $true }

$Name = 'viperwow-awesome-marketplace'
$Repo = "Viperwow/$Name"
$Source = if ($env:VIPERWOW_SOURCE) { $env:VIPERWOW_SOURCE } else { "https://raw.githubusercontent.com/$Repo/main" }
$OnWindows = -not (Test-Path variable:IsWindows) -or $IsWindows
if ($OnWindows) {
  $Data = Join-Path $env:LOCALAPPDATA $Name
  $State = $Data
} else {  # only for testing this script on Linux or macOS
  $Data = Join-Path $HOME ".local/share/$Name"
  $State = Join-Path $HOME ".local/state/$Name"
}
$MiseDir = Join-Path $Data 'mise'
$Bin = Join-Path $Data 'bin'
$Tmp = Join-Path ([IO.Path]::GetTempPath()) "$Name.$([guid]::NewGuid().ToString('N').Substring(0, 8))"
$Start = Get-Date
New-Item -ItemType Directory -Force -Path $Tmp, $Bin, (Join-Path $State 'logs') | Out-Null
$LogName = (Get-Date -Format 'yyyy-MM-dd_HH-mm-ss') + '.log'
$Log = Join-Path $State "logs/$LogName"
New-Item -ItemType File -Force -Path $Log | Out-Null
$Latest = Join-Path $State 'latest.log'
Remove-Item -Force -ErrorAction SilentlyContinue $Latest
# a hard link needs no admin rights, unlike a symbolic link on Windows
try { New-Item -ItemType HardLink -Path $Latest -Target $Log | Out-Null } catch { Copy-Item $Log $Latest }
$Tty = -not [Console]::IsOutputRedirected
$Tab = "`t"
# non-ASCII signs as code points, so the file stays ASCII
$Dash = [string][char]0x2014; $Yes1 = [string][char]0x2713; $No1 = [string][char]0x2717; $Dot = [string][char]0x00B7

# ---------- small helpers ----------

function Write-Log($Scope, $Level, $Message) {
  $line = '[{0}] [{1}/{2}]: {3}' -f (Get-Date -Format 'HH:mm:ss'), $Scope, $Level, $Message
  [IO.File]::AppendAllText($Log, $line + [Environment]::NewLine)
}
function Write-LogFile($Scope, $Path) {
  if (Test-Path $Path) { foreach ($l in [IO.File]::ReadAllLines($Path)) { Write-Log $Scope INFO $l } }
}
function Test-Command($Cmd) { [bool](Get-Command $Cmd -ErrorAction SilentlyContinue) }

# run a native command with no stdin, log its output, return $true when it succeeds
function Invoke-Quiet($Scope, $Exe, [string[]]$Arguments) {
  $out = Join-Path $Tmp 'out'
  $eap = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
  try {
    $null | & $Exe @Arguments *> $out
    $ok = $LASTEXITCODE -eq 0
  } catch { Set-Content $out $_.ToString(); $ok = $false }
  finally { $ErrorActionPreference = $eap }
  Write-LogFile $Scope $out
  return $ok
}
function Get-Output($Exe, [string[]]$Arguments) {
  $eap = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
  try { return ($null | & $Exe @Arguments 2>$null | Out-String) } catch { return '' } finally { $ErrorActionPreference = $eap }
}

# the first x.y or x.y.z in a command's --version output, or ''
function Get-Version($Cmd) {
  if (-not (Test-Command $Cmd)) { return '' }
  $text = Get-Output $Cmd @('--version')
  if ($text -match '(\d+\.\d+(\.\d+)?)') { return $Matches[1] }
  return ''
}
function Test-AtLeast($A, $B) {
  $x = $A.Split('.'); $y = $B.Split('.')
  for ($i = 0; $i -lt 3; $i++) {
    $p = 0; $q = 0
    if ($i -lt $x.Count) { [int]::TryParse($x[$i], [ref]$p) | Out-Null }
    if ($i -lt $y.Count) { [int]::TryParse($y[$i], [ref]$q) | Out-Null }
    if ($p -gt $q) { return $true }; if ($p -lt $q) { return $false }
  }
  return $true
}
# does VERSION meet RANGE: * any, >=X, or an exact X
function Test-Meets($Version, $Range) {
  if (-not $Version) { return $false }
  if ($Range -eq '*' -or -not $Range) { return $true }
  if ($Range.StartsWith('>=')) { return (Test-AtLeast $Version $Range.Substring(2)) }
  return (Test-AtLeast $Version $Range) -and (Test-AtLeast $Range $Version)
}
function Get-File($PathInRepo, $Destination) {
  New-Item -ItemType Directory -Force -Path (Split-Path $Destination) | Out-Null
  if (Test-Path -PathType Container $Source) { Copy-Item (Join-Path $Source $PathInRepo) $Destination }
  else { Invoke-WebRequest -UseBasicParsing -Uri "$Source/$PathInRepo" -OutFile $Destination }
}
function Get-Plural($N, $One, $Many) { if ($N -eq 1) { "$N $One" } else { "$N $Many" } }
function Get-Dash($V) { if ($V -eq '-' -or -not $V) { $Dash } else { $V } }

# a table: the first row is the header; centered columns are 1-based
function Write-Table($Title, [object[]]$Rows, [int[]]$Center = @()) {
  Write-Host $Title
  $n = $Rows[0].Count
  $w = @(0) * $n
  foreach ($r in $Rows) { for ($i = 0; $i -lt $n; $i++) { if ("$($r[$i])".Length -gt $w[$i]) { $w[$i] = "$($r[$i])".Length } } }
  for ($k = 0; $k -lt $Rows.Count; $k++) {
    $cells = for ($i = 0; $i -lt $n; $i++) {
      $s = "$($Rows[$k][$i])"
      if ($k -gt 0 -and $Center -contains ($i + 1)) { $l = [int][math]::Floor(($w[$i] - $s.Length) / 2); (' ' * $l + $s).PadRight($w[$i]) }
      else { $s.PadRight($w[$i]) }
    }
    Write-Host ('  ' + ($cells -join '  ')).TrimEnd()
    if ($k -eq 0) { Write-Host ('  ' + (($w | ForEach-Object { [string][char]0x2500 * $_ }) -join '  ')) }
  }
}

# ---------- progress lines, cargo style ----------

$script:Done = 0; $script:Total = 0; $script:Running = @(); $script:BarWidth = 0
function Clear-Bar { if ($Tty -and $script:BarWidth -gt 0) { [Console]::Write("`r" + (' ' * $script:BarWidth) + "`r"); $script:BarWidth = 0 } }
function Show-Bar {
  if (-not $Tty -or $script:Total -eq 0) { return }
  $n = [int][math]::Floor(25 * $script:Done / $script:Total)
  $fill = '=' * $n; if ($n -lt 25) { $fill += '>' }
  $now = if ($script:Running.Count) { ': ' + ($script:Running -join ', ') } else { '' }
  $text = ' Installing [{0}] {1}/{2}{3}' -f $fill.PadRight(25), $script:Done, $script:Total, $now
  $max = [Console]::WindowWidth - 1
  if ($max -gt 10 -and $text.Length -gt $max) { $text = $text.Substring(0, $max) }
  [Console]::Write($text); $script:BarWidth = $text.Length
}
function Write-Event($Verb, $Text) {
  $color = switch ($Verb) { 'Installed' { 'Green' } 'Failed' { 'Red' } 'Skipped' { 'Yellow' } default { 'White' } }
  $level = switch ($Verb) { 'Failed' { 'ERROR' } 'Skipped' { 'WARN' } default { 'INFO' } }
  Clear-Bar
  Write-Host $Verb.PadLeft(11) -ForegroundColor $color -NoNewline
  Write-Host " $Text"
  Write-Log main $level "$Verb $Text"
  Show-Bar
}
function Add-Running($X) { $script:Running += $X }
function Complete-Step($X) { $script:Done++; $script:Running = @($script:Running | Where-Object { $_ -ne $X }) }

try {
# ---------- what is there ----------

function Update-SessionPath {
  $user = [Environment]::GetEnvironmentVariable('Path', 'User')
  $machine = [Environment]::GetEnvironmentVariable('Path', 'Machine')
  if ($OnWindows) { $env:Path = (@($Bin, $user, $machine) | Where-Object { $_ }) -join ';' }
  elseif (-not ($env:PATH.Split(':') -contains $Bin)) { $env:PATH = "$Bin" + ':' + $env:PATH }
}
Update-SessionPath
$Sep = [IO.Path]::PathSeparator

$arch = if ($OnWindows) { if ($env:PROCESSOR_ARCHITECTURE -eq 'ARM64') { 'arm64' } else { 'x64' } }
        elseif ((uname -m) -match 'arm64|aarch64') { 'arm64' } else { 'x64' }
if ($OnWindows) {
  $ver = [Environment]::OSVersion.Version
  $osName = if ($ver.Build -ge 22000) { 'windows 11' } else { "windows $($ver.Major)" }
  $Hostline = "$osName $arch"
} else { $Hostline = "$((uname -s).ToLower()) $arch" }

$Agents = @(); $agentText = @()
if (Test-Command claude) { $Agents += 'claude'; $agentText += "claude code $(Get-Version claude)" }
if (Test-Command codex) { $Agents += 'codex'; $agentText += "codex $(Get-Version codex)" }
$agentLine = if ($agentText.Count) { $agentText -join ', ' } else { 'none' }
Write-Log main INFO "$Name install started"
Write-Log main INFO "host $Hostline, agents $agentLine, source $Source"
if (-not $Agents.Count) { throw 'install Claude Code or Codex first, then run this again' }

try { Get-File '.claude-plugin/marketplace.json' (Join-Path $Tmp 'marketplace.json') } catch { throw "cannot read the catalog from $Source" }
foreach ($f in 'dependencies.tsv', 'plugins.tsv', 'mise.lock', 'mise-release.sha256') {
  try { Get-File "install/$f" (Join-Path $Tmp "install/$f") } catch { throw "cannot read install/$f from $Source" }
}
$Catalog = (Get-Content -Raw -Encoding UTF8 (Join-Path $Tmp 'marketplace.json') | ConvertFrom-Json).plugins
$Plugins = @($Catalog | ForEach-Object { $_.name })
if (-not $Plugins.Count) { throw 'the catalog lists no plugins' }

function Read-Tsv($Path) {
  Get-Content -Encoding UTF8 $Path | Where-Object { $_ -and -not $_.StartsWith('#') } | ForEach-Object { , ($_.Split("`t")) }
}
# dependencies, in the order of the file
$Deps = [ordered]@{}
foreach ($f in (Read-Tsv (Join-Path $Tmp 'install/dependencies.tsv'))) {
  if ($f[7] -ne '-' -and $Plugins -notcontains $f[7]) { continue }
  $Deps[$f[0]] = @{ Tool = $f[0]; Type = $f[1]; Req = $f[2]; Ver = $f[3]; Src = $f[4]; Mise = $f[5]; Needs = $f[6]; Plugin = $f[7]
    Cur0 = ''; Status0 = ''; Act = ''; Target = ''; ShowSrc = ''; Result = ''; Reason = ''; Cur1 = '' }
}
function Get-Cmd($Tool) { switch ($Tool) { 'npm/npx' { 'npm' } 'uv/uvx' { 'uv' } default { $Tool } } }
$MiseData = if ($env:MISE_DATA_DIR) { $env:MISE_DATA_DIR } elseif ($OnWindows) { Join-Path $env:LOCALAPPDATA 'mise' } else { Join-Path $HOME '.local/share/mise' }
function Test-Ours($Tool) {  # a tool is ours when it sits in mise's installs or in our bin folder
  $c = Get-Command (Get-Cmd $Tool) -ErrorAction SilentlyContinue | Select-Object -First 1
  if (-not $c) { return $false }
  return $c.Source.StartsWith($Data) -or $c.Source.StartsWith($MiseData)
}
function Get-DepVersion($Tool) { Get-Version (Get-Cmd $Tool) }

# plan the dependencies
foreach ($d in $Deps.Values) {
  $cur = Get-DepVersion $d.Tool
  $d.Cur0 = if ($cur) { $cur } else { '-' }
  $d.Status0 = if (-not $cur) { 'not installed' } elseif (Test-Meets $cur $d.Req) { 'installed' } else { 'outdated' }
}
# npm/npx comes with node: a missing npm means a new node, and a new node brings a new npm
if ($Deps['npm/npx'].Status0 -ne 'installed' -and $Deps['node'].Status0 -eq 'installed') { $Deps['node'].Status0 = 'outdated' }
if ($Deps['node'].Status0 -ne 'installed' -and $Deps['npm/npx'].Status0 -eq 'installed') { $Deps['npm/npx'].Status0 = 'outdated' }
foreach ($d in $Deps.Values) {
  if ($d.Status0 -eq 'installed') {
    $d.Act = 'keep'; $d.Target = $d.Cur0
    $d.ShowSrc = if (Test-Ours $d.Tool) { $d.Src } else { $Dash }
  } else {
    $d.Act = 'install'; $d.Target = $d.Ver; $d.ShowSrc = $d.Src
    if ($d.Tool -eq 'git') { $d.Target = '*'; $d.ShowSrc = if (Test-Command winget) { 'winget' } else { $Dash } }
  }
}
# display order: the rows for every run as in the file, then the rest by status and name
$rank = @{ 'installed' = 0; 'not installed' = 1; 'outdated' = 2 }
$Order = @($Deps.Values | Where-Object { $_.Plugin -eq '-' } | ForEach-Object { $_.Tool })
$Order += @($Deps.Values | Where-Object { $_.Plugin -ne '-' } | Sort-Object { $rank[$_.Status0] }, { $_.Tool } | ForEach-Object { $_.Tool })

# plugins: what each one has, and whether every agent here has it at the pinned commit
$ClaudeFile = Join-Path $(if ($env:CLAUDE_CONFIG_DIR) { $env:CLAUDE_CONFIG_DIR } else { Join-Path $HOME '.claude' }) 'plugins/installed_plugins.json'
function Get-ClaudeInstalled($P) {  # the user-scope entry, or $null
  if (-not (Test-Path $ClaudeFile)) { return $null }
  $all = (Get-Content -Raw -Encoding UTF8 $ClaudeFile | ConvertFrom-Json).plugins
  if (-not $all) { return $null }
  $entries = $all.PSObject.Properties | Where-Object { $_.Name -eq "$P@$Name" } | ForEach-Object { $_.Value }
  return @($entries | Where-Object { (Get-Prop $_ 'scope') -eq 'user' }) | Select-Object -First 1
}
$script:CodexList = @()
function Update-CodexList { $script:CodexList = (Get-Output codex @('plugin', 'list')) -split "`r?`n" }
function Get-CodexInstalled($P) {  # its version, '?' when installed without one, or ''
  foreach ($l in $script:CodexList) {
    $w = -split $l
    if ($w.Count -ge 2 -and $w[0] -eq "$P@$Name" -and $w[1] -like 'installed*') {
      foreach ($x in $w[2..($w.Count - 1)]) { if ($x -match '^\d+\.\d') { return $x } }
      return '?'
    }
  }
  return ''
}
function Get-Prop($O, $N) { if ($O -and $O.PSObject.Properties[$N]) { return $O.PSObject.Properties[$N].Value } return $null }
function Test-Commit($V) { $V -match '^[0-9a-f]{7}$' }

$PluginRows = [ordered]@{}
if ($Agents -contains 'codex') { Update-CodexList }
$ptsv = @{}; foreach ($f in (Read-Tsv (Join-Path $Tmp 'install/plugins.tsv'))) { $ptsv[$f[0]] = $f }
foreach ($c in $Catalog) {
  $p = $c.name; $sha = $c.source.sha
  $row = @{ Name = $p; Sha = $sha; Parts = [ordered]@{}; Req = ''; Dep = ''; Cur0 = ''; Status0 = ''; Result = ''; Cur1 = '' }
  $f = $ptsv[$p]
  $row.Req = if ($f) { $f[1] } else { $sha.Substring(0, 7) }
  $dep = @()
  if ($f) {
    foreach ($part in $f[2..($f.Count - 1)]) {
      $pn, $needs = $part.Split('=', 2)
      $list = if ($needs) { @($needs.Split(',')) } else { @() }
      $row.Parts[$pn] = $list
      foreach ($n in $list) { $t = ($n -split '>=')[0]; if ($dep -notcontains $t) { $dep += $t } }
    }
  }
  $row.Dep = if ($dep.Count) { $dep -join ', ' } else { $Dash }
  $st = 'installed'; $cur = ''
  foreach ($a in $Agents) {
    if ($a -eq 'claude') {
      $e = Get-ClaudeInstalled $p
      if (-not $e) { $st = 'not installed'; continue }
      $v = "$(Get-Prop $e 'version')"; $s = "$(Get-Prop $e 'gitCommitSha')"
      if ((Test-Commit $row.Req) -or $v -eq 'unknown' -or -not $v) { $v = $s.Substring(0, [math]::Min(7, $s.Length)) }
      $cur = $v
      if ($s -ne $sha -and $st -eq 'installed') { $st = 'outdated' }
    } else {
      $v = Get-CodexInstalled $p
      if (-not $v) { $st = 'not installed'; continue }
      if ($v -eq '?') { $v = $row.Req }
      if (-not $cur) { $cur = $v }
      if ($v -ne $row.Req -and $st -eq 'installed') { $st = 'outdated' }
    }
  }
  $row.Cur0 = if ($cur) { $cur } else { '-' }
  $row.Status0 = $st
  $PluginRows[$p] = $row
}

function Write-Header([bool]$WithLog) {
  Write-Host $Name
  Write-Host "host: $Hostline $Dot agents: $agentLine"
  if ($WithLog) {
    $l = $Latest; if ($OnWindows) { $l = $l.Replace($env:LOCALAPPDATA, '%LOCALAPPDATA%') } else { $l = $l.Replace($HOME, '~') }
    Write-Host "log: $l"
  }
  Write-Host ''
}
function Write-Deps([bool]$Final) {
  $rows = @(, @('tool', 'type', 'required', 'current', 'target', 'source', 'status'))
  foreach ($t in $Order) {
    $d = $Deps[$t]
    if ($Final) { $cur = $d.Cur1; $st = $d.Result } else { $cur = $d.Cur0; $st = $d.Status0 }
    $rows += , @($t, $d.Type, $d.Req, (Get-Dash $cur), $d.Target, $d.ShowSrc, $st)
  }
  Write-Table 'dependencies' $rows
}
function Write-Plugins([bool]$Final) {
  $rows = @(, @('plugin', 'required', 'current', 'target', 'depends on', 'status'))
  foreach ($r in $PluginRows.Values) {
    if ($Final) { $cur = $r.Cur1; $st = $r.Result } else { $cur = $r.Cur0; $st = $r.Status0 }
    $rows += , @($r.Name, $r.Req, (Get-Dash $cur), $r.Req, $r.Dep, $st)
  }
  Write-Table 'plugins' $rows
}

$nDeps = @($Deps.Values | Where-Object { $_.Act -eq 'install' }).Count
$nPlug = @($PluginRows.Values | Where-Object { $_.Status0 -ne 'installed' }).Count
$script:Total = $nDeps + $nPlug
foreach ($t in $Order) { Write-Log main INFO "found $t $($Deps[$t].Cur0): $($Deps[$t].Status0)" }
foreach ($r in $PluginRows.Values) { Write-Log main INFO "found plugin $($r.Name) $($r.Cur0): $($r.Status0)" }

Write-Header $false
Write-Deps $false
Write-Host ''
Write-Plugins $false
Write-Host ''
if ($script:Total -eq 0) { Write-Host 'Everything is installed.'; Write-Log main INFO 'nothing to install'; return }
$dw = Get-Plural $nDeps 'dependency' 'dependencies'; $pw = Get-Plural $nPlug 'plugin' 'plugins'
if ($nDeps -eq 0) { Write-Host "Will install $pw." } elseif ($nPlug -eq 0) { Write-Host "Will install $dw." } else { Write-Host "Will install $dw and $pw." }
if ($DryRun) { return }
if (-not $Yes) {
  if ([Console]::IsInputRedirected) { throw 'there is no terminal to ask on: run it again with -Yes or VIPERWOW_YES=1' }
  $answer = Read-Host 'Continue? [Y/n]'
  if ($answer -and $answer -notmatch '^[Yy]') { Write-Log main INFO 'stopped by the user'; return }
} else { Write-Host 'Continue? [Y/n] y' }
Write-Host ''

# ---------- install ----------

function Set-Result($Tool, $Result, $Reason = '') { $Deps[$Tool].Result = $Result; $Deps[$Tool].Reason = $Reason }
function Test-Ready($Tool) { $Deps.Contains($Tool) -and $Deps[$Tool].Result -eq 'installed' }
foreach ($d in $Deps.Values) { if ($d.Act -eq 'keep') { Set-Result $d.Tool 'installed' } }

# git, from winget
if ($Deps['git'].Act -eq 'install') {
  Add-Running 'git'; Write-Event 'Downloading' 'git with winget'
  $ok = (Test-Command winget) -and (Invoke-Quiet git winget @('install', '--id', 'Git.Git', '-e', '--silent', '--accept-package-agreements', '--accept-source-agreements'))
  Complete-Step 'git'
  Update-SessionPath
  if ($ok -and (Test-Command git)) { Set-Result git installed; Write-Event 'Installed' "git v$(Get-Version git)" }
  else { Set-Result git failed 'winget could not install it'; Write-Event 'Failed' 'git: winget could not install it' }
}

# mise, from its GitHub release, checked against install/mise-release.sha256
if ($Deps['mise'].Act -eq 'install') {
  $v = $Deps['mise'].Ver
  $asset = if ($OnWindows) { "mise-v$v-windows-$arch.zip" } elseif ((uname -s) -eq 'Darwin') { "mise-v$v-macos-$arch.tar.gz" } else { "mise-v$v-linux-$arch.tar.gz" }
  $file = Join-Path $Tmp $asset
  Add-Running 'mise'; Write-Event 'Downloading' "mise v$v"
  try {
    Invoke-WebRequest -UseBasicParsing -Uri "https://github.com/jdx/mise/releases/download/v$v/$asset" -OutFile $file
    Write-Event 'Verifying' "mise v$v"
    $want = ''
    foreach ($l in (Get-Content (Join-Path $Tmp 'install/mise-release.sha256'))) { $w = -split $l; if ($w.Count -eq 2 -and $w[1] -eq $asset) { $want = $w[0] } }
    $got = (Get-FileHash -Algorithm SHA256 $file).Hash.ToLower()
    if ($want -and $want -eq $got) {
      Write-Log mise INFO "sha256:$got matches install/mise-release.sha256"
      $x = Join-Path $Tmp 'mise-x'
      if ($asset.EndsWith('.zip')) { Expand-Archive -Force $file $x; Copy-Item -Force (Join-Path $x 'mise/bin/mise.exe') $Bin }
      else { New-Item -ItemType Directory -Force $x | Out-Null; tar -xzf $file -C $x; Copy-Item -Force (Join-Path $x 'mise/bin/mise') $Bin }
      Set-Result mise installed
    } else {
      Write-Log mise ERROR "expected sha256:$want"; Write-Log mise ERROR "actual   sha256:$got"
      Set-Result mise failed 'sha256 does not match install/mise-release.sha256'
    }
  } catch { Write-Log mise ERROR $_.ToString(); Set-Result mise failed "could not download $asset" }
  Complete-Step 'mise'
  if (Test-Ready mise) { Write-Event 'Installed' "mise v$v" } else { Write-Event 'Failed' "mise v${v}: $($Deps['mise'].Reason)" }
}
$Mise = $null
if (Test-Ready mise) { $Mise = (Get-Command mise | Select-Object -First 1).Source }

# tools from mise: each in its own process, all at once unless one waits for another
$env:MISE_TRUSTED_CONFIG_PATHS = $MiseDir
$env:MISE_GLOBAL_CONFIG_FILE = Join-Path $MiseDir 'global.toml'
$env:MISE_CEILING_PATHS = $Data
$env:MISE_YES = '1'
function Initialize-MiseDir {
  New-Item -ItemType Directory -Force $MiseDir | Out-Null
  Set-Content -Path $env:MISE_GLOBAL_CONFIG_FILE -Value ''
  Copy-Item -Force (Join-Path $Tmp 'install/mise.lock') (Join-Path $MiseDir 'mise.lock')
  # npm tools keep their locked dependency tree next to the lock
  foreach ($m in (Select-String -Path (Join-Path $MiseDir 'mise.lock') -Pattern 'aube = \{ path = "([^"]+)"')) {
    $dir = $m.Matches[0].Groups[1].Value
    foreach ($f in 'package.json', 'aube-lock.yaml') { Get-File "install/$dir/$f" (Join-Path $MiseDir "$dir/$f") }
  }
  $toml = Join-Path $MiseDir 'mise.toml'
  $old = if (Test-Path $toml) { Get-Content $toml } else { @() }
  $lines = @("# Written by the $Name installer: the tools it installed with mise.", '[tools]')
  foreach ($t in $Order) {
    $d = $Deps[$t]
    if ($d.Mise -eq '-') { continue }
    if ($d.Act -eq 'install') { $lines += ('"{0}" = "{1}"' -f $d.Mise, $d.Ver) }
    elseif (Test-Ours $t) { $lines += @($old | Where-Object { $_.StartsWith("`"$($d.Mise)`" = ") }) }
  }
  Set-Content -Path $toml -Value $lines -Encoding ASCII
}
function Get-MiseReason($Path) {
  $text = if (Test-Path $Path) { Get-Content $Path } else { @() }
  if ($text -match 'Checksum mismatch') { return 'sha256 does not match mise.lock' }
  $e = @($text | Where-Object { $_ -match 'ERROR' }) | Select-Object -First 1
  if ($e) { return ($e -replace '^.*ERROR\s*', '').Substring(0, [math]::Min(100, ($e -replace '^.*ERROR\s*', '').Length)) }
  return 'mise could not install it, see the log'
}
function Add-MisePaths {
  $paths = (Get-Output $Mise @('-C', $MiseDir, 'bin-paths')) -split "`r?`n" | Where-Object { $_ }
  if ($paths) { $env:PATH = (@($paths) + $env:PATH) -join $Sep }
}

$pending = @($Order | Where-Object { $Deps[$_].Act -eq 'install' -and $Deps[$_].Mise -ne '-' })
$Empty = Join-Path $Tmp 'empty'; New-Item -ItemType File -Force $Empty | Out-Null
if ($pending.Count -and $Mise) { Initialize-MiseDir }
$jobs = @{}
while ($pending.Count -or $jobs.Count) {
  $left = @()
  foreach ($t in $pending) {
    $d = $Deps[$t]; $need = $d.Needs
    if ($need -eq '-' -or (Test-Ready $need)) {
      if (-not $Mise) { Set-Result $t skipped 'needs mise'; Complete-Step $t; Write-Event 'Skipped' "$t v$($d.Ver): needs mise"; continue }
      $k = $t -replace '[^A-Za-z0-9]', '_'
      $jobs[$t] = Start-Process -FilePath $Mise -ArgumentList @('install', '--locked', $d.Mise) -WorkingDirectory $MiseDir `
        -NoNewWindow -PassThru -RedirectStandardOutput (Join-Path $Tmp "job.$k.out") -RedirectStandardError (Join-Path $Tmp "job.$k") `
        -RedirectStandardInput $Empty
      Add-Running $t; Write-Event 'Downloading' "$t v$($d.Ver)"
    } elseif ($Deps[$need].Result -or -not $jobs.Count) {
      Set-Result $t skipped "needs $need"; Complete-Step $t; Write-Event 'Skipped' "$t v$($d.Ver): needs $need"
    } else { $left += $t }
  }
  $pending = $left
  if (-not $jobs.Count) { continue }
  Start-Sleep -Milliseconds 200
  foreach ($t in @($jobs.Keys)) {
    $proc = $jobs[$t]
    if (-not $proc.HasExited) { continue }
    $proc.WaitForExit(); $rc = $proc.ExitCode
    $jobs.Remove($t)
    $k = $t -replace '[^A-Za-z0-9]', '_'
    Write-LogFile mise (Join-Path $Tmp "job.$k.out"); Write-LogFile mise (Join-Path $Tmp "job.$k")
    Complete-Step $t
    $d = $Deps[$t]
    if ($rc -eq 0) { Set-Result $t installed; Add-MisePaths; Write-Event 'Installed' "$t v$($d.Ver)" }
    else { Set-Result $t failed (Get-MiseReason (Join-Path $Tmp "job.$k")); Write-Event 'Failed' "$t v$($d.Ver): $($d.Reason)" }
    # npm/npx is not a mise tool: it comes with node
    if ($t -eq 'node' -and $Deps['npm/npx'].Act -eq 'install') {
      Complete-Step 'npm/npx'; $nv = $Deps['npm/npx'].Ver
      if ($rc -eq 0) { Set-Result 'npm/npx' installed; Write-Event 'Installed' "npm/npx v$nv" }
      else { Set-Result 'npm/npx' skipped 'needs node'; Write-Event 'Skipped' "npm/npx v${nv}: needs node" }
    }
  }
}
if ($Deps['npm/npx'].Act -eq 'install' -and -not $Deps['npm/npx'].Result) {
  Set-Result 'npm/npx' skipped 'needs node'; Complete-Step 'npm/npx'; Write-Event 'Skipped' "npm/npx v$($Deps['npm/npx'].Ver): needs node"
}

# PATH for new terminals: the user PATH gets our bin folders first, the old ones of ours go
if ($Mise -and (Test-Path (Join-Path $MiseDir 'mise.toml'))) {
  $paths = @((Get-Output $Mise @('-C', $MiseDir, 'bin-paths')) -split "`r?`n" | Where-Object { $_ }) + $Bin
  if ($OnWindows) {
    $user = [Environment]::GetEnvironmentVariable('Path', 'User')
    $keep = @(if ($user) { $user.Split(';') | Where-Object { $_ -and -not $_.StartsWith($Data) -and -not $_.StartsWith((Join-Path $MiseData 'installs')) } })
    [Environment]::SetEnvironmentVariable('Path', ((@($paths) + $keep) -join ';'), 'User')
    Write-Log main INFO 'PATH for new terminals: the user PATH'
  } else { Write-Log main INFO "PATH for new shells is not written on this system: $($paths -join ':')" }
  $env:PATH = (@($paths) + $env:PATH) -join $Sep
}

# plugins, one at a time: an agent keeps all of them in one settings file
$market = if (Test-Path -PathType Container $Source) { $Source } else { $Repo }
$marketReady = @()
foreach ($r in $PluginRows.Values) {
  $p = $r.Name; $st = $r.Status0
  $v = if (Test-Commit $r.Req) { $r.Req } else { "v$($r.Req)" }
  if ($st -eq 'installed') { $r.Result = 'installed'; continue }
  if (-not (Test-Ready git)) { $r.Result = 'skipped'; Complete-Step $p; Write-Event 'Skipped' "$p ${v}: needs git"; continue }
  Add-Running $p; Write-Event 'Downloading' "$p $v"
  $ok = $true; $why = 'the agent could not install it, see the log'
  foreach ($a in $Agents) {
    if ($marketReady -notcontains $a) {
      $marketReady += $a
      if ($a -eq 'claude') {
        Invoke-Quiet claude claude @('plugin', 'marketplace', 'add', $market) | Out-Null
        Invoke-Quiet claude claude @('plugin', 'marketplace', 'update', $Name) | Out-Null
      } else {
        Invoke-Quiet codex codex @('plugin', 'marketplace', 'add', $market) | Out-Null
        if ($market -eq $Repo) { Invoke-Quiet codex codex @('plugin', 'marketplace', 'upgrade', $Name) | Out-Null }
      }
    }
    if ($a -eq 'claude') {
      if (-not (Invoke-Quiet claude claude @('plugin', 'install', "$p@$Name", '--scope', 'user'))) { $ok = $false }
      if ($st -eq 'outdated' -and -not (Invoke-Quiet claude claude @('plugin', 'update', "$p@$Name", '--scope', 'user'))) { $ok = $false }
    } elseif (-not (Invoke-Quiet codex codex @('plugin', 'add', "$p@$Name"))) { $ok = $false }
  }
  if ($ok -and $Agents -contains 'claude') {
    Write-Event 'Verifying' "$p $v"
    $e = Get-ClaudeInstalled $p
    $s = "$(Get-Prop $e 'gitCommitSha')"
    if ($s -ne $r.Sha) { $ok = $false; $why = "commit $(if ($s) { $s.Substring(0, 7) } else { 'none' }) does not match the catalog" }
  }
  Complete-Step $p
  if ($ok) { $r.Result = 'installed'; Write-Event 'Installed' "$p $v" } else { $r.Result = 'failed'; Write-Event 'Failed' "$p ${v}: $why" }
}
Clear-Bar

# ---------- result ----------

foreach ($d in $Deps.Values) { $cur = Get-DepVersion $d.Tool; $d.Cur1 = if ($cur) { $cur } else { '-' } }
foreach ($r in $PluginRows.Values) { $r.Cur1 = if ($r.Result -eq 'installed') { $r.Req } else { $r.Cur0 } }

function Test-Need($Need) {  # is NEED (tool or tool>=X.Y.Z) met on this host now?
  $t, $min = $Need -split '>=', 2
  if ($t -eq 'bash') { return (Test-Command bash) -or (Test-Path (Join-Path $env:ProgramFiles 'Git/bin/bash.exe')) }
  if ($t -eq 'sh') { return $OnWindows -or (Test-Command sh) }  # on Windows the hook runs its .cmd instead
  $r = if ($min) { ">=$min" } else { '*' }
  return Test-Meets (Get-Version (Get-Cmd $t)) $r
}
$comp = @(, @('plugin', 'skills', 'agents', 'commands', 'hooks', 'mcp'))
foreach ($r in $PluginRows.Values) {
  $line = @($r.Name)
  foreach ($part in 'skills', 'agents', 'commands', 'hooks', 'mcp') {
    if (-not $r.Parts.Contains($part)) { $line += $Dash; continue }
    $missing = @($r.Parts[$part] | Where-Object { -not (Test-Need $_) })
    if ($r.Result -ne 'installed') { $line += $No1; Write-Log main WARN "$($r.Name): $part skipped, the plugin is not installed" }
    elseif ($missing.Count) { $line += $No1; Write-Log main WARN "$($r.Name): $part skipped, needs $($missing -join ', ')" }
    else { $line += $Yes1 }
  }
  $comp += , $line
}

Write-Host ''
Write-Header $true
Write-Deps $true
Write-Host ''
Write-Plugins $true
Write-Host ''
Write-Table 'components' $comp @(2, 3, 4, 5, 6)
Write-Host ''
Write-Host "$Yes1 installed $Dot $No1 skipped $Dot $Dash does not exist"
Write-Host ''

function Write-Summary($Verb, $Result, $Color) {
  $dn = @($Order | Where-Object { $Deps[$_].Act -eq 'install' -and $Deps[$_].Result -eq $Result })
  $pn = @($PluginRows.Values | Where-Object { $_.Status0 -ne 'installed' -and $_.Result -eq $Result } | ForEach-Object { $_.Name })
  if (-not ($dn.Count + $pn.Count)) { return }
  $what = @()
  if ($dn.Count) { $what += Get-Plural $dn.Count 'dependency' 'dependencies' }
  if ($pn.Count) { $what += Get-Plural $pn.Count 'plugin' 'plugins' }
  $what = $what -join ', '
  if ($Result -ne 'installed') { $what += ': ' + ((@($dn) + @($pn)) -join ', ') }
  Write-Host $Verb.PadLeft(9) -ForegroundColor $Color -NoNewline
  Write-Host " $what"
  Write-Log main INFO "$Verb $what"
}
Write-Summary 'Installed' 'installed' 'Green'
Write-Summary 'Failed' 'failed' 'Red'
Write-Summary 'Skipped' 'skipped' 'Yellow'
$secs = [int]((Get-Date) - $Start).TotalSeconds
Write-Host ('Finished'.PadLeft(9)) -ForegroundColor Green -NoNewline
Write-Host " in ${secs}s"
Write-Log main INFO "finished in ${secs}s"
} catch {
  Clear-Bar
  Write-Host "error: $($_.Exception.Message)" -ForegroundColor Red
  Write-Log main ERROR $_.Exception.Message
} finally {
  Remove-Item -Recurse -Force -ErrorAction SilentlyContinue $Tmp
}
} $Yes.IsPresent $DryRun.IsPresent
