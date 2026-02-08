param(
  [Parameter(Mandatory=$false)]
  [string]$BaseUrl = "",

  [Parameter(Mandatory=$false)]
  [int]$TtlMs = 1000,

  [Parameter(Mandatory=$false)]
  [ValidateSet("user","project")]
  [string]$Scope = "user",

  [Parameter(Mandatory=$false)]
  [string]$InitKeys = "default",

  [Parameter(Mandatory=$false)]
  [switch]$NoPrompt,

  [Parameter(Mandatory=$false)]
  [switch]$UnsetOverrides,

  [Parameter(Mandatory=$false)]
  [switch]$Help
)

function Show-Help {
@"
Install-cc-key-switch.ps1 - one-click setup for Claude Code apiKeyHelper key switching

Usage:
  .\Install-cc-key-switch.ps1 -BaseUrl <URL> [options]

Options:
  -BaseUrl <URL>        Required unless prompted. Gateway base URL (same host).
                        Examples:
                          https://gateway.example.com
                          https://gateway.example.com/anthropic

  -TtlMs <ms>           apiKeyHelper TTL cache in milliseconds (default: 1000)

  -Scope user|project   Where to write settings.json (default: user)
                        user    -> %USERPROFILE%\.claude\settings.json
                        project -> .\.claude\settings.json (current directory)

  -InitKeys <list>      Comma-separated key names to prompt/create (default: default)
                        Example: -InitKeys "default,cheap,premium"

  -NoPrompt             Do not prompt for key contents; only install tooling/config

  -UnsetOverrides       Add unsets to your PowerShell profile for ANTHROPIC_API_KEY / ANTHROPIC_AUTH_TOKEN
                        (These override apiKeyHelper if present)

  -Help                 Show this help

After install:
  cc-key list
  cc-key add cheap
  cc-key use cheap
  cc-key status
  cc-key show --reveal

Notes:
  - apiKeyHelper is configured in settings.json; it will provide auth to BOTH Authorization and X-Api-Key headers.
  - This installer adds %USERPROFILE%\.claude\bin to your user PATH and current session PATH.
"@
}

function Test-ValidKeyName([string]$Name) {
  return ($Name -match '^[A-Za-z0-9._-]+$')
}

function Assert-ValidKeyName([string]$Name, [string]$Context = "key name") {
  if ([string]::IsNullOrWhiteSpace($Name) -or -not (Test-ValidKeyName $Name)) {
    throw "Invalid $Context '$Name'. Allowed chars: A-Z a-z 0-9 . _ -"
  }
}

function ConvertTo-Hashtable($InputObject) {
  if ($null -eq $InputObject) { return $null }

  if ($InputObject -is [System.Collections.IDictionary]) {
    $table = @{}
    foreach ($key in $InputObject.Keys) {
      $table[$key] = ConvertTo-Hashtable $InputObject[$key]
    }
    return $table
  }

  if ($InputObject -is [System.Collections.IEnumerable] -and -not ($InputObject -is [string])) {
    $items = @()
    foreach ($item in $InputObject) {
      $items += ,(ConvertTo-Hashtable $item)
    }
    return $items
  }

  if ($InputObject -is [pscustomobject]) {
    $table = @{}
    foreach ($prop in $InputObject.PSObject.Properties) {
      $table[$prop.Name] = ConvertTo-Hashtable $prop.Value
    }
    return $table
  }

  return $InputObject
}

if ($Help) { Show-Help; exit 0 }

if ([string]::IsNullOrWhiteSpace($BaseUrl)) {
  $BaseUrl = Read-Host "Enter gateway BaseUrl (e.g. https://host or https://host/anthropic)"
  if ([string]::IsNullOrWhiteSpace($BaseUrl)) { throw "BaseUrl is required." }
}

$InitKeyNames = $InitKeys.Split(",") | ForEach-Object { $_.Trim() } | Where-Object { $_ -ne "" }
foreach ($n in $InitKeyNames) {
  Assert-ValidKeyName $n "init key name"
}

