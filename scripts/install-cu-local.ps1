[CmdletBinding()]
param(
  [string]$CodexHome = (Join-Path $env:USERPROFILE '.codex'),
  [switch]$VerifyOnly,
  [switch]$StrictVerifyOnly,
  [switch]$SkipUserEnvironment
)

$ErrorActionPreference = 'Stop'
$LogPrefix = '[cu-local]'
$script:ConfigBackupBeforeOverwrite = @{}

function Write-Log {
  param([string]$Message)
  Write-Host "$LogPrefix $Message"
}

function Write-Utf8NoBom {
  param([string]$Path, [string]$Content)
  New-Item -ItemType Directory -Force -Path (Split-Path -Parent $Path) | Out-Null
  $encoding = [System.Text.UTF8Encoding]::new($false)
  [System.IO.File]::WriteAllText($Path, $Content, $encoding)
}

function Backup-ConfigBeforeOverwrite {
  param([string]$ConfigPath, [string]$Reason = 'config-write')
  if ([string]::IsNullOrWhiteSpace($ConfigPath) -or -not (Test-Path -LiteralPath $ConfigPath -PathType Leaf)) { return }
  $fullPath = [System.IO.Path]::GetFullPath($ConfigPath)
  if ($script:ConfigBackupBeforeOverwrite.ContainsKey($fullPath)) { return }
  $backupRoot = Join-Path (Split-Path -Parent $fullPath) 'backups\config'
  New-Item -ItemType Directory -Force -Path $backupRoot | Out-Null
  $safeReason = ([string]$Reason -replace '[^A-Za-z0-9_.-]', '-').Trim('-')
  if ([string]::IsNullOrWhiteSpace($safeReason)) { $safeReason = 'config-write' }
  $stamp = Get-Date -Format 'yyyyMMdd-HHmmss-fff'
  $backupPath = Join-Path $backupRoot "config.toml.$stamp.$safeReason.bak"
  Copy-Item -LiteralPath $ConfigPath -Destination $backupPath -Force
  $script:ConfigBackupBeforeOverwrite[$fullPath] = $backupPath
  Write-Log "backed up config.toml → $backupPath"
}

function Write-TomlValue {
  param(
    [string]$ConfigPath,
    [string]$Key,
    [string]$Value,
    [string]$Section = $null
  )
  Backup-ConfigBeforeOverwrite $ConfigPath "set-$Key"
  $lines = if (Test-Path -LiteralPath $ConfigPath -PathType Leaf) {
    [System.IO.File]::ReadAllLines($ConfigPath)
  } else { @() }
  $inSection = [string]::IsNullOrWhiteSpace($Section)
  $found = $false
  $newLines = @()
  $sectionAdded = $false
  foreach ($line in $lines) {
    $trimmed = $line.Trim()
    if ($trimmed -match '^\s*\[(.+)\]\s*$') {
      if (-not [string]::IsNullOrWhiteSpace($Section) -and $Matches[1] -eq $Section) {
        $inSection = $true
      } elseif (-not [string]::IsNullOrWhiteSpace($Section) -and $inSection) {
        if (-not $found) {
          $newLines += "$Key = $Value"
          $found = $true
        }
        $inSection = $false
      }
    }
    if ($inSection -and $trimmed -match "^$Key\s*=") {
      $newLines += "$Key = $Value"
      $found = $true
    } else {
      $newLines += $line
    }
  }
  if (-not $found) {
    if (-not [string]::IsNullOrWhiteSpace($Section) -and (-not $sectionAdded)) {
      $newLines += ''
      $newLines += "[$Section]"
      $sectionAdded = $true
    }
    $newLines += "$Key = $Value"
  }
  $content = ($newLines -join "`r`n") + "`r`n"
  [System.IO.File]::WriteAllText($ConfigPath, $content)
}

