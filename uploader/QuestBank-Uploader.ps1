# QuestBank Uploader: sends what QuestBank (or Cute) noted in the world to foreverrank.com, automatically.
#
# What it does, in full: finds WTF\Account\<account>\SavedVariables\QuestBank.lua (and Cute_Quest.lua,
# Cute's copy of QuestBank) in your WoW game folders and, when one changes (WoW writes it at logout and on
# /reload), uploads the parts of it that hold no name: what was noted about quests, NPCs, places, drops,
# items, spells and XP, the client's diagnostics and errors (Get-UploadText below; the same list as the
# site's own). Characters, their bank, plans and settings never leave this PC, nor does Cute.lua (your
# guild's roster). Of CuteCombat.lua (the Cute Combat addon) only its fight diagnostics go: what the last
# fight let it read, as counts, and its caught errors, no names (Get-CombatDiagText below); what it learned
# and your timelines stay here. Once a day it fetches the finds the site merged (what two players' files
# agree on) into the QuestBank_Finds addon, as numbers and short titles only. Nothing else is read or sent,
# nothing runs inside the game, no account or login is involved, and you can read every line below.
#
# Install:   Install.bat (or: .\QuestBank-Uploader.ps1 -Install). It also puts the QuestBank addon that
#            came in the same download into your game folders: it updates the copy you have and asks
#            before adding one where there is none.
# Running:   the QuestBank Uploader icon sits in the system tray and sends every 30 minutes;
#            right-click it for Send now / Status / Exit. It comes back at every login.
# Remove:    Uninstall.bat (or: -Uninstall). The QuestBank addon and your saved files stay.

param(
  [switch]$Install,
  [switch]$Uninstall,
  [switch]$Status,
  [switch]$SendNow,
  [switch]$Tray,
  [string]$WowPath = "",
  [string]$Endpoint = ""
)

$DefaultEndpoint = "https://foreverrank.andustemme.workers.dev/api/probe"
$WatchFile  = "QuestBank.lua"
$WatchFiles = @("QuestBank.lua", "Cute_Quest.lua")   # the engine's saved file, under QuestBank and under Cute
$NeverSend  = @("Cute.lua")                          # CuteDB: the guild's roster, GUIDs and members' Only-you values
$MaxBytes   = 6 * 1024 * 1024   # the endpoint's limit
# What may leave the PC, the same list as the site's (tools/probe_pull.py ALLOW, worker/src/allow.js): every other
# part of the saved file stays here. Every time goes to the minute, an error as its message and where it was caught
$Allow      = @("disc", "game", "live", "liveEra", "turnins", "diag", "errors")
$ErrorKeys  = @("msg", "where", "count", "version")
# Cute Combat's saved file: of CuteCombatDB only these two parts go, rebuilt entry by entry (Get-CombatDiagText; the
# same rule as worker/src/allow.js and tools/probe_pull.py). Its mobs, timelines, what a group shared and its settings
# hold members' names and never leave the PC
$DiagFiles       = @("CuteCombat.lua")
$CombatAllow     = @("diag", "errors")
$CombatStrings   = @("v", "meter", "boss")           # diag's entries that are text; every other one is a number or true/false
$CombatErrorKeys = @("msg", "v", "at")
$FindsAddon = "QuestBank_Finds"  # the data addon the finds go into, once a day
$AppName    = "QuestBank Uploader"
$AppDir     = Join-Path $env:APPDATA $AppName
$CfgFile    = Join-Path $AppDir "config.json"
$CfgBak     = $CfgFile + ".bak"
$LogFile    = Join-Path $AppDir "uploader.log"
$ScriptFile = "QuestBank-Uploader.ps1"
$IconFile   = "QuestBank.ico"
$TrayMutex  = "QuestBankUploaderTray"
$Self       = $PSCommandPath

# The ForeverProbe Sync this replaces. Only the move-over at install and Uninstall use these names.
$LegacyDir    = Join-Path $env:APPDATA "ForeverProbe"
$LegacyName   = "ForeverProbe Sync"     # its shortcuts, and the scheduled task its oldest builds made
$LegacyScript = "ForeverProbe-Sync"
$LegacyMutex  = "ForeverProbeSyncTray"

# A path from its parts, with whatever separator this system uses
function PathOf { return [System.IO.Path]::Combine([string[]]$args) }

function Log([string]$msg) {
  $line = (Get-Date -Format "yyyy-MM-dd HH:mm:ss") + "  " + $msg
  Add-Content -LiteralPath $LogFile -Value $line -ErrorAction SilentlyContinue
}

# The settings: wowPath (empty means the usual install folders), sent (each file's SHA-256 when it was
# last sent), declined (game folders the player said no to QuestBank in, so Install doesn't ask again),
# findsDay (the day the finds were last fetched) and, only when someone picked another one, endpoint. With
# no endpoint stored, a change to the site's own reaches every install.
function ConvertTo-Config($raw) {
  $cfg = @{ wowPath = ""; sent = @{}; declined = @(); endpointSet = ""; endpoint = $DefaultEndpoint; findsDay = "" }
  if ($raw) {
    if ($raw.PSObject.Properties["wowPath"] -and $raw.wowPath) { $cfg.wowPath = [string]$raw.wowPath }
    if ($raw.PSObject.Properties["findsDay"] -and $raw.findsDay) { $cfg.findsDay = [string]$raw.findsDay }
    if ($raw.PSObject.Properties["sent"] -and $raw.sent) { $raw.sent.PSObject.Properties | ForEach-Object { $cfg.sent[$_.Name] = [string]$_.Value } }
    if ($raw.PSObject.Properties["declined"] -and $raw.declined) { $cfg.declined = @($raw.declined | ForEach-Object { [string]$_ }) }
    if ($raw.PSObject.Properties["endpoint"] -and $raw.endpoint -and [string]$raw.endpoint -ne $DefaultEndpoint) {
      $cfg.endpointSet = [string]$raw.endpoint
      $cfg.endpoint = $cfg.endpointSet
    }
  }
  return $cfg
}

# One settings file as JSON, or $null when it is missing or broken
function Read-ConfigFile([string]$file) {
  if (-not (Test-Path -LiteralPath $file)) { return $null }
  try { return (Get-Content -LiteralPath $file -Raw -Encoding UTF8 | ConvertFrom-Json -ErrorAction Stop) } catch { return $null }
}

# A config.json cut short (the tray ended mid-write, a logoff) falls back to config.json.bak, the
# settings before the last save, rather than to none: no WoW folder and no sent list would undo both
function Read-Config {
  if (-not (Test-Path -LiteralPath $CfgFile) -and -not (Test-Path -LiteralPath $CfgBak)) { return $null }
  $raw = Read-ConfigFile $CfgFile
  if (-not $raw) { $raw = Read-ConfigFile $CfgBak }
  return (ConvertTo-Config $raw)
}

# Written beside config.json and then swapped in, so config.json is whole at every moment; the one it
# replaces becomes config.json.bak (unless it was broken, so a good .bak stays good)
function Save-Config($cfg) {
  $out = [ordered]@{ wowPath = $cfg.wowPath; sent = $cfg.sent }
  if (@($cfg.declined).Count -gt 0) { $out.declined = @($cfg.declined) }
  if ($cfg.findsDay) { $out.findsDay = $cfg.findsDay }
  if ($cfg.endpointSet) { $out.endpoint = $cfg.endpointSet }
  New-Item -ItemType Directory -Force -Path $AppDir | Out-Null
  $tmp = $CfgFile + "." + $PID + ".tmp"
  $out | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath $tmp -Encoding UTF8
  if (Read-ConfigFile $CfgFile) { [System.IO.File]::Replace($tmp, $CfgFile, $CfgBak) }
  else { Move-Item -LiteralPath $tmp -Destination $CfgFile -Force }
}

# The game's own executable in a game folder (Wow.exe, WowClassic.exe and their beta and test builds),
# never addon managers or launchers
function Get-GameExe($game) {
  $exe = @(Get-ChildItem -LiteralPath $game -File -Filter "Wow*.exe" -ErrorAction SilentlyContinue |
    Where-Object { $_.Name -match '^Wow(Classic)?(B|T|Beta)?(-64)?\.exe$' } | Select-Object -First 1)
  if ($exe.Count -gt 0) { return $exe[0].FullName }
  return $null
}