$HomeClaude = Join-Path $env:USERPROFILE ".claude"
$BinDir     = Join-Path $HomeClaude "bin"
$KeyDir     = Join-Path $HomeClaude "keys"
$CurrentFile= Join-Path $HomeClaude "current-channel"

New-Item -ItemType Directory -Force -Path $BinDir, $KeyDir | Out-Null

# current channel default
if (!(Test-Path $CurrentFile)) { Set-Content -NoNewline -Path $CurrentFile -Value "default" -Encoding ASCII }
if ((Get-Content $CurrentFile -Raw).Trim().Length -eq 0) { Set-Content -NoNewline -Path $CurrentFile -Value "default" -Encoding ASCII }

# ----------------------------
# Write cc-key.ps1
# ----------------------------
$CcKeyPs1 = Join-Path $BinDir "cc-key.ps1"
@'
param(
  [Parameter(Position=0)]
  [string]$Command = "help",
  [Parameter(ValueFromRemainingArguments=$true)]
  [string[]]$Args
)

$BaseDir = Join-Path $env:USERPROFILE ".claude"
$KeyDir = Join-Path $BaseDir "keys"
$CurrentFile = Join-Path $BaseDir "current-channel"

function Usage {
@"
cc-key - manage Claude gateway keys (name -> key content), used by apiKeyHelper

Usage:
  cc-key list
  cc-key status
  cc-key use <name>
  cc-key show [<name>] [--reveal]
  cc-key add <name> [--stdin]
  cc-key remove <name>
  cc-key help

Storage:
  - Keys:     %USERPROFILE%\.claude\keys\<name>.key
  - Current:  %USERPROFILE%\.claude\current-channel

Notes:
  - 'show' defaults to masked; use --reveal for full key.
"@
}

function Ensure-Dirs {
  New-Item -ItemType Directory -Force -Path $KeyDir | Out-Null
  if (!(Test-Path $CurrentFile)) { Set-Content -NoNewline -Path $CurrentFile -Value "default" -Encoding ASCII }
}

function KeyPath([string]$name) { Join-Path $KeyDir ($name + ".key") }

function Test-ValidKeyName([string]$name) {
  return ($name -match '^[A-Za-z0-9._-]+$')
}

function Assert-ValidKeyName([string]$name, [string]$context = "key name") {
  if ([string]::IsNullOrWhiteSpace($name) -or -not (Test-ValidKeyName $name)) {
    "Invalid $context '$name'. Allowed chars: A-Z a-z 0-9 . _ -"
    exit 2
  }
}

function MaskKey([string]$k) {
  if ($k.Length -le 8) { return "****" }
  return ($k.Substring(0,4) + "…" + $k.Substring($k.Length-4,4))
}

function ReadCurrent {
  if (Test-Path $CurrentFile) { return (Get-Content $CurrentFile -Raw).Trim() }
  return ""
}