function Write-TomlSection {
  param([string]$ConfigPath, [string]$Section, [hashtable]$Entries)
  Backup-ConfigBeforeOverwrite $ConfigPath "set-$Section"
  $lines = if (Test-Path -LiteralPath $ConfigPath -PathType Leaf) {
    [System.IO.File]::ReadAllLines($ConfigPath)
  } else { @() }
  $inSection = $false
  $sectionStart = -1
  $sectionEnd = -1
  for ($i = 0; $i -lt $lines.Count; $i++) {
    if ($lines[$i].Trim() -match "^\s*\[$Section\]\s*$") {
      $sectionStart = $i
      $inSection = $true
    } elseif ($inSection -and $lines[$i].Trim() -match '^\s*\[.+\]\s*$') {
      $sectionEnd = $i
      break
    }
  }
  $newLines = @()
  if ($sectionStart -ge 0) {
    for ($i = 0; $i -lt $sectionStart; $i++) { $newLines += $lines[$i] }
    $newLines += ''
    $newLines += "[$Section]"
    foreach ($entry in $Entries.GetEnumerator()) {
      $newLines += "$($entry.Key) = $($entry.Value)"
    }
    if ($sectionEnd -gt $sectionStart) {
      for ($i = $sectionEnd; $i -lt $lines.Count; $i++) { $newLines += $lines[$i] }
    } else {
      $restStart = $sectionStart + 1
      $skipping = $true
      for ($i = $restStart; $i -lt $lines.Count; $i++) {
        if ($lines[$i].Trim() -match '^\s*\[.+\]\s*$') { $skipping = $false }
        if (-not $skipping) { $newLines += $lines[$i] }
      }
    }
  } else {
    $newLines = $lines
    if ($newLines.Count -gt 0 -and $newLines[-1].Trim() -ne '') { $newLines += '' }
    $newLines += ''
    $newLines += "[$Section]"
    foreach ($entry in $Entries.GetEnumerator()) {
      $newLines += "$($entry.Key) = $($entry.Value)"
    }
  }
  $content = ($newLines -join "`r`n") + "`r`n"
  [System.IO.File]::WriteAllText($ConfigPath, $content)
}

function Test-ConfigKey {
  param([string]$ConfigPath, [string]$Key, [string]$ExpectedValue, [string]$Section = $null)
  if (-not (Test-Path -LiteralPath $ConfigPath -PathType Leaf)) { return $false }
  $lines = [System.IO.File]::ReadAllLines($ConfigPath)
  $inSection = [string]::IsNullOrWhiteSpace($Section)
  foreach ($line in $lines) {
    $trimmed = $line.Trim()
    if ($trimmed -match '^\s*\[(.+)\]\s*$') {
      $inSection = (-not [string]::IsNullOrWhiteSpace($Section) -and $Matches[1] -eq $Section)
      continue
    }
    if ($inSection -and $trimmed -match "^$Key\s*=\s*(.+)$") {
      return $Matches[1].Trim() -eq $ExpectedValue
    }
  }
  return $false
}

# ════════════════════════════════════════════════════════════════════════
# Discovery
# ════════════════════════════════════════════════════════════════════════

$pkg = Get-AppxPackage -Name OpenAI.Codex -ErrorAction Stop | Select-Object -First 1
if (-not $pkg -or -not $pkg.InstallLocation) {
  throw 'OpenAI.Codex MSIX package not found'
}
$sourcePluginRoot = Join-Path $pkg.InstallLocation 'app\resources\plugins\openai-bundled'
if (-not (Test-Path -LiteralPath $sourcePluginRoot -PathType Container)) {
  throw "openai-bundled plugin root not found: $sourcePluginRoot"
}

$localBundledDir = Join-Path $CodexHome '.tmp\bundled-marketplaces\openai-bundled'
$pluginCacheRoot = Join-Path $CodexHome 'plugins\cache\openai-bundled'
$configTomlPath = Join-Path $CodexHome 'config.toml'
$cuMsixDir = Join-Path $sourcePluginRoot 'plugins\computer-use'

if (-not (Test-Path -LiteralPath $cuMsixDir -PathType Container)) {
  throw "computer-use plugin not found in MSIX: $cuMsixDir"
}

$cuMsixJson = Join-Path $cuMsixDir '.codex-plugin\plugin.json'
if (-not (Test-Path -LiteralPath $cuMsixJson -PathType Leaf)) {
  throw "computer-use plugin.json not found: $cuMsixJson"
}
$cuPluginVersion = (Get-Content -Raw -LiteralPath $cuMsixJson | ConvertFrom-Json).version
Write-Log "Computer Use plugin version in MSIX: $cuPluginVersion"