# Every WoW game folder: each _name_ folder (_classic_beta_ for the Forever beta, _classic_era_, _retail_
# and whatever comes next) under the chosen folder and the usual install folders, plus a chosen folder
# that is a game folder itself. A folder reached twice counts once.
function Get-GameFolders {
  param([string]$Root)
  $roots = @()
  if ($Root) { $roots += $Root }
  $roots += @("C:\Program Files (x86)\World of Warcraft", "C:\Program Files\World of Warcraft", "D:\World of Warcraft")
  if ($env:USERPROFILE) { $roots += (Join-Path $env:USERPROFILE "World of Warcraft") }
  $seen = @{}
  $out = @()
  foreach ($r in $roots) {
    if (-not (Test-Path -LiteralPath $r -PathType Container)) { continue }
    $cands = @(Get-ChildItem -LiteralPath $r -Directory -Filter "_*_" -ErrorAction SilentlyContinue | ForEach-Object { $_.FullName })
    $cands += $r
    foreach ($g in $cands) {
      if ($g.Length -gt 3) { $g = $g.TrimEnd('\', '/') }
      if (-not ((Test-Path -LiteralPath (PathOf $g "WTF")) -or (Test-Path -LiteralPath (PathOf $g "Interface")) -or (Get-GameExe $g))) { continue }
      $key = (Resolve-Path -LiteralPath $g).Path.TrimEnd('\', '/').ToLowerInvariant()
      if ($seen[$key]) { continue }
      $seen[$key] = $true
      $out += $g
    }
  }
  return $out
}

# QuestBank.lua and Cute_Quest.lua are account-wide, so only WTF\Account\<account>\SavedVariables counts (never a
# character's folder). Cute.lua beside them is never one of these, whatever is asked. With -Names $DiagFiles:
# CuteCombat.lua in the same folders
function Find-SavedVariables {
  param([string]$Root, [string[]]$Names = $WatchFiles)
  foreach ($g in @(Get-GameFolders -Root $Root)) {
    $acct = PathOf $g "WTF" "Account"
    if (-not (Test-Path -LiteralPath $acct)) { continue }
    foreach ($a in @(Get-ChildItem -LiteralPath $acct -Directory -ErrorAction SilentlyContinue)) {
      foreach ($w in $Names) {
        $p = PathOf $a.FullName "SavedVariables" $w
        if ((Test-Path -LiteralPath $p) -and -not (Test-NeverSend $p)) { $p }
      }
    }
  }
}

# A file that never leaves the PC, by its name (Cute.lua)
function Test-NeverSend([string]$path) {
  $leaf = [System.IO.Path]::GetFileName($path)
  foreach ($n in $NeverSend) { if ($leaf -ieq $n) { return $true } }
  return $false
}

# CuteCombat.lua, by its name: only its fight diagnostics go
function Test-DiagFile([string]$path) {
  $leaf = [System.IO.Path]::GetFileName($path)
  foreach ($n in $DiagFiles) { if ($leaf -ieq $n) { return $true } }
  return $false
}

# The entries directly inside the Lua table whose "{" is at $open, each as its text: @{ entries = @(...) }, or $null
# when the table never closes (a file cut short). Strings (with their \ escapes) and "--" comments are stepped over;
# the client ends every entry with a comma
function Get-TableEntries([string]$text, [int]$open) {
  $depth = 0; $start = $open + 1; $entries = New-Object System.Collections.ArrayList
  $tok = [regex]::new('"(?:[^"\\]|\\.)*"|--[^\n]*|[{},]')
  $t = $tok.Match($text, $open)
  while ($t.Success) {
    $v = $t.Value
    if ($v -eq "{") { $depth++ }
    elseif ($v -eq "}") {
      $depth--
      if ($depth -eq 0) {
        $last = $text.Substring($start, $t.Index - $start)
        if ($last.Trim()) { [void]$entries.Add($last) }
        return @{ entries = @($entries) }
      }
    }
    elseif ($v -eq "," -and $depth -eq 1) { [void]$entries.Add($text.Substring($start, $t.Index - $start)); $start = $t.Index + 1 }
    $t = $t.NextMatch()
  }
  return $null
}

# The top-level entries of the table a SavedVariables file assigns to its one variable (QuestBankDB = { ... }), as
# @{ name; entries = @( @{ key; text } ) }, or $null when the text is no QuestBank or Cute_Quest file (with $names,
# no file of that variable) or one cut short
function Get-SavedEntries([string]$text, [string]$names = "QuestBankDB|CuteQuestDB") {
  $m = [regex]::Match($text, '^\s*(' + $names + ')\s*=\s*\{')
  if (-not $m.Success) { return $null }
  $t = Get-TableEntries $text ($m.Index + $m.Length - 1)
  if (-not $t) { return $null }  # (a file cut short)
  $out = @()
  foreach ($e in $t.entries) {
    $k = [regex]::Match($e, '^\s*(?:--[^\n]*\n\s*)*\["([^"\\]*)"\]\s*=')
    if ($k.Success) { $out += @{ key = $k.Groups[1].Value; text = $e.Trim() } }
  }
  return @{ name = $m.Groups[1].Value; entries = $out }
}

# An error's message as it may leave: a word shaped like a character's name (a capital, then small letters) and a
# player's GUID become (?), wherever they stand but in the file and line (Fight.lua:12, and the game's own
# Interface/AddOns/ before it; any other folder of a path is a word like the rest). No error of Cute Combat names
# anyone today, but its text is the game's to write, so nothing shaped like a name goes. $s is the inside of the Lua
# string, escapes as written: \ddd counts as a letter, any other escape stays as it is
function Get-CombatScrub([string]$s) {
  $word = [regex]::new('(Interface(?:/|\\\\)AddOns(?:/|\\\\)|[A-Za-z0-9_]+\.lua:[0-9]+)|Player-[0-9]+-[0-9A-Fa-f]+|\\(?![0-9])[\s\S]|((?:[A-Za-z0-9_]|[^\x00-\x7F]|\\[0-9]{1,3})+)')
  $name = [regex]::new('\A(?:[A-Z]|[^\x00-\x7F]|\\[0-9]{1,3})(?:[a-z]|[^\x00-\x7F]|\\[0-9]{1,3})+\z')
  return $word.Replace($s, [System.Text.RegularExpressions.MatchEvaluator]{
    param($m)
    if ($m.Groups[1].Success) { return $m.Value }
    if ($m.Value.StartsWith("Player-", [System.StringComparison]::Ordinal)) { return "(?)" }
    if ($m.Groups[2].Success -and $name.IsMatch($m.Value)) { return "(?)" }
    return $m.Value
  })
}

# A time the game wrote in seconds since 1970 (ten digits) under "when" or "at", to the minute; any other value as it is
function Get-CombatMinute([string]$key, [string]$value) {
  if (($key -ceq "when" -or $key -ceq "at") -and $value -cmatch '\A[0-9]{10}\z') { return [string][long][math]::Floor([double]$value / 60) }
  return $value
}

# What of a CuteCombat.lua goes: CuteCombatDB's diag (what the last fight let the addon read) and errors (its last
# caught Lua errors), both rebuilt entry by entry, so nothing that is not read here rides along:
#   diag    numbers and true/false under a field's own name (a small letter first: no character's name is written
#           so), and three texts: the version, the meter's answer (small letters) and the encounter's name
#   errors  each as its message (Get-CombatScrub), version and time, the last twenty
# Every time goes to the minute. "" when the file holds neither a fight nor an error; $null when it is no
# CuteCombat.lua the game wrote whole
function Get-CombatDiagText([string]$text) {
  $sv = Get-SavedEntries $text "CuteCombatDB"
  if (-not $sv) { return $null }
  $table = [regex]::new('\A\s*(?:--[^\n]*\n\s*)*(?:\["[^"\\]*"\]\s*=\s*)?\{')
  $field = [regex]::new('\A\s*(?:--[^\n]*\n\s*)*\["([a-z][A-Za-z0-9]{0,23})"\]\s*=\s*(?:(-?[0-9]+(?:\.[0-9]+)?(?:[eE][-+]?[0-9]+)?|true|false)|"((?:[^"\\]|\\.)*)")\s*\z')
  $version = '\A[0-9][0-9A-Za-z.+-]{0,19}\z'
  $keys = New-Object System.Collections.ArrayList; $vals = New-Object System.Collections.ArrayList
  $errs = New-Object System.Collections.ArrayList
  foreach ($e in $sv.entries) {
    if (-not ($CombatAllow -ccontains $e.key)) { continue }
    $h = $table.Match($e.text)
    if (-not $h.Success) { continue }
    $inner = Get-TableEntries $e.text ($h.Index + $h.Length - 1)
    if (-not $inner) { continue }
    if ($e.key -ceq "diag") {
      foreach ($raw in $inner.entries) {
        $f = $field.Match($raw)
        if (-not $f.Success) { continue }
        $k = $f.Groups[1].Value
        $v = $null
        if ($f.Groups[2].Success) { $v = Get-CombatMinute $k $f.Groups[2].Value }
        elseif ($CombatStrings -ccontains $k) {
          $str = $f.Groups[3].Value
          if (($k -ceq "v" -and $str -cmatch $version) -or ($k -ceq "meter" -and $str -cmatch '\A[a-z ?]{1,40}\z') -or
              ($k -ceq "boss" -and $str.Length -ge 1 -and $str.Length -le 120)) { $v = '"' + $str + '"' }
        }
        if ($null -eq $v) { continue }
        $at = $keys.IndexOf($k)
        if ($at -ge 0) { $vals[$at] = $v } else { [void]$keys.Add($k); [void]$vals.Add($v) }
      }
    } else {
      foreach ($raw in $inner.entries) {
        $h2 = $table.Match($raw)
        if (-not $h2.Success) { continue }
        $fields = Get-TableEntries $raw ($h2.Index + $h2.Length - 1)
        if (-not $fields) { continue }
        $one = @{}
        foreach ($r2 in $fields.entries) {
          $f = $field.Match($r2)
          if (-not $f.Success) { continue }
          $k = $f.Groups[1].Value
          if ($k -ceq "msg" -and $f.Groups[3].Success -and $f.Groups[3].Value.Length -le 1200) { $one["msg"] = '"' + (Get-CombatScrub $f.Groups[3].Value) + '"' }
          elseif ($k -ceq "v" -and $f.Groups[3].Success -and $f.Groups[3].Value -cmatch $version) { $one["v"] = '"' + $f.Groups[3].Value + '"' }
          elseif ($k -ceq "at" -and $f.Groups[2].Success -and $f.Groups[2].Value -cmatch '\A[0-9]+\z') { $one["at"] = Get-CombatMinute $k $f.Groups[2].Value }
        }
        if ($one.ContainsKey("msg")) { [void]$errs.Add($one) }
      }
      while ($errs.Count -gt 20) { $errs.RemoveAt(0) }
    }
  }
  $out = ""
  if ($keys.Count -gt 0) {
    [string[]]$ka = $keys.ToArray([string]); [string[]]$va = $vals.ToArray([string])
    [System.Array]::Sort($ka, $va, [System.StringComparer]::Ordinal)
    $out += "`t[`"diag`"] = {`n"
    for ($i = 0; $i -lt $ka.Length; $i++) { $out += "`t`t[`"" + $ka[$i] + "`"] = " + $va[$i] + ",`n" }
    $out += "`t},`n"
  }
  if ($errs.Count -gt 0) {
    $out += "`t[`"errors`"] = {`n"
    foreach ($one in $errs) {
      $out += "`t`t{`n"
      foreach ($k in $CombatErrorKeys) { if ($one.ContainsKey($k)) { $out += "`t`t`t[`"" + $k + "`"] = " + $one[$k] + ",`n" } }
      $out += "`t`t},`n"
    }
    $out += "`t},`n"
  }
  if (-not $out) { return "" }
  return $sv.name + " = {`n" + $out + "}`n"
}

# The file as it goes to foreverrank.com: the allow-list's entries only, every time to the minute (hand-ins' dates, and
# each ["at"] the game wrote in seconds), errors as their message and where (never their stack or times). Read and written byte for byte (Latin-1 keeps every byte as it was,
# a name in UTF-8 included). Throws when the file is no QuestBank or Cute_Quest file, or Cute.lua. Of a CuteCombat.lua
# only its fight diagnostics (Get-CombatDiagText): no bytes at all when it holds none yet
function Get-UploadText([string]$File) {
  if (Test-NeverSend $File) { throw "Cute.lua never leaves this PC" }
  $latin = [System.Text.Encoding]::GetEncoding("ISO-8859-1")
  $text = $latin.GetString([System.IO.File]::ReadAllBytes($File))
  if ($text.Length -gt 0 -and [int]$text[0] -eq 0xEF -and $text.Length -gt 2 -and [int]$text[1] -eq 0xBB -and [int]$text[2] -eq 0xBF) { $text = $text.Substring(3) }
  if (Test-DiagFile $File) {
    $cut = Get-CombatDiagText $text
    if ($null -eq $cut) { throw "not a CuteCombat.lua the game wrote whole" }
    return [byte[]]$latin.GetBytes($cut)
  }
  $sv = Get-SavedEntries $text
  if (-not $sv) { throw "not a QuestBank.lua or Cute_Quest.lua the game wrote whole" }
  $kept = @()
  foreach ($e in $sv.entries) {
    if (-not ($Allow -ccontains $e.key)) { continue }
    $body = $e.text
    if ($e.key -eq "turnins") { $body = [regex]::Replace($body, '(\["at"\]\s*=\s*"\d{4}-\d{2}-\d{2} \d{2}:\d{2}):\d{2}"', '$1"') }
    if ($e.key -eq "errors") {
      $keep = ($ErrorKeys | ForEach-Object { [regex]::Escape($_) }) -join "|"
      $body = [regex]::Replace($body, '\["(?!(?:' + $keep + ')")[^"\\]*"\]\s*=\s*(?:"(?:[^"\\]|\\.)*"|-?\d+(?:\.\d+)?(?:[eE][-+]?\d+)?|true|false|nil)\s*,?', '')
    } else {
      # a time the game wrote in seconds since 1970 (ten digits) under ["at"]: to the minute
      $body = [regex]::Replace($body, '(\["at"\]\s*=\s*)([0-9]{10})(?![0-9.eE])', { param($m) $m.Groups[1].Value + [string][long][math]::Floor([double]$m.Groups[2].Value / 60) })
    }
    $kept += $body
  }
  $out = $sv.name + " = {`n"
  foreach ($b in $kept) { $out += "`t" + $b + ",`n" }
  return [byte[]]$latin.GetBytes($out + "}`n")
}

# Of a CuteCombat.lua, the part that goes: @{ hash; ver }, its SHA-256 ("" when nothing of the file goes yet) and the
# Cute Combat that wrote it. The file is read again only when it changed on disk: it can hold thousands of learned
# mobs, and the tray looks every 30 minutes
function Get-DiagPart([string]$File) {
  $whole = (Get-FileHash -LiteralPath $File -Algorithm SHA256).Hash
  if (-not $script:diagSeen) { $script:diagSeen = @{} }
  $seen = $script:diagSeen[$File]
  if ($seen -and $whole -and $seen.whole -eq $whole) { return $seen }
  $bytes = @(Get-UploadText $File)
  $part = @{ whole = $whole; hash = ""; ver = $null }
  if ($bytes.Count -gt 0) {
    $sha = [System.Security.Cryptography.SHA256]::Create()
    try { $part.hash = ([System.BitConverter]::ToString($sha.ComputeHash([byte[]]$bytes)) -replace '-', '') } finally { $sha.Dispose() }
    $v = [regex]::Match([System.Text.Encoding]::ASCII.GetString([byte[]]$bytes), '\["v"\] = "([^"]+)"')
    if ($v.Success) { $part.ver = $v.Groups[1].Value }
  }
  $script:diagSeen[$File] = $part
  return $part
}

# What decides whether a watched file goes again. QuestBank's file: the file as it is on disk. CuteCombat.lua: only the
# part of it that goes, since the game writes that file again at every logout while its diagnostics change with a
# fight or an error; "" when nothing of it goes yet
function Get-SendHash([string]$File) {
  if (-not (Test-DiagFile $File)) { return (Get-FileHash -LiteralPath $File -Algorithm SHA256).Hash }
  return (Get-DiagPart $File).hash
}

# One multipart POST: source=uploader, file=QuestBank.lua (or Cute_Quest.lua, or CuteCombat.lua) as Get-UploadText
# leaves it. The reply is JSON: { ok, id, kind, summary, message } or { ok, duplicate } or { error }.
function Send-File {
  param([string]$Url, [string]$File)
  $boundary = [System.Guid]::NewGuid().ToString()
  $LF = "`r`n"
  $bytes = Get-UploadText $File
  $enc = [System.Text.Encoding]::GetEncoding("ISO-8859-1")
  $name = [System.IO.Path]::GetFileName($File)
  $pre = "--$boundary$LF" +
    "Content-Disposition: form-data; name=`"source`"$LF$LF" + "uploader" + $LF +
    "--$boundary$LF" +
    "Content-Disposition: form-data; name=`"file`"; filename=`"$name`"$LF" +
    "Content-Type: text/plain$LF$LF"
  $post = "$LF--$boundary--$LF"
  # one byte array: PowerShell's + on two arrays makes an object[], which the web cmdlets would stringify
  [byte[]]$body = $enc.GetBytes($pre) + $bytes + $enc.GetBytes($post)
  try {
    return Invoke-RestMethod -Uri $Url -Method Post -ContentType "multipart/form-data; boundary=$boundary" -Body $body -TimeoutSec 60
  } catch {
    # the endpoint answers refusals with {"error": "..."}; show that sentence instead of the bare status
    $detail = ""
    if ($_.ErrorDetails -and $_.ErrorDetails.Message) { $detail = $_.ErrorDetails.Message }
    elseif ($_.Exception.Response -and ($_.Exception.Response | Get-Member -Name GetResponseStream)) {
      try { $sr = New-Object System.IO.StreamReader($_.Exception.Response.GetResponseStream()); $detail = $sr.ReadToEnd() } catch { }
    }
    try { $j = $detail | ConvertFrom-Json; if ($j.error) { $detail = [string]$j.error } } catch { }
    $code = ""
    try { if ($_.Exception.Response) { $code = [string][int]$_.Exception.Response.StatusCode } } catch { }
    # no answer at all: offline, or the site unreachable
    if (-not $code) { throw ("no answer from foreverrank.com (" + $_.Exception.Message.TrimEnd('.') + ")") }
    throw ("HTTP " + $code + ", " + $detail).TrimEnd(',', ' ')
  }
}

# One pass: every QuestBank.lua that changed since it was last sent goes up, and of each CuteCombat.lua its fight
# diagnostics when those changed. Returns one sentence for the balloon or the Status box; $script:sentThisPass says
# whether anything went (quiet passes balloon only then).
function Send-Changes {
  $script:sentThisPass = 0
  $cfg = Read-Config
  if (-not $cfg) { return "QuestBank Uploader is not installed. Run Install.bat first." }
  if (-not $script:failedLast) { $script:failedLast = @{} }
  if (-not $script:fileState) { $script:fileState = @{} }
  $files = @(Find-SavedVariables -Root $cfg.wowPath)
  $all = @($files) + @(Find-SavedVariables -Root $cfg.wowPath -Names $DiagFiles)
  $watched = ($all -join "; ")
  if ($script:lastWatched -ne $watched) {
    if ($files.Count -eq 0 -and (Test-CuteBundle)) { Log "no Cute_Quest.lua found" }
    elseif ($files.Count -eq 0) { Log "no QuestBank.lua found" }
    if ($all.Count -gt 0) { Log ("watching " + $all.Count + " file(s): " + $watched) }
    $script:lastWatched = $watched
  }
  $none = "No QuestBank.lua found yet. Log a character out once with QuestBank installed."
  if (Test-CuteBundle) { $none = "No Cute_Quest.lua found yet. Log a character out once with one of Cute's quest modules on." }
  if ($all.Count -eq 0) {
    Update-Finds $cfg
    return $none
  }
  $posted = 0; $failed = 0; $why = ""; $whyFile = ""; $names = @()
  foreach ($f in $all) {
    $hash = $null
    try { $hash = Get-SendHash $f } catch {
      $failed++
      $script:failedLast[$f] = $_.Exception.Message
      if (-not $why) { $why = $script:failedLast[$f]; $whyFile = [System.IO.Path]::GetFileName($f) }
      Log ("FAILED " + $f + " :: " + $_.Exception.Message)
      continue
    }
    if (-not $hash -and (Test-DiagFile $f)) { continue }  # (a CuteCombat.lua with no fight and no error in it yet)
    if ($cfg.sent[$f] -eq $hash) { continue }
    $size = (Get-Item -LiteralPath $f).Length
    # (of a CuteCombat.lua a small part goes, whatever the file weighs)
    if ($size -gt $MaxBytes -and -not (Test-DiagFile $f)) {
      $failed++
      $script:failedLast[$f] = "over the 6 MB limit"
      if (-not $why) { $why = $script:failedLast[$f]; $whyFile = [System.IO.Path]::GetFileName($f) }
      Log ("SKIPPED " + $f + " :: " + [math]::Round($size / 1MB, 1) + " MB is over the 6 MB limit")
      continue
    }
    try {
      $r = Send-File -Url $cfg.endpoint -File $f
      if ($r -and $r.ok) {
        $cfg.sent[$f] = $hash
        $script:failedLast.Remove($f)
        $posted++
        $names += [System.IO.Path]::GetFileName($f)
        if ($r.duplicate) { Log ("already there: " + $f) }
        else {
          $bits = @()
          if (Test-DiagFile $f) { $bits += "its fight diagnostics" }
          elseif ($r.summary -and $null -ne $r.summary.quests) { $bits += ($r.summary.quests.ToString() + " quests noted") }
          Log (("sent " + $f + " :: upload #" + $r.id + " " + ($bits -join ", ")).Trim())
        }
      } else {
        $failed++
        $script:failedLast[$f] = "no ok in the reply"
        Log ("FAILED " + $f + " :: " + ($r | ConvertTo-Json -Compress))
      }
    } catch {
      $failed++
      $script:failedLast[$f] = $_.Exception.Message
      Log ("FAILED " + $f + " :: " + $_.Exception.Message)
    }
    if ($failed -gt 0 -and -not $why) { $why = $script:failedLast[$f] }
    if ($failed -gt 0 -and -not $whyFile) { $whyFile = [System.IO.Path]::GetFileName($f) }
  }
  Save-Config $cfg
  Update-Finds $cfg
  $script:sentThisPass = $posted
  # each file's state in the log when it changes (and once per tray start), never on every pass;
  # only the tray: a Status click or -SendNow is a process of its own and would log them all again
  if ($Tray) {
    foreach ($d in @($all | ForEach-Object { Describe-File $_ $cfg })) {
      if ($script:fileState[$d.path] -ne $d.key) {
        $script:fileState[$d.path] = $d.key
        Log ($d.flavor + ", " + $d.text)
      }
    }
  }
  $one = @($names | Select-Object -Unique)
  $what = "QuestBank.lua"
  if ($one.Count -eq 1) { $what = $one[0] }
  if ($failed -gt 0 -and $posted -gt 0) { return "Sent $posted file(s); $failed could not go: see Status." }
  if ($failed -gt 0) { return "Could not send " + $whyFile + ": " + $why + ". It tries again in 30 minutes." }
  if ($posted -eq 1) { return "Sent " + $what + " to foreverrank.com." }
  if ($posted -gt 1 -and $one.Count -eq 1) { return "Sent $posted " + $what + " files to foreverrank.com." }
  if ($posted -gt 1) { return "Sent $posted files to foreverrank.com." }
  if ($files.Count -eq 0) { return $none }
  return "Nothing new since the last upload."
}

# ---- the finds, back into the game ---------------------------------------------------------------
# Once a day the site's merged finds (what two players' files agree on: a book's place, a locked object and its key, a
# chest, a rare) are fetched and written as QuestBank_Finds\Finds.lua in each game folder that has the QuestBank_Finds
# addon. The file is written here from a fixed shape, numbers and cleaned short titles only: nothing from the site is
# ever run as it came. A reply outside that shape is refused whole and the old file stays

# The site's merged finds, as JSON objects (a stand-in in the tests)
function Get-FindsJson([string]$Url) { return Invoke-RestMethod -Uri $Url -TimeoutSec 30 }

function Get-FindsUrl($cfg) { return ([string]$cfg.endpoint -replace '/api/probe/?$', '/api/finds.json') }

# a whole number in lo..hi from a JSON value, or $null
function Get-Whole($v, [long]$lo, [long]$hi) {
  if ($null -eq $v -or $v -is [bool] -or $v -is [string]) { return $null }
  try { $d = [double]$v } catch { return $null }
  if ($d -ne [math]::Floor($d) -or $d -lt $lo -or $d -gt $hi) { return $null }
  return [long]$d
}

# a title as the addon cleans one: no escape codes or separators, one line, at most 60 bytes on a whole character, as
# a Lua string in ASCII (other bytes as \ddd); $null when nothing is left
function ConvertTo-LuaTitle($v) {
  if (-not ($v -is [string])) { return $null }
  $t = ($v -replace '[|;=]', '') -replace '[\x00-\x1f\x7f]', ' '
  $t = ($t -replace '\s+', ' ').Trim()
  $b = [System.Text.Encoding]::UTF8.GetBytes($t)
  if ($b.Length -gt 60) {
    $n = 60
    while ($n -gt 0 -and ($b[$n] -band 0xC0) -eq 0x80) { $n-- }
    if ($n -le 0) { return $null }
    $b = $b[0..($n - 1)]
  }
  $sb = New-Object System.Text.StringBuilder
  foreach ($x in $b) {
    if ($x -eq 34 -or $x -eq 92) { [void]$sb.Append('\' + [char]$x) }
    elseif ($x -ge 32 -and $x -lt 127) { [void]$sb.Append([char]$x) }
    else { [void]$sb.Append('\' + ([int]$x).ToString("000")) }
  }
  $s = $sb.ToString().Trim()
  if (-not $s) { return $null }
  return '"' + $s + '"'
}

# The Lua file from the site's JSON: { v = 1, at = yyyymmdd, rows = { { map, kind, id, "x,y;x,y", files, extra } } };
# throws why when anything is outside that shape (another key, another kind, a number out of range, a spot list that
# isn't one, a title with nothing left)
function ConvertTo-FindsLua($data) {
  if ($null -eq $data -or -not ($data -is [System.Management.Automation.PSCustomObject])) { throw "not an object" }
  $names = @($data.PSObject.Properties | ForEach-Object { $_.Name })
  foreach ($n in $names) { if (-not (@("v", "at", "rows") -ccontains $n)) { throw ("a field outside the shape: " + $n) } }
  if ((Get-Whole $data.v 1 1) -ne 1) { throw "not version 1" }
  $at = Get-Whole $data.at 20260101 20991231
  if ($null -eq $at) { throw "no date" }
  $rows = @($data.rows)
  if ($null -eq $data.rows -or $rows.Count -gt 5000) { throw "no rows, or too many" }
  $sb = New-Object System.Text.StringBuilder
  [void]$sb.Append("-- QuestBank_Finds: what players' files agree on, merged by foreverrank.com and written by the QuestBank`n")
  [void]$sb.Append("-- Uploader. Numbers and short titles only; the uploader writes it again once a day.`n")
  [void]$sb.Append("QuestBank_Finds = {`n  v = 1,`n  at = " + $at + ",`n  rows = {`n")
  foreach ($r in $rows) {
    $r = @($r)
    if ($r.Count -ne 6) { throw "a row of another shape" }
    $map = Get-Whole $r[0] 1 99999
    $kind = $r[1]
    $id = Get-Whole $r[2] 0 99999999
    $votes = Get-Whole $r[4] 0 9999
    if ($null -eq $map -or $null -eq $id -or $null -eq $votes) { throw "a number out of range" }
    if (-not ($kind -is [string]) -or -not (@("b", "k", "h", "r") -ccontains $kind)) { throw ("a kind outside the shape: " + $kind) }
    # (\A and \z: .NET's $ also matches before a last line end, and \d any script's digits; the text goes into Lua as it is)
    if (-not ($r[3] -is [string]) -or -not ($r[3] -cmatch '\A[0-9]{1,4},[0-9]{1,4}(;[0-9]{1,4},[0-9]{1,4}){0,3}\z')) { throw "a spot list that isn't one" }
    $extra = $null
    switch ($kind) {
      "b" { $extra = ConvertTo-LuaTitle $r[5] }
      "h" { if ($r[5] -is [string] -and $r[5] -cmatch '\A[0-9]{1,2}\.[0-9]{1,3}\z') { $extra = '"' + $r[5] + '"' } }
      "k" { $x = Get-Whole $r[5] 0 99999999; if ($null -ne $x) { $extra = [string]$x } }
      "r" { $x = Get-Whole $r[5] 0 100; if ($null -ne $x) { $extra = [string]$x } }
    }
    if ($null -eq $extra) { throw ("a " + $kind + " row's last field outside the shape") }
    [void]$sb.Append("    { " + $map + ', "' + $kind + '", ' + $id + ', "' + $r[3] + '", ' + $votes + ", " + $extra + " },`n")
  }
  [void]$sb.Append("  },`n}`n")
  return $sb.ToString()
}

# The game folders with the QuestBank_Finds addon, each its folder
function Get-FindsFolders($cfg) {
  $out = @()
  foreach ($g in @(Get-GameFolders -Root $cfg.wowPath)) {
    $d = PathOf $g "Interface" "AddOns" $FindsAddon
    if (Test-Path -LiteralPath (PathOf $d ($FindsAddon + ".toc"))) { $out += $d }
  }
  return $out
}

# Once a day (or now, -Force, or when QuestBank_Finds just went in somewhere): fetch, check, write. First, every pass,
# QuestBank_Finds goes in beside QuestBank or Cute's quests put in since (Add-FindsAddon). Never throws: the sending
# must go on whatever the site answers
function Update-Finds($cfg, [switch]$Force) {
  try {
    $added = @(Add-FindsAddon $cfg)
    foreach ($a in $added) { if (-not $a.ok) { Log ("QuestBank_Finds not put in " + $a.game + " :: " + $a.error) } elseif ($a.new) { Log ("QuestBank_Finds put in " + $a.game) } }
    $fresh = @($added | Where-Object { $_.ok -and $_.new }).Count
    $today = (Get-Date).ToString("yyyy-MM-dd", [System.Globalization.CultureInfo]::InvariantCulture)
    if (-not $Force -and $fresh -eq 0 -and $cfg.findsDay -eq $today) { return }
    $dirs = @(Get-FindsFolders $cfg)
    if ($dirs.Count -eq 0) { return }
    $lua = ConvertTo-FindsLua (Get-FindsJson (Get-FindsUrl $cfg))
    $bytes = [System.Text.Encoding]::ASCII.GetBytes($lua)
    foreach ($d in $dirs) {
      $f = PathOf $d "Finds.lua"
      $tmp = $f + ".tmp"
      [System.IO.File]::WriteAllBytes($tmp, $bytes)
      Move-Item -LiteralPath $tmp -Destination $f -Force
    }
    $cfg.findsDay = $today
    Save-Config $cfg
    Log ("finds written to " + $dirs.Count + " game folder(s)")
  } catch {
    Log ("finds not written :: " + $_.Exception.Message)
  }
}

# The QuestBank version that last wrote this file: QuestBank stamps its version into what it saves
# (each character's snapshot, the discoveries, the login note), and the highest is the one that ran last.
# Only those version fields are read, never names.
function Get-WriterVersion($f) {
  try {
    $body = [System.IO.File]::ReadAllText($f)
    $vs = @([regex]::Matches($body, '\["(?:version|qb|ver)"\]\s*=\s*"(\d+\.\d+\.\d+)"') | ForEach-Object { [version]$_.Groups[1].Value } | Sort-Object -Descending)
    if ($vs.Count -gt 0) { return $vs[0].ToString() }
  } catch { }
  return $null
}

# One QuestBank.lua as Status shows it: the account it belongs to, its size, when the game last wrote
# it, which QuestBank wrote it, and whether that is what was sent last
function Describe-File($f, $cfg) {
  $item = Get-Item -LiteralPath $f -ErrorAction SilentlyContinue
  if (-not $item) { return @{ text = $f + ": gone"; key = "gone"; path = $f; game = ""; flavor = "" } }
  # <game folder>\WTF\Account\<account>\SavedVariables\QuestBank.lua
  $acctDir = Split-Path (Split-Path $f -Parent) -Parent
  $acct = Split-Path $acctDir -Leaf
  $game = Split-Path (Split-Path (Split-Path $acctDir -Parent) -Parent) -Parent
  $kb = [math]::Max(1, [math]::Round($item.Length / 1KB))
  $when = $item.LastWriteTime.ToString("yyyy-MM-dd HH:mm", [System.Globalization.CultureInfo]::InvariantCulture)
  if (Test-DiagFile $f) {
    # CuteCombat.lua: the one line that says what of it goes, the Cute Combat that wrote it, and whether that went
    $writer = "Cute Combat"; $state = "not sent yet"
    try {
      $part = Get-DiagPart $f
      if ($part.ver) { $writer = "Cute Combat " + $part.ver }
      if (-not $part.hash) { $state = "no fight in it yet" }
      elseif ($cfg.sent[$f] -eq $part.hash) { $state = "sent" }
      elseif ($cfg.sent[$f]) { $state = "changed since the last send, goes next" }
    } catch { $state = "not readable now" }
    if ($script:failedLast -and $script:failedLast[$f]) { $state = "failed last time: " + $script:failedLast[$f] }
    $text = [System.IO.Path]::GetFileName($f) + ", account " + $acct + ": only Cute Combat's fight diagnostics go, no names; written " + $when + " by " + $writer + "; " + $state
    return @{ text = $text; ver = $null; when = $when; written = $item.LastWriteTime; acct = $acct; game = $game; flavor = (Split-Path $game -Leaf); path = $f; key = ($when + "|" + $writer + "|" + $state) }
  }
  $ver = Get-WriterVersion $f
  $writer = "an unknown QuestBank"
  if ($ver) { $writer = "QuestBank " + $ver }
  # (Cute_Quest.lua: Cute's copy of QuestBank wrote it, and the version is the engine's)
  if ([System.IO.Path]::GetFileName($f) -ieq "Cute_Quest.lua") { $writer = "Cute"; if ($ver) { $writer = "Cute (QuestBank engine " + $ver + ")" } }
  $state = "not sent yet"
  try {
    $hash = (Get-FileHash -LiteralPath $f -Algorithm SHA256).Hash
    if ($cfg.sent[$f] -eq $hash) { $state = "sent" } elseif ($cfg.sent[$f]) { $state = "changed since the last send, goes next" }
  } catch { }
  if ($script:failedLast -and $script:failedLast[$f]) { $state = "failed last time: " + $script:failedLast[$f] }
  $text = [System.IO.Path]::GetFileName($f) + ", account " + $acct + ": " + $kb + " KB, written " + $when + " by " + $writer + "; " + $state
  return @{ text = $text; ver = $ver; when = $when; written = $item.LastWriteTime; acct = $acct; game = $game; flavor = (Split-Path $game -Leaf); path = $f; key = ($when + "|" + $writer + "|" + $state) }
}

# The Version and Interface lines of an addon's .toc; ifaces holds every interface number it lists
function Read-Toc($toc) {
  $lines = @(Get-Content -LiteralPath $toc -TotalCount 20 -ErrorAction SilentlyContinue)
  $ver = ($lines | Where-Object { $_ -match '^##\s*Version:\s*(.+)$' } | ForEach-Object { $Matches[1].Trim() } | Select-Object -First 1)
  $ifc = ($lines | Where-Object { $_ -match '^##\s*Interface:\s*(.+)$' } | ForEach-Object { $Matches[1].Trim() } | Select-Object -First 1)
  $ifaces = @()
  if ($ifc) { $ifaces = @([regex]::Matches($ifc, '\d+') | ForEach-Object { [int]$_.Value }) }
  return @{ ver = $ver; iface = $ifc; ifaces = $ifaces }
}

# -1, 0 or 1 as version a is older than, the same as or newer than b; $null when either isn't a version
function Compare-Version($a, $b) {
  try {
    if (-not $a -or -not $b) { return $null }
    $va = [string]$a; $vb = [string]$b
    if ($va -match '^\d+\.\d+$') { $va += ".0" }
    if ($vb -match '^\d+\.\d+$') { $vb += ".0" }
    return [math]::Sign(([version]$va).CompareTo([version]$vb))
  } catch { return $null }
}

# When the addon folder was put there: the latest of the folder's and the .toc's times, since an update
# over an old folder keeps the folder's date. A zip keeps each file's date in the packer's local time
# with no zone, so a time still to come says nothing about the install and is left out.
function Get-InstallTime($dir, $toc) {
  $times = @()
  try { $times += (Get-Item -LiteralPath $dir).CreationTime } catch { }
  try { $ti = Get-Item -LiteralPath $toc; $times += $ti.CreationTime; $times += $ti.LastWriteTime } catch { }
  $now = Get-Date
  $times = @($times | Where-Object { $_ -le $now })
  if ($times.Count -eq 0) { return $null }
  return ($times | Sort-Object -Descending | Select-Object -First 1)
}

# Whether a folder is a junction or symbolic link (a tester's AddOns\QuestBank pointing at a checkout, say)
function Test-Link([string]$p) {
  try { return [bool]((Get-Item -LiteralPath $p -Force -ErrorAction Stop).LinkType -match '^(Junction|SymbolicLink)$') } catch { return $false }
}

# Deletes a folder. A link loses only itself: Windows PowerShell 5.1's Remove-Item -Recurse goes through a
# junction or symbolic link and empties the folder it points to.
function Remove-Folder([string]$p) {
  if (Test-Link $p) { [System.IO.Directory]::Delete($p, $false); return }
  Remove-Item -LiteralPath $p -Recurse -Force -ErrorAction Stop
}

# QuestBank in one game folder's Interface\AddOns: state ok, deep (AddOns\QuestBank\QuestBank), renamed
# (QuestBank.toc in a folder of another name), inside (AddOns\<other>\QuestBank) or missing; the version
# its .toc gives; when it was put there; whether AddOns\QuestBank is a link; and whether an old
# ForeverProbe folder is still beside it
function Get-QuestBankState($game) {
  $addons = PathOf $game "Interface" "AddOns"
  $r = @{ state = "missing"; ver = $null; installed = $null; where = $null; probe = $false; link = $false; addons = $addons }
  if (-not (Test-Path -LiteralPath $addons)) { return $r }
  $r.probe = Test-Path -LiteralPath (PathOf $addons "ForeverProbe")
  $dir = PathOf $addons "QuestBank"
  $r.link = Test-Link $dir
  $toc = PathOf $dir "QuestBank.toc"
  $deep = PathOf $dir "QuestBank" "QuestBank.toc"
  if (Test-Path -LiteralPath $toc) {
    $r.state = "ok"; $r.ver = (Read-Toc $toc).ver; $r.installed = Get-InstallTime $dir $toc
    return $r
  }
  if (Test-Path -LiteralPath $deep) { $r.state = "deep"; $r.ver = (Read-Toc $deep).ver; return $r }
  foreach ($d in @(Get-ChildItem -LiteralPath $addons -Directory -ErrorAction SilentlyContinue)) {
    if (Test-Path -LiteralPath (PathOf $d.FullName "QuestBank.toc")) { $r.state = "renamed"; $r.where = $d.Name; return $r }
    if (Test-Path -LiteralPath (PathOf $d.FullName "QuestBank" "QuestBank.toc")) { $r.state = "inside"; $r.where = $d.Name; return $r }
  }
  return $r
}

function Describe-QuestBankState($st) {
  switch ($st.state) {
    "ok" {
      if ($st.ver) { return "QuestBank " + $st.ver }
      return "QuestBank (its .toc gives no version)"
    }
    "deep" { return "QuestBank " + $st.ver + " sits one folder too deep, in AddOns\QuestBank\QuestBank, so the game doesn't load it. Run Install.bat again, or move the inner QuestBank folder up into AddOns." }
    "renamed" { return "QuestBank sits in AddOns\" + $st.where + "; the game loads it only from a folder named exactly QuestBank. Run Install.bat again, or rename the folder." }
    "inside" { return "QuestBank sits inside AddOns\" + $st.where + "\QuestBank; the game doesn't look there. Run Install.bat again, or move that inner QuestBank folder into AddOns." }
  }
  return "QuestBank is not installed here."
}

# Cute in one game folder's Interface\AddOns: whether Cute.toc is there, its version, and whether Cute_Quest (Cute's
# quest modules, which write Cute_Quest.lua) is beside it
function Get-CuteState($game) {
  $addons = PathOf $game "Interface" "AddOns"
  $toc = PathOf $addons "Cute" "Cute.toc"
  $r = @{ ok = (Test-Path -LiteralPath $toc); ver = $null; quest = (Test-Path -LiteralPath (PathOf $addons "Cute_Quest" "Cute_Quest.toc")) }
  if ($r.ok) { $r.ver = (Read-Toc $toc).ver }
  return $r
}

function Describe-CuteState($cs) {
  if (-not $cs.ok) { return "Cute is not installed here. Copy the Cute and Cute_Quest folders from Cute's download into Interface\AddOns." }
  $name = "Cute"
  if ($cs.ver) { $name = "Cute " + $cs.ver }
  if (-not $cs.quest) { return $name + ", without its Cute_Quest folder: copy that from Cute's download into Interface\AddOns too." }
  return $name
}

# What to say about an old ForeverProbe folder in this game folder, or $null when there is none. QuestBank
# takes ForeverProbe's notes over at a login while ForeverProbe is still there and marks that in
# QuestBank.lua (["imported"] = true); once the folder is gone they can't be, so, like QuestBank's own chat
# line, "delete it" waits for that mark in every account that has a ForeverProbe.lua. An account with
# nothing to take over (no ForeverProbe.lua, or a QuestBank.lua the game stamped with an interface that
# isn't Forever's 16xxx) doesn't hold it up.
function Get-ProbeNote($game, $st) {
  if (-not $st.probe) { return $null }
  $waiting = $false; $boxOff = $false
  foreach ($a in @(Get-ChildItem -LiteralPath (PathOf $game "WTF" "Account") -Directory -ErrorAction SilentlyContinue)) {
    $sv = PathOf $a.FullName "SavedVariables"
    if (-not (Test-Path -LiteralPath (PathOf $sv "ForeverProbe.lua"))) { continue }
    $body = ""
    try { $body = [System.IO.File]::ReadAllText((PathOf $sv $WatchFile)) } catch { }
    if ($body -match '\["imported"\]\s*=\s*true') { continue }
    $other = @([regex]::Matches($body, '\["iface"\]\s*=\s*"?(\d+)') | Where-Object { $n = [int]$_.Groups[1].Value; $n -lt 16000 -or $n -gt 16999 })
    if ($other.Count -gt 0) { continue }
    $waiting = $true
    # the Settings box unticked: QuestBank takes nothing over (and says nothing in chat)
    if ($body -match '\["noteGame"\]\s*=\s*false') { $boxOff = $true }
  }
  if ($boxOff) { return "The ForeverProbe folder in Interface\AddOns: QuestBank takes over its notes only while ""Note items and spells you see, for foreverrank.com"" is ticked in QuestBank's Settings, Discoveries, and it is off. Delete the folder if you don't want them kept." }
  if ($waiting) { return "Keep the ForeverProbe folder in Interface\AddOns for now: QuestBank takes over its notes the next time you log in with both addons switched on, then says in chat that the folder can go." }
  return "The ForeverProbe folder in Interface\AddOns is no longer needed: you can delete it."
}

# Since when this game folder's client has been running, or $null. Only the game's own executables count,
# never addon managers such as WowUp, and only the one started from this game folder when Windows tells us
# the path.
function Get-WowStart($game) {
  try {
    $p = @(Get-Process -ErrorAction SilentlyContinue | Where-Object { $_.ProcessName -match '^Wow(Classic)?(B|T|Beta)?(-64)?$' })
    if ($game) {
      $known = @($p | Where-Object { $path = $null; try { $path = $_.Path } catch { }; $path })
      if ($known.Count -gt 0) {
        # the executable sits in the game folder itself (_classic_ must not claim a game run from _classic_beta_)
        $p = @($known | Where-Object { (Split-Path -Parent $_.Path) -eq $game.TrimEnd('\', '/') })
      }
    }
    $p = @($p | Sort-Object StartTime)
    if ($p.Count -gt 0) { return $p[0].StartTime }
  } catch { }
  return $null
}

# What the Status box says: the WoW folder; per game folder the QuestBank there, an old ForeverProbe folder
# if one is left, whether the game still runs an older QuestBank, and each QuestBank.lua; the last log lines
function Get-StatusText($cfg) {
  $out = @()
  $where = "the usual install folders"
  if ($cfg.wowPath) { $where = $cfg.wowPath }
  $out += "WoW folder: " + $where
  $descs = @(Find-SavedVariables -Root $cfg.wowPath | ForEach-Object { Describe-File $_ $cfg })
  $diags = @(Find-SavedVariables -Root $cfg.wowPath -Names $DiagFiles | ForEach-Object { Describe-File $_ $cfg })
  $shown = 0
  $cute = Test-CuteBundle
  foreach ($g in @(Get-GameFolders -Root $cfg.wowPath)) {
    $st = Get-QuestBankState $g
    $saves = @($descs | Where-Object { $_.game -eq $g } | Sort-Object { $_.written } -Descending)
    # (Cute Combat's file, the latest two accounts: one line each, after the QuestBank files)
    $fights = @($diags | Where-Object { $_.game -eq $g } | Sort-Object { $_.written } -Descending | Select-Object -First 2)
    if ($cute) {
      # (the copy that came with Cute: Cute in each game folder it is in, and the saved files)
      $cs = Get-CuteState $g
      if (-not $cs.ok -and -not $cs.quest -and $saves.Count -eq 0 -and $fights.Count -eq 0) { continue }
      $out += ""
      $out += (Split-Path $g -Leaf) + ": " + (Describe-CuteState $cs)
      foreach ($d in $saves) { if ($shown -lt 6) { $out += "   " + $d.text; $shown++ } }
      foreach ($d in $fights) { $out += "   " + $d.text }
      continue
    }
    # game folders where QuestBank never was are none of our business
    if ($st.state -eq "missing" -and -not $st.probe -and $saves.Count -eq 0 -and $fights.Count -eq 0) { continue }
    $out += ""
    $out += (Split-Path $g -Leaf) + ": " + (Describe-QuestBankState $st)
    $pn = Get-ProbeNote $g $st
    if ($pn) { $out += "   " + $pn }
    # a changed .toc (new files) loads only when WoW starts, so a running game keeps the old QuestBank
    $last = @($saves | Where-Object { $_.ver } | Select-Object -First 1)
    if ($st.state -eq "ok" -and $last.Count -gt 0 -and (Compare-Version $st.ver $last[0].ver) -eq 1) {
      $start = Get-WowStart $g
      if ($start -and (-not $st.installed -or $start -lt $st.installed)) {
        $out += "   WoW needs a restart to load QuestBank " + $st.ver + " (a /reload is not enough); the last save came from " + $last[0].ver + "."
      } elseif (-not $start) {
        $out += "   QuestBank " + $st.ver + " loads the next time you start WoW; the last save came from " + $last[0].ver + "."
      }
    }
    $hidden = 0
    foreach ($d in $saves) {
      if ($shown -lt 6) { $out += "   " + $d.text; $shown++ } else { $hidden++ }
    }
    if ($hidden -gt 0) { $out += "   ... and " + $hidden + " more" }
    foreach ($d in $fights) { $out += "   " + $d.text }
  }
  if ($descs.Count -eq 0 -and $cute) { $out += ""; $out += "No Cute_Quest.lua yet: log a character out once with one of Cute's quest modules on (Cute's Settings, Modules)." }
  elseif ($descs.Count -eq 0) { $out += ""; $out += "No QuestBank.lua yet: log a character out once with QuestBank installed." }
  $tail = @()
  if (Test-Path -LiteralPath $LogFile) { $tail = @(Get-Content -LiteralPath $LogFile -Tail 5) }
  if ($tail.Count -eq 0) { $tail = @("none yet") }
  $out += ""
  $out += "Last activity:"
  $out += $tail
  $out += ""
  $out += "If your game lives elsewhere, right-click the QuestBank Uploader icon by the clock and pick Choose WoW folder."
  return ($out -join "`n")
}

function Show-Status {
  Add-Type -AssemblyName System.Windows.Forms | Out-Null
  $cfg = Read-Config
  if (-not $cfg) {
    [System.Windows.Forms.MessageBox]::Show("QuestBank Uploader is not installed. Run Install.bat first.", $AppName) | Out-Null
    return
  }
  $msg = (Get-StatusText $cfg) + "`n`nSend now?"
  $r = [System.Windows.Forms.MessageBox]::Show($msg, $AppName, [System.Windows.Forms.MessageBoxButtons]::YesNo)
  if ($r -eq [System.Windows.Forms.DialogResult]::Yes) {
    [System.Windows.Forms.MessageBox]::Show((Send-Changes), $AppName) | Out-Null
  }
}

# The folder picker, for the tray menu and for an install that finds no game folder; "" when cancelled
function Pick-WowFolder {
  try {
    Add-Type -AssemblyName System.Windows.Forms | Out-Null
    $dlg = New-Object System.Windows.Forms.FolderBrowserDialog
    $dlg.Description = "Pick your World of Warcraft folder, or the game folder inside it that holds WTF and Interface."
    $dlg.ShowNewFolderButton = $false
    $owner = New-Object System.Windows.Forms.Form
    $owner.TopMost = $true
    $ok = ($dlg.ShowDialog($owner) -eq [System.Windows.Forms.DialogResult]::OK)
    $owner.Dispose()
    if ($ok) { return $dlg.SelectedPath }
  } catch { }
  return ""
}

# A folder as Windows' shell reports it (Startup, Programs, Desktop), "" when it has none
function Get-ShellFolder([string]$name) {
  try { return [Environment]::GetFolderPath($name) } catch { return "" }
}

# Where shortcuts live: Startup (the tray at every login), the Start menu, and the Desktop as Windows
# reports it (OneDrive's when OneDrive holds the Desktop). Every OneDrive Desktop is listed as well, so
# Uninstall finds the copies older installers left there.
function Get-ShortcutDirs {
  $d = @{ startup = (Get-ShellFolder "Startup"); programs = (Get-ShellFolder "Programs"); desktop = (Get-ShellFolder "Desktop"); desktops = @() }
  $desk = @()
  if ($d.desktop -and (Test-Path -LiteralPath $d.desktop)) { $desk += $d.desktop } else { $d.desktop = "" }
  $ods = @($env:OneDrive, $env:OneDriveConsumer, $env:OneDriveCommercial)
  if ($env:USERPROFILE) { $ods += (Join-Path $env:USERPROFILE "OneDrive") }
  foreach ($od in $ods) {
    if (-not $od) { continue }
    $p = PathOf $od "Desktop"
    if ((Test-Path -LiteralPath $p) -and -not ($desk -contains $p)) { $desk += $p }
  }
  # no Desktop answer at all: the first OneDrive Desktop is the one to use
  if (-not $d.desktop -and $desk.Count -gt 0) { $d.desktop = $desk[0] }
  $d.desktops = $desk
  return $d
}

# Every place a shortcut of this name may sit
function Get-ShortcutPaths([string]$name) {
  $d = Get-ShortcutDirs
  $out = @()
  foreach ($dir in @(@($d.startup, $d.programs) + $d.desktops)) {
    if ($dir) { $out += (PathOf $dir ($name + ".lnk")) }
  }
  return $out
}

function New-Shortcut([string]$path, [string]$arguments, [string]$description) {
  $ws = New-Object -ComObject WScript.Shell
  $lnk = $ws.CreateShortcut($path)
  $lnk.TargetPath = "powershell.exe"
  $lnk.Arguments = $arguments
  $lnk.WorkingDirectory = $AppDir
  $ico = PathOf $AppDir $IconFile
  if (Test-Path -LiteralPath $ico) { $lnk.IconLocation = "$ico,0" }
  $lnk.Description = $description
  $lnk.Save()
}

# Ends any running tray, an old ForeverProbe Sync's included, so install and uninstall never leave a
# stale icon behind or two trays sending the same file
function Stop-Tray {
  try {
    $procs = @(Get-CimInstance Win32_Process -Filter "Name = 'powershell.exe' OR Name = 'pwsh.exe'" -ErrorAction Stop |
      Where-Object { $_.ProcessId -ne $PID -and $_.CommandLine -match '-Tray' -and ($_.CommandLine -match [regex]::Escape($ScriptFile) -or $_.CommandLine -match $LegacyScript) })
    foreach ($p in $procs) { Stop-Process -Id $p.ProcessId -Force -ErrorAction SilentlyContinue }
    foreach ($p in $procs) { Wait-Process -Id $p.ProcessId -Timeout 5 -ErrorAction SilentlyContinue }
  } catch { }
}

# Whether a tray still holds its mutex (a tray Stop-Tray could not end)
function Test-TrayRunning([string]$mutexName) {
  $m = $null
  try {
    if ([System.Threading.Mutex]::TryOpenExisting($mutexName, [ref]$m)) { $m.Dispose(); return $true }
  } catch { }
  return $false
}

function Start-Tray {
  $target = PathOf $AppDir $ScriptFile
  # one argument string: Start-Process joins a list with spaces and would split the path at "QuestBank Uploader"
  Start-Process powershell -ArgumentList ("-NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File `"" + $target + "`" -Tray") -WindowStyle Hidden
}

# The oldest ForeverProbe Sync builds ran as a scheduled task; $true when there was one to delete
function Remove-LegacyTask {
  try {
    schtasks /Query /TN "$LegacyName" 2>$null | Out-Null
    if ($LASTEXITCODE -ne 0) { return $false }
    schtasks /Delete /TN "$LegacyName" /F 2>$null | Out-Null
    return $true
  } catch { return $false }
}

# What ForeverProbe Sync had: its WoW folder and what it had sent of QuestBank.lua (so nothing goes
# twice). Its endpoint is the site's own and its ForeverProbe.lua entries are no longer watched, so
# neither comes along. $null when it was never installed.
function Read-LegacyConfig {
  $file = Join-Path $LegacyDir "config.json"
  if (-not (Test-Path -LiteralPath $file)) { return $null }
  $out = @{ wowPath = ""; sent = @{} }
  try {
    $raw = Get-Content -LiteralPath $file -Raw | ConvertFrom-Json
    if ($raw.PSObject.Properties["wowPath"] -and $raw.wowPath) { $out.wowPath = [string]$raw.wowPath }
    if ($raw.PSObject.Properties["sent"] -and $raw.sent) {
      foreach ($p in $raw.sent.PSObject.Properties) {
        if ($p.Name -match '[\\/]QuestBank\.lua$') { $out.sent[$p.Name] = [string]$p.Value }
      }
    }
  } catch { }
  return $out
}

# Clears ForeverProbe Sync away once its settings are safe in ours: the scheduled task, every shortcut and
# its folder in AppData. The player's saved files stay. $true when anything of it was there.
function Remove-LegacyInstall {
  $found = Remove-LegacyTask
  foreach ($lnk in @(Get-ShortcutPaths $LegacyName)) {
    if (Test-Path -LiteralPath $lnk) {
      $found = $true
      Remove-Item -LiteralPath $lnk -Force -ErrorAction SilentlyContinue
    }
  }
  if (Test-Path -LiteralPath $LegacyDir) {
    $found = $true
    try { Remove-Item -LiteralPath $LegacyDir -Recurse -Force -ErrorAction Stop }
    catch { Write-Host ("  Could not remove " + $LegacyDir + " :: " + $_.Exception.Message) -ForegroundColor Red }
  }
  return $found
}

function Ask-YesNo([string]$question) {
  for ($i = 0; $i -lt 3; $i++) {
    $a = Read-Host $question
    if ($null -eq $a) { return $false }
    if ($a -match '^\s*[yYjJ]') { return $true }
    if ($a -match '^\s*[nN]') { return $false }
  }
  return $false
}

# This copy came with Cute (Cute.txt beside the script): it never puts QuestBank in, since a loaded QuestBank puts
# Cute's quests to sleep
function Test-CuteBundle {
  if (-not $Self) { return $false }
  return (Test-Path -LiteralPath (PathOf (Split-Path -Parent $Self) "Cute.txt"))
}

# The QuestBank_Finds data addon that came in the same download: next to this folder, or inside it
function Find-BundledFinds {
  if (-not $Self) { return $null }
  $here = Split-Path -Parent $Self
  foreach ($c in @((PathOf (Split-Path -Parent $here) $FindsAddon), (PathOf $here $FindsAddon))) {
    if (Test-Path -LiteralPath (PathOf $c ($FindsAddon + ".toc"))) { return $c }
  }
  return $null
}

# Puts QuestBank_Finds into each game folder that has QuestBank or Cute's quests and not it yet (with -Refresh, at
# install, its .toc again where it is): its Finds.lua only where none is there yet (one fetched from the site is newer
# than the download's). One @{ game; ok; new; error } a game folder it went into, new when it was not there before.
# From the download, or from the copy Install keeps beside the installed script, so a QuestBank or Cute put in after
# Install gets it at the next pass
function Add-FindsAddon($cfg, [switch]$Refresh) {
  $src = Find-BundledFinds
  if (-not $src) { return }
  foreach ($g in @(Get-GameFolders -Root $cfg.wowPath)) {
    $addons = PathOf $g "Interface" "AddOns"
    if (-not ((Test-Path -LiteralPath (PathOf $addons "QuestBank" "QuestBank.toc")) -or (Test-Path -LiteralPath (PathOf $addons "Cute_Quest" "Cute_Quest.toc")))) { continue }
    $dest = PathOf $addons $FindsAddon
    $label = Split-Path $g -Leaf
    if ((Test-Path -LiteralPath $dest) -and ((Resolve-Path -LiteralPath $dest).Path -eq (Resolve-Path -LiteralPath $src).Path)) { @{ game = $label; ok = $true; new = $false }; continue }
    $had = Test-Path -LiteralPath (PathOf $dest ($FindsAddon + ".toc"))
    if ($had -and -not $Refresh) { continue }
    try {
      New-Item -ItemType Directory -Force -Path $dest -ErrorAction Stop | Out-Null
      Copy-Item -LiteralPath (PathOf $src ($FindsAddon + ".toc")) -Destination $dest -Force -ErrorAction Stop
      if (-not (Test-Path -LiteralPath (PathOf $dest "Finds.lua"))) { Copy-Item -LiteralPath (PathOf $src "Finds.lua") -Destination $dest -Force -ErrorAction Stop }
      @{ game = $label; ok = $true; new = (-not $had) }
    } catch {
      @{ game = $label; ok = $false; new = $false; error = $_.Exception.Message }
    }
  }
}

# At install: QuestBank_Finds into each game folder that has QuestBank or Cute's quests, then the day's finds, once
function Install-FindsAddon($cfg) {
  $n = 0
  foreach ($a in @(Add-FindsAddon $cfg -Refresh)) {
    if ($a.ok) { $n++ } else { Write-Host ("    " + $a.game + ": could not put the finds in :: " + $a.error) -ForegroundColor Red }
  }
  if ($n -gt 0) {
    Write-Host ("  What players' games found and agree on comes into the game once a day (QuestBank_Finds, " + $n + " game folder(s)).")
    Update-Finds $cfg -Force
  }
}

# The QuestBank addon folder that came in the same download: next to this folder, or inside it
function Find-BundledQuestBank {
  if (-not $Self) { return $null }
  $here = Split-Path -Parent $Self
  foreach ($c in @((PathOf (Split-Path -Parent $here) "QuestBank"), (PathOf $here "QuestBank"))) {
    if (Test-Path -LiteralPath (PathOf $c "QuestBank.toc")) { return $c }
  }
  return $null
}

# The game's interface number from its executable's version (1.60.1.x is 16001), or $null
function Get-GameInterface($game) {
  try {
    $exe = Get-GameExe $game
    if (-not $exe) { return $null }
    $v = [System.Diagnostics.FileVersionInfo]::GetVersionInfo($exe)
    if ($v.FileMajorPart -le 0 -and $v.FileMinorPart -le 0) { return $null }
    return ($v.FileMajorPart * 10000 + $v.FileMinorPart * 100 + $v.FileBuildPart)
  } catch { return $null }
}

# Whether the game in this folder can load the addon: its major version is one the .toc lists (1 for
# Forever's 1.60 and Era's 1.15 alike, so a Forever patch the .toc hasn't caught up with still counts;
# _retail_'s 11 doesn't). When the game's version can't be read, the answer is yes, and the player decides.
function Test-GameRunsAddon($game, $ifaces) {
  $i = Get-GameInterface $game
  if (-not $i -or -not $ifaces -or $ifaces.Count -eq 0) { return $true }
  foreach ($x in $ifaces) { if ([math]::Floor($x / 10000) -eq [math]::Floor($i / 10000)) { return $true } }
  return $false
}

# Whether any account in this game folder has a QuestBank.lua: QuestBank has run there
function Test-HasSaves($game) {
  foreach ($a in @(Get-ChildItem -LiteralPath (PathOf $game "WTF" "Account") -Directory -ErrorAction SilentlyContinue)) {
    if (Test-Path -LiteralPath (PathOf $a.FullName "SavedVariables" $WatchFile)) { return $true }
  }
  return $false
}

# A game folder as config.json's declined list holds it
function Get-FolderKey($game) {
  $p = $game
  try { $p = (Resolve-Path -LiteralPath $game).Path } catch { }
  return $p.TrimEnd('\', '/').ToLowerInvariant()
}

# Swaps AddOns\QuestBank for a copy of $src without the game ever seeing half a folder: the copy is made
# in Interface\QuestBank.new, the old folder becomes Interface\QuestBank.bak (one backup, the previous one
# goes), then the new one moves in. Both moves stay on one drive, so each is a rename. Never elevates.
function Copy-QuestBank($src, $addons) {
  $iface = Split-Path -Parent $addons
  $dest = PathOf $addons "QuestBank"
  $stage = PathOf $iface "QuestBank.new"
  $bak = PathOf $iface "QuestBank.bak"
  try {
    if (-not (Test-Path -LiteralPath $addons)) { New-Item -ItemType Directory -Force -Path $addons -ErrorAction Stop | Out-Null }
    if (Test-Path -LiteralPath $stage) { Remove-Folder $stage }
    Copy-Item -LiteralPath $src -Destination $stage -Recurse -Force -ErrorAction Stop
    if (-not (Test-Path -LiteralPath (PathOf $stage "QuestBank.toc"))) { throw "the copy came out incomplete" }
    $backedUp = $false
    if (Test-Path -LiteralPath $dest) {
      if (Test-Path -LiteralPath $bak) { Remove-Folder $bak }
      Move-Item -LiteralPath $dest -Destination $bak -ErrorAction Stop
      $backedUp = $true
    }
    try {
      Move-Item -LiteralPath $stage -Destination $dest -ErrorAction Stop
    } catch {
      # put the old one back rather than leave no QuestBank at all
      if ($backedUp -and -not (Test-Path -LiteralPath $dest)) { Move-Item -LiteralPath $bak -Destination $dest -ErrorAction SilentlyContinue }
      throw
    }
    return @{ ok = $true; backup = $backedUp; bak = $bak }
  } catch {
    $msg = $_.Exception.Message
    if (Test-Path -LiteralPath $stage) { try { Remove-Folder $stage } catch { } }
    return @{ ok = $false; error = $msg }
  }
}

# Puts the QuestBank addon from this download into each game folder: an older or equal copy is replaced,
# a newer one is left alone (one sitting a folder too deep moves up), a linked AddOns\QuestBank is the
# player's own, and a game folder without QuestBank is asked about once (only where its game can load
# QuestBank). Only Interface\AddOns\QuestBank is written: never WTF, saved files or other addons.
function Install-QuestBankAddon($cfg) {
  if (Test-CuteBundle) {
    Write-Host "  This copy came with Cute, so QuestBank is not put in: Cute carries its own."
    if (@(Get-GameFolders -Root $cfg.wowPath | Where-Object { (Get-CuteState $_).quest }).Count -eq 0) {
      Write-Host "  Copy the Cute and Cute_Quest folders from this download into your game's Interface\AddOns,"
      Write-Host "  as with Cute alone. The uploader puts its finds beside them by itself, then or later."
    }
    return
  }
  $src = Find-BundledQuestBank
  if (-not $src) {
    Write-Host "  The QuestBank addon folder didn't come with this copy, so your addons are as they were."
    return
  }
  $toc = Read-Toc (PathOf $src "QuestBank.toc")
  $ver = $toc.ver
  $games = @(Get-GameFolders -Root $cfg.wowPath)
  if ($games.Count -eq 0) {
    Write-Host "  No WoW game folder found, so QuestBank was not put in. Copy the QuestBank folder"
    Write-Host "  from this download into your game's Interface\AddOns yourself."
    return
  }
  Write-Host ("  The QuestBank addon (" + $ver + ") in your game folders:")
  $changed = @()
  foreach ($g in $games) {
    $label = Split-Path $g -Leaf
    $st = Get-QuestBankState $g
    $dest = PathOf $st.addons "QuestBank"
    if ((Test-Path -LiteralPath $dest) -and ((Resolve-Path -LiteralPath $dest).Path -eq (Resolve-Path -LiteralPath $src).Path)) {
      Write-Host ("    " + $label + ": QuestBank " + $ver + " (this download sits in AddOns itself)")
      continue
    }
    if ($st.link) {
      Write-Host ("    " + $label + ": AddOns\QuestBank links to another folder, so it stays as it is.")
      continue
    }
    $from = $src; $fromVer = $ver; $was = $null
    if ($st.state -eq "ok" -or $st.state -eq "deep") {
      $was = $st.ver
      if (-not $was) { $was = "a copy with no version" }
      $cmp = Compare-Version $ver $st.ver
      if ($null -ne $cmp -and $cmp -lt 0) {
        if ($st.state -eq "ok") {
          Write-Host ("    " + $label + ": QuestBank " + $st.ver + " is newer than this download's, so it stays.")
          continue
        }
        # newer than this download, but where the game never loads it: that copy moves up
        $from = PathOf $dest "QuestBank"; $fromVer = $st.ver
      }
      # the game reads a .toc's file list only when it starts: a /reload or a logout before the restart
      # would run the new files the old list names and miss the new ones
      if ($st.state -eq "ok" -and $was -ne $ver -and (Get-WowStart $g)) {
        if (-not (Ask-YesNo ("    " + $label + ": WoW is running. Update QuestBank " + $was + " to " + $ver + " now and restart WoW right after? (Y/N)"))) {
          Write-Host ("    " + $label + ": QuestBank " + $was + " left as it is; run Install.bat again once WoW is closed.")
          continue
        }
      }
    } else {
      $key = Get-FolderKey $g
      if (@($cfg.declined) -contains $key) {
        Write-Host ("    " + $label + ": left without QuestBank, as you chose before.")
        continue
      }
      # past game folders whose game can't load QuestBank (_retail_ and the like), unless QuestBank or
      # ForeverProbe has been there
      if (-not (Test-GameRunsAddon $g $toc.ifaces) -and -not $st.probe -and -not (Test-HasSaves $g)) {
        Write-Host ("    " + $label + ": skipped, its game can't load QuestBank.")
        continue
      }
      if (-not (Ask-YesNo ("    " + $label + ": QuestBank isn't there. Put it in? (Y/N)"))) {
        Write-Host ("    " + $label + ": left without QuestBank, and Install won't ask again. To add it later, copy")
        Write-Host ("    the QuestBank folder from this download into that game's Interface\AddOns.")
        $cfg.declined = @(@($cfg.declined) + $key)
        Save-Config $cfg
        continue
      }
    }
    $r = Copy-QuestBank $from $st.addons
    if (-not $r.ok) {
      Write-Host ("    " + $label + ": could not write to " + $st.addons + " :: " + $r.error) -ForegroundColor Red
      Write-Host ("    Copy the QuestBank folder from this download there yourself.") -ForegroundColor Red
      Log ("could not put QuestBank " + $fromVer + " in " + $label + " :: " + $r.error)
      continue
    }
    # what the game loads at its next start is new, unless the same version was copied over itself
    if ($st.state -ne "ok" -or $was -ne $fromVer) { $changed += [pscustomobject]@{ game = $g; ver = $fromVer } }
    if ($from -ne $src) {
      Write-Host ("    " + $label + ": QuestBank " + $fromVer + " (newer than this download's) sat one folder too deep; moved up into AddOns (the folder as it was is in Interface\QuestBank.bak).") -ForegroundColor Green
      Log ("QuestBank " + $fromVer + " moved up a folder in " + $label)
    } elseif (-not $was) {
      Write-Host ("    " + $label + ": QuestBank " + $ver + " put in.") -ForegroundColor Green
      Log ("QuestBank " + $ver + " put in " + $label)
    } elseif ($was -eq $ver) {
      Write-Host ("    " + $label + ": QuestBank " + $ver + " copied in fresh (the one that was there is in Interface\QuestBank.bak).") -ForegroundColor Green
      Log ("QuestBank " + $ver + " copied fresh into " + $label)
    } else {
      Write-Host ("    " + $label + ": QuestBank " + $was + " updated to " + $ver + " (the old one is in Interface\QuestBank.bak).") -ForegroundColor Green
      Log ("QuestBank " + $was + " updated to " + $ver + " in " + $label)
    }
    if ($st.state -eq "renamed" -or $st.state -eq "inside") {
      Write-Host ("    The copy in AddOns\" + $st.where + " is one the game never loaded: you can delete it.")
    }
  }
  foreach ($g in $games) {
    $pn = Get-ProbeNote $g (Get-QuestBankState $g)
    if ($pn) { Write-Host ("    " + (Split-Path $g -Leaf) + ": " + $pn.Substring(0, 1).ToLowerInvariant() + $pn.Substring(1)) }
  }
  $restart = @($changed | Where-Object { Get-WowStart $_.game })
  if ($restart.Count -gt 0) {
    $vs = (@($restart | ForEach-Object { $_.ver } | Select-Object -Unique) -join " / ")
    Write-Host ("  WoW is running: restart it to load QuestBank " + $vs + " (a /reload is not enough).") -ForegroundColor Yellow
  }
}

function Show-Banner {
  Write-Host ""
  Write-Host "  Q U E S T B A N K   U P L O A D E R" -ForegroundColor Yellow
  Write-Host "  foreverrank.com/questbank" -ForegroundColor DarkGray
  Write-Host ""
}

function Install-Uploader {
  Show-Banner
  Write-Host "  Sends what QuestBank or Cute noted in the world to foreverrank.com after each"
  Write-Host "  session, never a name, so what you discover in game reaches everyone's QuestBank."
  Write-Host "  No account, nothing to type."
  Write-Host ""
  New-Item -ItemType Directory -Force -Path $AppDir | Out-Null
  Stop-Tray

  # Settings: ours as they are (a reinstall keeps the WoW folder and what was sent), plus whatever the
  # old ForeverProbe Sync knew that ours doesn't
  $cfg = Read-Config
  if (-not $cfg) { $cfg = ConvertTo-Config $null }
  $legacy = Read-LegacyConfig
  if ($legacy) {
    if (-not $cfg.wowPath -and $legacy.wowPath) { $cfg.wowPath = $legacy.wowPath }
    foreach ($k in @($legacy.sent.Keys)) { if (-not $cfg.sent.ContainsKey($k)) { $cfg.sent[$k] = $legacy.sent[$k] } }
  }
  if ($WowPath) { $cfg.wowPath = $WowPath }
  if ($Endpoint) {
    if ($Endpoint -eq $DefaultEndpoint) { $cfg.endpointSet = "" } else { $cfg.endpointSet = $Endpoint }
  }
  Save-Config $cfg

  # (PowerShell names ignore case: $target, never $self, or $Self would be lost)
  $target = PathOf $AppDir $ScriptFile
  if ($Self -and -not ((Test-Path -LiteralPath $target) -and ((Resolve-Path -LiteralPath $target).Path -eq (Resolve-Path -LiteralPath $Self).Path))) {
    Copy-Item -LiteralPath $Self -Destination $target -Force
    $srcIco = PathOf (Split-Path -Parent $Self) $IconFile
    if (Test-Path -LiteralPath $srcIco) { Copy-Item -LiteralPath $srcIco -Destination (PathOf $AppDir $IconFile) -Force }
    # the installed copy keeps whether it came with Cute (Cute.txt) and the data addon, to put in beside a QuestBank or
    # a Cute that comes later
    $cuteTxt = PathOf (Split-Path -Parent $Self) "Cute.txt"
    if (Test-Path -LiteralPath $cuteTxt) { Copy-Item -LiteralPath $cuteTxt -Destination (PathOf $AppDir "Cute.txt") -Force }
    elseif (Test-Path -LiteralPath (PathOf $AppDir "Cute.txt")) { Remove-Item -LiteralPath (PathOf $AppDir "Cute.txt") -Force }
    $finds = Find-BundledFinds
    if ($finds) {
      $keep = PathOf $AppDir $FindsAddon
      New-Item -ItemType Directory -Force -Path $keep | Out-Null
      foreach ($n in @(($FindsAddon + ".toc"), "Finds.lua")) { Copy-Item -LiteralPath (PathOf $finds $n) -Destination $keep -Force }
    }
  }

  # only now that its settings are ours: the old uploader goes
  if (Remove-LegacyInstall) {
    $bits = "its tray icon and shortcuts are gone"
    $carried = 0
    if ($legacy) { $carried = $legacy.sent.Count }
    if ($carried -gt 0) { $bits += ", and what it already sent won't go again" }
    Write-Host ("  Replaced ForeverProbe Sync: " + $bits + ".")
    Log ("took over the old uploader's settings (" + $carried + " sent file(s))")
  }
  if (Test-TrayRunning $LegacyMutex) {
    Write-Host "  The old ForeverProbe Sync icon is still by the clock: right-click it and pick Exit." -ForegroundColor Yellow
  }
  if (Test-TrayRunning $TrayMutex) {
    Write-Host "  An older QuestBank Uploader icon is still by the clock: right-click it, pick Exit, then run Install.bat again." -ForegroundColor Yellow
  }

  if (-not $cfg.wowPath -and @(Get-GameFolders).Count -eq 0) {
    Write-Host "  No WoW game folder in the usual places. Pick your World of Warcraft folder"
    Write-Host "  in the window that opens (Cancel skips this; the tray menu can do it later)."
    $picked = Pick-WowFolder
    if ($picked) {
      $cfg.wowPath = $picked
      Save-Config $cfg
      Log ("WoW folder set to " + $picked)
      Write-Host ("  WoW folder: " + $picked)
    }
  }

  # Startup runs the tray at every login; the Start menu and Desktop icons open Status
  $dirs = Get-ShortcutDirs
  $trayArgs = "-NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File `"" + $target + "`" -Tray"
  $statusArgs = "-NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File `"" + $target + "`" -Status"
  $made = @()
  foreach ($s in @(
      @{ dir = $dirs.startup; args = $trayArgs; desc = "QuestBank Uploader in the tray" },
      @{ dir = $dirs.programs; args = $statusArgs; desc = "QuestBank Uploader: status and Send now" },
      @{ dir = $dirs.desktop; args = $statusArgs; desc = "QuestBank Uploader: status and Send now" })) {
    if (-not $s.dir -or -not (Test-Path -LiteralPath $s.dir)) { continue }
    $dest = PathOf $s.dir ($AppName + ".lnk")
    try {
      New-Shortcut $dest $s.args $s.desc
      $made += $dest
    } catch {
      Write-Host ("  Could not make the shortcut " + $dest + " :: " + $_.Exception.Message) -ForegroundColor Red
    }
  }

  Write-Host ""
  Install-QuestBankAddon $cfg
  Install-FindsAddon $cfg
  Log "installed"
  Start-Tray

  Write-Host ""
  Write-Host "  Installed." -ForegroundColor Green
  Write-Host "  The QuestBank Uploader icon is in the system tray by the clock. It sends every"
  Write-Host "  30 minutes and comes back at every login; right-click it for Send now, Status"
  Write-Host "  and Exit. The desktop icon opens the same Status box."
  $found = @(Find-SavedVariables -Root $cfg.wowPath)
  if ($found.Count -eq 0 -and (Test-CuteBundle)) { Write-Host "  No Cute_Quest.lua yet: it appears after your first logout with one of Cute's quest modules on." }
  elseif ($found.Count -eq 0) { Write-Host "  No QuestBank.lua yet: it appears after your first logout with QuestBank." }
  else { foreach ($f in $found) { Write-Host ("  Watching " + $f) } }
  foreach ($f in @(Find-SavedVariables -Root $cfg.wowPath -Names $DiagFiles)) { Write-Host ("  Watching " + $f + " (Cute Combat's fight diagnostics only, no names)") }
}

function Uninstall-Uploader {
  Stop-Tray
  Remove-LegacyTask | Out-Null
  foreach ($n in @($AppName, $LegacyName)) {
    foreach ($lnk in @(Get-ShortcutPaths $n)) {
      if (Test-Path -LiteralPath $lnk) { Remove-Item -LiteralPath $lnk -Force -ErrorAction SilentlyContinue }
    }
  }
  foreach ($d in @($AppDir, $LegacyDir)) {
    if (Test-Path -LiteralPath $d) { Remove-Item -LiteralPath $d -Recurse -Force -ErrorAction SilentlyContinue }
  }
  Write-Host "QuestBank Uploader removed. The QuestBank addon and your saved files are as they were."
}

if ($Uninstall) {
  Uninstall-Uploader
  exit
}

if ($Install) {
  Install-Uploader
  Write-Host ""
  Read-Host "  Press Enter to close" | Out-Null
  exit
}

if ($Status) {
  Show-Status
  exit
}

if ($Tray) {
  Add-Type -AssemblyName System.Windows.Forms | Out-Null
  Add-Type -AssemblyName System.Drawing | Out-Null

  # One icon in the tray is plenty; a second launch bows out quietly.
  $fresh = $false
  $mutex = New-Object System.Threading.Mutex($true, $TrayMutex, [ref]$fresh)
  if (-not $fresh) { exit }

  $icoFile = PathOf $AppDir $IconFile
  if (-not (Test-Path -LiteralPath $icoFile)) { $icoFile = PathOf (Split-Path -Parent $Self) $IconFile }
  $script:notify = New-Object System.Windows.Forms.NotifyIcon
  if (Test-Path -LiteralPath $icoFile) { $script:notify.Icon = New-Object System.Drawing.Icon($icoFile) }
  else { $script:notify.Icon = [System.Drawing.SystemIcons]::Application }
  $script:notify.Text = $AppName

  # $loud shows every outcome (Send now); the timer's passes show a balloon only when something went.
  $script:doSend = {
    param([bool]$loud)
    $msg = Send-Changes
    if ($loud -or $script:sentThisPass -gt 0) {
      $script:notify.BalloonTipTitle = $AppName
      $script:notify.BalloonTipText  = $msg
      $script:notify.ShowBalloonTip(4000)
    }
  }

  $menu = New-Object System.Windows.Forms.ContextMenuStrip
  [void]$menu.Items.Add("Send now", $null, { & $script:doSend $true })
  [void]$menu.Items.Add("Status", $null, { Show-Status })
  [void]$menu.Items.Add("Choose WoW folder...", $null, {
    $picked = Pick-WowFolder
    if ($picked) {
      $cfg = Read-Config
      if ($cfg) {
        $cfg.wowPath = $picked
        Save-Config $cfg
        Log ("WoW folder set to " + $picked)
        & $script:doSend $true
      }
    }
  })
  [void]$menu.Items.Add((New-Object System.Windows.Forms.ToolStripSeparator))
  [void]$menu.Items.Add("Exit", $null, {
    $script:timer.Stop()
    $script:notify.Visible = $false
    $script:notify.Dispose()
    [System.Windows.Forms.Application]::Exit()
  })
  $script:notify.ContextMenuStrip = $menu
  $script:notify.Visible = $true

  # First pass shortly after the icon appears, then every 30 minutes.
  $script:timer = New-Object System.Windows.Forms.Timer
  $script:timer.Interval = 15000
  $script:timer.Add_Tick({
    $script:timer.Interval = 1800000
    & $script:doSend $false
  })
  $script:timer.Start()
  Log "tray up"

  [System.Windows.Forms.Application]::Run((New-Object System.Windows.Forms.ApplicationContext))
  $mutex.ReleaseMutex()
  exit
}

# Default (and -SendNow): one quiet pass
$result = Send-Changes
if ($SendNow) { Write-Host $result }