switch ($Command) {
  "list" {
    Ensure-Dirs
    if (Test-Path $KeyDir) {
      Get-ChildItem -Path $KeyDir -Filter "*.key" | ForEach-Object {
        $_.BaseName
      } | Sort-Object
    }
  }
  "status" {
    Ensure-Dirs
    $cur = ReadCurrent
    if ([string]::IsNullOrWhiteSpace($cur)) { "Current: (not set)"; break }
    Assert-ValidKeyName $cur "current key name"
    $p = KeyPath $cur
    if (!(Test-Path $p)) { "Current: $cur (missing key file: $p)"; exit 1 }
    $key = (Get-Content $p -Raw).Trim()
    "Current: $cur"
    "Key: $(MaskKey $key)"
  }
  "use" {
    Ensure-Dirs
    if ($Args.Count -lt 1) { Usage; exit 2 }
    $name = $Args[0]
    Assert-ValidKeyName $name
    $p = KeyPath $name
    if (!(Test-Path $p)) { "No such key: $name ($p)"; exit 1 }
    Set-Content -NoNewline -Path $CurrentFile -Value $name -Encoding ASCII
    "Switched to: $name"
  }
  "show" {
    Ensure-Dirs
    $reveal = $false
    $name = $null
    foreach ($a in $Args) {
      if ($a -eq "--reveal") { $reveal = $true }
      elseif (-not $name) { $name = $a }
      else { Usage; exit 2 }
    }
    if (-not $name) { $name = ReadCurrent }
    if ([string]::IsNullOrWhiteSpace($name)) { "No key selected. Use: cc-key use <name>"; exit 1 }
    Assert-ValidKeyName $name
    $p = KeyPath $name
    if (!(Test-Path $p)) { "No such key: $name ($p)"; exit 1 }
    $key = (Get-Content $p -Raw).Trim()
    "Name: $name"
    if ($reveal) { "Key: $key" }
    else {
      "Key: $(MaskKey $key)"
      "(use --reveal to print full key)"
    }
  }
  "add" {
    Ensure-Dirs
    if ($Args.Count -lt 1) { Usage; exit 2 }
    $name = $Args[0]
    Assert-ValidKeyName $name
    $mode = if ($Args.Count -ge 2) { $Args[1] } else { "" }
    $p = KeyPath $name

    if ($mode -eq "--stdin") {
      $key = [Console]::In.ReadToEnd().Trim()
      if ([string]::IsNullOrWhiteSpace($key)) { "Empty key from stdin"; exit 1 }
      Set-Content -NoNewline -Path $p -Value $key -Encoding ASCII
    } else {
      $sec = Read-Host "Enter key for '$name'" -AsSecureString
      $bstr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($sec)
      try { $key = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($bstr) } finally {
        [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($bstr)
      }
      if ([string]::IsNullOrWhiteSpace($key)) { "Empty key"; exit 1 }
      Set-Content -NoNewline -Path $p -Value $key -Encoding ASCII
    }

    "Saved: $name ($p)"
  }
  "remove" {
    Ensure-Dirs
    if ($Args.Count -lt 1) { Usage; exit 2 }
    $name = $Args[0]
    Assert-ValidKeyName $name
    $cur = ReadCurrent
    if ($cur -eq $name) { "Refuse to remove current key '$name'. Switch first."; exit 1 }
    $p = KeyPath $name
    if (!(Test-Path $p)) { "No such key: $name"; exit 1 }
    Remove-Item -Force $p
    "Removed: $name"
  }
  default { Usage }
}
'@ | Set-Content -Path $CcKeyPs1 -Encoding UTF8

# ----------------------------
# Write get-gateway-key.ps1 + cmd shim for apiKeyHelper
# ----------------------------
$HelperPs1 = Join-Path $BinDir "get-gateway-key.ps1"
@'
$BaseDir = Join-Path $env:USERPROFILE ".claude"
$KeyDir = Join-Path $BaseDir "keys"
$CurrentFile = Join-Path $BaseDir "current-channel"

$name = "default"
if (Test-Path $CurrentFile) {
  $tmp = (Get-Content $CurrentFile -Raw).Trim()
  if ($tmp.Length -gt 0) { $name = $tmp }
}

if ($name -notmatch '^[A-Za-z0-9._-]+$') {
  Write-Error "apiKeyHelper error: invalid key name '$name' in $CurrentFile"
  exit 2
}

$keyFile = Join-Path $KeyDir ($name + ".key")
if (!(Test-Path $keyFile)) {
  Write-Error "apiKeyHelper error: missing key file for '$name' at $keyFile"
  exit 2
}

# stdout ONLY the key
$key = (Get-Content $keyFile -Raw).Trim()
[Console]::Out.Write($key)
'@ | Set-Content -Path $HelperPs1 -Encoding UTF8

# cmd shims (so "cc-key" works everywhere and apiKeyHelper can call .cmd)
$CcKeyCmd = Join-Path $BinDir "cc-key.cmd"
@"
@echo off
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0cc-key.ps1" %*
"@ | Set-Content -Path $CcKeyCmd -Encoding ASCII

$HelperCmd = Join-Path $BinDir "get-gateway-key.cmd"
@"
@echo off
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0get-gateway-key.ps1"
"@ | Set-Content -Path $HelperCmd -Encoding ASCII

# ----------------------------
# Add bin dir to PATH (user + current session)
# ----------------------------
$bin = $BinDir
$env:Path = "$bin;$env:Path"

$UserPath = [Environment]::GetEnvironmentVariable("Path","User")
if ([string]::IsNullOrWhiteSpace($UserPath)) {
  [Environment]::SetEnvironmentVariable("Path", $bin, "User")
} elseif ($UserPath -notmatch [Regex]::Escape($bin)) {
  [Environment]::SetEnvironmentVariable("Path", ($UserPath.TrimEnd(';') + ";" + $bin), "User")
}

# Optionally unset overrides (PowerShell profile)
if ($UnsetOverrides) {
  $profilePath = $PROFILE.CurrentUserAllHosts
  $profileDir = Split-Path $profilePath -Parent
  New-Item -ItemType Directory -Force -Path $profileDir | Out-Null
  if (!(Test-Path $profilePath)) { New-Item -ItemType File -Force -Path $profilePath | Out-Null }

  $line1 = 'Remove-Item Env:\ANTHROPIC_API_KEY -ErrorAction SilentlyContinue'
  $line2 = 'Remove-Item Env:\ANTHROPIC_AUTH_TOKEN -ErrorAction SilentlyContinue'
  $content = Get-Content $profilePath -Raw
  if ($content -notmatch [Regex]::Escape($line1)) { Add-Content -Path $profilePath -Value $line1 }
  if ($content -notmatch [Regex]::Escape($line2)) { Add-Content -Path $profilePath -Value $line2 }
}

# ----------------------------
# Write/merge Claude settings.json
# ----------------------------
if ($Scope -eq "user") {
  $target = Join-Path $HomeClaude "settings.json"
} else {
  $projDir = Join-Path (Get-Location) ".claude"
  New-Item -ItemType Directory -Force -Path $projDir | Out-Null
  $target = Join-Path $projDir "settings.json"
}

$data = @{}
if (Test-Path $target) {
  try {
    $loaded = Get-Content $target -Raw | ConvertFrom-Json -ErrorAction Stop
    $data = ConvertTo-Hashtable $loaded
  } catch {
    $data = @{}
  }
}
if (-not ($data -is [hashtable])) { $data = @{} }

$data["apiKeyHelper"] = $HelperCmd

if (-not $data.ContainsKey("env") -or -not ($data["env"] -is [hashtable])) {
  $data["env"] = @{}
}

$data["env"]["ANTHROPIC_BASE_URL"] = $BaseUrl
$data["env"]["CLAUDE_CODE_API_KEY_HELPER_TTL_MS"] = "$TtlMs"

($data | ConvertTo-Json -Depth 50) + "`n" | Set-Content -Path $target -Encoding UTF8

# ----------------------------
# Prompt init keys (optional)
# ----------------------------
if (-not $NoPrompt) {
  foreach ($n in $InitKeyNames) {
    Assert-ValidKeyName $n "init key name"
    $f = Join-Path $KeyDir ($n + ".key")
    if ((Test-Path $f) -and ((Get-Content $f -Raw).Trim().Length -gt 0)) { continue }

    $sec = Read-Host "Enter key for '$n' (hidden)" -AsSecureString
    $bstr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($sec)
    try { $key = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($bstr) } finally {
      [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($bstr)
    }
    if ([string]::IsNullOrWhiteSpace($key)) { throw "Empty key for '$n'. Use -NoPrompt to skip." }
    Set-Content -NoNewline -Path $f -Value $key -Encoding ASCII
  }
}

Write-Host ""
Write-Host "✅ Installed:"
Write-Host "  - cc-key:        $CcKeyCmd"
Write-Host "  - apiKeyHelper:  $HelperCmd"
Write-Host "  - keys dir:      $KeyDir"
Write-Host "  - settings.json: $target"
Write-Host ""
Write-Host "Try:"
Write-Host "  cc-key status"
Write-Host "  cc-key list"
Write-Host "  cc-key show --reveal"
Write-Host "  claude /status"