# ════════════════════════════════════════════════════════════════════════
# Strict Verify (read-only, no repairs)
# ════════════════════════════════════════════════════════════════════════

if ($StrictVerifyOnly) {
  $allOk = $true

  # Check local marketplace
  $localCuDir = Join-Path $localBundledDir 'plugins\computer-use'
  $localCuJson = Join-Path $localCuDir '.codex-plugin\plugin.json'
  if (-not (Test-Path -LiteralPath $localCuJson -PathType Leaf)) {
    Write-Log "FAIL: computer-use plugin not in local marketplace: $localCuJson"
    $allOk = $false
  }

  # Check config entries
  if (-not (Test-ConfigKey $configTomlPath 'computer_use' 'true' 'features')) {
    Write-Log "FAIL: [features] computer_use = true not set"
    $allOk = $false
  }
  if (-not (Test-ConfigKey $configTomlPath 'sandbox' "'unelevated'" 'windows')) {
    $cuSandbox = Test-ConfigKey $configTomlPath 'sandbox' '"unelevated"' 'windows'
    if (-not $cuSandbox) {
      Write-Log "FAIL: [windows] sandbox != 'unelevated'"
      $allOk = $false
    }
  }
  if (-not (Test-ConfigKey $configTomlPath 'enabled' 'true' "plugins.`"computer-use@openai-bundled`"")) {
    Write-Log "FAIL: [plugins.'computer-use@openai-bundled'] enabled = true not set"
    $allOk = $false
  }

  # Check marketplace source
  $lines = if (Test-Path -LiteralPath $configTomlPath -PathType Leaf) {
    [System.IO.File]::ReadAllLines($configTomlPath)
  } else { @() }
  $hasBundledMarketplace = $false
  foreach ($line in $lines) {
    if ($line.Trim() -match "^source\s*=\s*'.*bundled-marketplaces.*openai-bundled'") {
      $hasBundledMarketplace = $true; break
    }
  }
  if (-not $hasBundledMarketplace) {
    Write-Log "FAIL: [marketplaces.openai-bundled] not configured"
    $allOk = $false
  }

  # Check env var
  $envVal = [Environment]::GetEnvironmentVariable('CODEX_ELECTRON_ENABLE_WINDOWS_COMPUTER_USE', 'User')
  if ($envVal -ne '1') {
    Write-Log "FAIL: CODEX_ELECTRON_ENABLE_WINDOWS_COMPUTER_USE != 1 (got: $envVal)"
    $allOk = $false
  }

  # Runtime check
  $cuClientPath = Join-Path $localCuDir 'scripts\computer-use-client.mjs'
  if (Test-Path -LiteralPath $cuClientPath -PathType Leaf) {
    try {
      $clientResult = & node -e "
        try { const m = require('$($cuClientPath -replace '\\','\\')'); console.log(JSON.stringify({ok:true,exports:Object.keys(m)})); }
        catch(e) { console.log(JSON.stringify({ok:false,error:e.message})); }" 2>&1
      $clientJson = $clientResult | ConvertFrom-Json
      if ($clientJson.ok) {
        Write-Log "client import ok: $($clientResult.Trim())"
      } else {
        Write-Log "FAIL: client import failed: $($clientJson.error)"
        $allOk = $false
      }
    } catch {
      Write-Log "FAIL: client import error: $_"
      $allOk = $false
    }
  } else {
    Write-Log "FAIL: computer-use client not found at $cuClientPath"
    $allOk = $false
  }

  # Helper transport check
  $helperPath = Join-Path $cuMsixDir '..\..\..\..\cua_node\bin\cua-helper.exe'
  if (Test-Path -LiteralPath $helperPath) {
    try {
      $helperResult = & $helperPath --version 2>&1
      Write-Log "helper transport ok: $helperResult"
    } catch {
      Write-Log "FAIL: helper transport error: $_"
      $allOk = $false
    }
  }

  if ($allOk) {
    Write-Log "verification ok"
  } else {
    Write-Log "verification failed"
    exit 1
  }
  exit 0
}

# ════════════════════════════════════════════════════════════════════════
# Verify or Repair
# ════════════════════════════════════════════════════════════════════════

# Sync marketplace from MSIX
Write-Log "syncing bundled marketplace: $sourcePluginRoot → $localBundledDir"
& robocopy.exe $sourcePluginRoot $localBundledDir /MIR /R:2 /W:1 /NFL /NDL /NJH /NJS /NP | Out-Null
if ($LASTEXITCODE -gt 7) {
  throw "robocopy failed: exit $LASTEXITCODE"
}

# Set CODEX_ELECTRON env var
if (-not $SkipUserEnvironment) {
  $envVal = [Environment]::GetEnvironmentVariable('CODEX_ELECTRON_ENABLE_WINDOWS_COMPUTER_USE', 'User')
  if ($envVal -ne '1') {
    [Environment]::SetEnvironmentVariable('CODEX_ELECTRON_ENABLE_WINDOWS_COMPUTER_USE', '1', 'User')
    Write-Log "set CODEX_ELECTRON_ENABLE_WINDOWS_COMPUTER_USE=1 (User)"
  }
  $env:CODEX_ELECTRON_ENABLE_WINDOWS_COMPUTER_USE = '1'
}

# Write config.toml
Write-Log "updating config.toml"
Write-TomlValue $configTomlPath 'computer_use' 'true' 'features'
Write-TomlValue $configTomlPath 'sandbox' "'unelevated'" 'windows'

if (-not (Test-ConfigKey $configTomlPath 'source' "'.*bundled-marketplaces.*openai-bundled'" 'marketplaces.openai-bundled')) {
  $escapedLocalDir = '\\\\?\\' + ($localBundledDir -replace '\\', '\\')
  Write-TomlSection $configTomlPath 'marketplaces.openai-bundled' @{
    last_updated = "'$(Get-Date -Format 'yyyy-MM-ddTHH:mm:ssZ')'"
    source = "'$escapedLocalDir'"
    source_type = "'local'"
  }
}

Write-TomlSection $configTomlPath 'plugins."computer-use@openai-bundled"' @{
  enabled = 'true'
}

# Sync plugin cache
$cuCacheDir = Join-Path $pluginCacheRoot "computer-use\$cuPluginVersion"
Write-Log "syncing plugin cache: $cuCacheDir"
& robocopy.exe $cuMsixDir $cuCacheDir /MIR /R:2 /W:1 /NFL /NDL /NJH /NJS /NP | Out-Null
if ($LASTEXITCODE -gt 7) {
  throw "robocopy cache sync failed: exit $LASTEXITCODE"
}

# Update latest junction
$latestLink = Join-Path $pluginCacheRoot 'computer-use\latest'
if (Test-Path -LiteralPath $latestLink) {
  Remove-Item -LiteralPath $latestLink -Force -ErrorAction SilentlyContinue
}
New-Item -ItemType Junction -Path $latestLink -Target $cuCacheDir -Force | Out-Null
Write-Log "updated latest → $cuPluginVersion"

# ════════════════════════════════════════════════════════════════════════
# Verification
# ════════════════════════════════════════════════════════════════════════

if ($VerifyOnly) {
  # Run StrictVerify equivalent
  $cuClientPath = Join-Path $localBundledDir 'plugins\computer-use\scripts\computer-use-client.mjs'
  if (Test-Path -LiteralPath $cuClientPath -PathType Leaf) {
    try {
      $clientResult = & node -e "
        try { const m = require('$($cuClientPath -replace '\\','\\')'); console.log(JSON.stringify({ok:true,exports:Object.keys(m)})); }
        catch(e) { console.log(JSON.stringify({ok:false,error:e.message})); }" 2>&1
      $clientJson = $clientResult | ConvertFrom-Json
      if ($clientJson.ok) {
        Write-Log "client import ok: $($clientResult.Trim())"
      } else {
        Write-Log "client import FAIL: $($clientJson.error)"
        exit 1
      }
    } catch {
      Write-Log "client import ERROR: $_"
      exit 1
    }
  }

  $helperPath = Join-Path $cuMsixDir '..\..\..\..\cua_node\bin\cua-helper.exe'
  if (Test-Path -LiteralPath $helperPath) {
    try {
      $helperOutput = & $helperPath --version 2>&1
      Write-Log "helper transport ok: $helperOutput"
    } catch {
      Write-Log "helper transport FAIL: $_"
      exit 1
    }
  }

  Write-Log "verification ok"
}

Write-Log "done"
