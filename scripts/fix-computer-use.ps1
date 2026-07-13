[CmdletBinding()]
param(
  [string]$OutputRoot = (Join-Path ([Environment]::GetFolderPath('UserProfile')) 'Downloads\codex-cu-repack'),
  [switch]$Install, [switch]$Launch, [switch]$InstallPrerequisites,
  [switch]$DryRun, [switch]$ForceRebuild, [switch]$KeepWorkDir
)
$ErrorActionPreference = 'Stop'
$LogPrefix = '[cu-fix]'
$Sentinel = '__none__'
function Write-Log { param([string]$M) Write-Host "$LogPrefix $M" }
function Fail { param([string]$M) throw "$LogPrefix error: $M" }

$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$cuLocal = Join-Path $scriptDir 'install-cu-local.ps1'
$cuAsarPatcher = Join-Path $scriptDir 'patch-cu-asar.cjs'
if (-not (Test-Path $cuLocal)) { Fail "missing: $cuLocal" }
if (-not (Test-Path $cuAsarPatcher)) { Fail "missing: $cuAsarPatcher" }

# Phase 1: Diagnose
Write-Log "Phase 1: Diagnose"
$diagOk = $true
& powershell.exe -NoProfile -ExecutionPolicy Bypass -File $cuLocal -StrictVerifyOnly 2>&1 | % {
  Write-Host "$_"; if ($_ -match 'FAIL:') { $script:diagOk = $false }
}
if ($diagOk -and $LASTEXITCODE -eq 0) {
  Write-Log "Computer Use correctly configured. Done."; exit 0
}

# Phase 2: Local Repair
Write-Log "Phase 2: Local Repair"
$localOk = $true
& powershell.exe -NoProfile -ExecutionPolicy Bypass -File $cuLocal -VerifyOnly 2>&1 | % {
  Write-Host "$_"; if ($_ -match 'FAIL:') { $script:localOk = $false }
}
if ($localOk -and $LASTEXITCODE -eq 0) {
  Write-Log "Local repair succeeded. Restart Codex Desktop."
  Write-Log "If still unavailable, re-run with -Install for MSIX repack."; exit 0
}
if (-not $Install) {
  Write-Log "Partial fix. Add -Install for MSIX-level ASAR gate repair."; exit 1
}

# Phase 3: MSIX Repack
Write-Log "Phase 3: MSIX Repack"
$pkg = Get-AppxPackage -Name OpenAI.Codex -ErrorAction Stop | Select -First 1
if (-not $pkg -or -not $pkg.InstallLocation) { Fail 'Codex MSIX not found' }
$srcRoot = $pkg.InstallLocation
if (-not (Test-Path (Join-Path $srcRoot 'app\resources\app.asar'))) { Fail "app.asar not found" }

$OutputRoot = (New-Item -ItemType Directory -Force -Path $OutputRoot).FullName
$stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$workRoot = Join-Path $OutputRoot "cu-$stamp"
$workPkg = Join-Path $workRoot 'pkg'
$asarDir = Join-Path $workRoot 'asar'
$msixPath = Join-Path $OutputRoot "Codex_$($pkg.Version)_cu.msix"

# SDK tools
if ($InstallPrerequisites) {
  if (-not (Get-Command makeappx.exe -EA SilentlyContinue) -or -not (Get-Command signtool.exe -EA SilentlyContinue)) {
    $sdkDir = Join-Path $OutputRoot 'sdk'; New-Item -ItemType Directory -Force -Path $sdkDir | Out-Null
    $url = 'https://api.nuget.org/v3-flatcontainer/microsoft.windows.sdk.buildtools/10.0.26100.7705/microsoft.windows.sdk.buildtools.10.0.26100.7705.nupkg'
    Write-Log "downloading SDK"; Invoke-WebRequest -Uri $url -OutFile (Join-Path $sdkDir 'sdk.nupkg') -UseBasicParsing -TimeoutSec 240
    Expand-Archive (Join-Path $sdkDir 'sdk.nupkg') $sdkDir -Force
    $script:makeappx = (Get-ChildItem $sdkDir -Recurse -Filter 'makeappx.exe' | ? FullName -match '\\x64\\' | Select -First 1).FullName
    $script:signtool = (Get-ChildItem $sdkDir -Recurse -Filter 'signtool.exe' | ? FullName -match '\\x64\\' | Select -First 1).FullName
  }
}
if (-not $script:makeappx) { $script:makeappx = (Get-Command makeappx.exe -EA Stop).Source }
if (-not $script:signtool) { $script:signtool = (Get-Command signtool.exe -EA Stop).Source }

try {
  Write-Log "copying package"; New-Item -ItemType Directory -Force -Path $workPkg | Out-Null
  & robocopy.exe $srcRoot $workPkg /MIR /R:2 /W:1 /NFL /NDL /NJH /NJS /NP | Out-Null
  if ($LASTEXITCODE -gt 7) { Fail "robocopy: $LASTEXITCODE" }
  foreach ($r in @('AppxSignature.p7x','AppxBlockMap.xml','AppxMetadata\CodeIntegrity.cat')) {
    $a = Join-Path $workPkg $r; if (Test-Path $a) { Remove-Item $a -Force }
  }

  Write-Log "extracting ASAR"
  & npx --yes asar extract (Join-Path $workPkg 'app\resources\app.asar') $asarDir
  if ($LASTEXITCODE -ne 0) { Fail "asar extract: $LASTEXITCODE" }

  # Discover targets
  $availTarget = $null; $mainTarget = $null
  foreach ($f in (Get-ChildItem (Join-Path $asarDir 'webview\assets') -Filter 'use-is-plugins-enabled-*.js' -File -EA SilentlyContinue)) {
    $t = Get-Content -Raw -LiteralPath $f.FullName
    if ($t.Contains('featureName:') -and $t.Contains('computer_use') -and $t.Contains('available:')) { $availTarget = $f.FullName; break }
  }
  foreach ($f in (Get-ChildItem (Join-Path $asarDir '.vite\build') -Filter 'main-*.js' -File -EA SilentlyContinue)) {
    $t = Get-Content -Raw -LiteralPath $f.FullName
    if ($t.Contains('CODEX_ELECTRON_ENABLE_WINDOWS_COMPUTER_USE') -and
        $t -match '[a-zA-Z_$][\w$]*=[a-zA-Z_$][\w$]*===`win32`&&[a-zA-Z_$][\w$]*\.CODEX_ELECTRON') { $mainTarget = $f.FullName; break }
  }
  Write-Log "availability: $(if($availTarget){Split-Path -Leaf $availTarget}else{'not found'})"
  Write-Log "main features: $(if($mainTarget){Split-Path -Leaf $mainTarget}else{'not found'})"
  if (-not $availTarget -and -not $mainTarget) { Fail "no Computer Use targets in this version" }

  Write-Log "patching"
  $pargs = @($(if($availTarget){$availTarget}else{$Sentinel}), $(if($mainTarget){$mainTarget}else{$Sentinel}))
  & node $cuAsarPatcher @pargs 2>&1 | % { Write-Host "$_" }
  if ($DryRun) { Write-Log "dry run ok"; exit 0 }

  Write-Log "repacking ASAR"
  & npx --yes asar pack $asarDir (Join-Path $workPkg 'app\resources\app.asar')
  if ($LASTEXITCODE -ne 0) { Fail "asar pack: $LASTEXITCODE" }

  # Update integrity hash
  Write-Log "updating integrity"
  $fs = [IO.File]::Open((Join-Path $workPkg 'app\resources\app.asar'), [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::Read)
  $h = New-Object byte[] 16; $fs.Read($h,0,16)|Out-Null; $sz = [BitConverter]::ToUInt32($h,12)
  $hb = New-Object byte[] $sz; $fs.Read($hb,0,$sz)|Out-Null; $fs.Dispose()
  $sha = [Security.Cryptography.SHA256]::Create()
  $hash = ($sha.ComputeHash($hb)|%{$_.ToString('x2')})-join''; $sha.Dispose()
  $exe = Join-Path $workPkg 'app\Codex.exe'
  $eb = [IO.File]::ReadAllBytes($exe); $ea = [Text.Encoding]::ASCII.GetString($eb)
  if ($ea -match '\[\{"file":"resources\\\\app\.asar","alg":"SHA256","value":"([0-9a-fA-F]{64})"\}\]') {
    $oh = $Matches[1]; if ($oh -ne $hash) {
      $ob = [Text.Encoding]::ASCII.GetBytes($oh); $nb = [Text.Encoding]::ASCII.GetBytes($hash)
      for ($i=0;$i-le$eb.Length-$ob.Length;$i++){ $m=$true
        for ($j=0;$j-lt$ob.Length;$j++){if($eb[$i+$j]-ne$ob[$j]){$m=$false;break}}
        if($m){[Array]::Copy($nb,0,$eb,$i,$nb.Length);[IO.File]::WriteAllBytes($exe,$eb);Write-Log "hash updated";break}
      }
    }
  }

  # Pack + Sign
  Write-Log "packing MSIX"
  [xml]$mf = Get-Content -Raw (Join-Path $workPkg 'AppxManifest.xml'); $pub = $mf.Package.Identity.Publisher
  $cert = Get-ChildItem Cert:\CurrentUser\My -CodeSigningCert -EA SilentlyContinue | ? Subject -eq $pub | Sort NotAfter -Desc | Select -First 1
  if (-not $cert) { Write-Log "creating cert"; $cert = New-SelfSignedCertificate -Type CodeSigningCert -Subject $pub -CertStoreLocation Cert:\CurrentUser\My -NotAfter (Get-Date).AddYears(5) }
  $cf = Join-Path $workRoot 'c.cer'; Export-Certificate -Cert $cert -FilePath $cf -Force|Out-Null
  Import-Certificate -FilePath $cf -CertStoreLocation Cert:\CurrentUser\TrustedPeople|Out-Null
  if (Test-Path $msixPath) { Remove-Item $msixPath -Force }
  & $script:makeappx pack /d $workPkg /p $msixPath /o; if ($LASTEXITCODE -ne 0) { Fail "makeappx: $LASTEXITCODE" }
  Write-Log "signing"; & $script:signtool sign /fd SHA256 /sha1 $cert.Thumbprint $msixPath
  if ($LASTEXITCODE -ne 0) { Fail "signtool: $LASTEXITCODE" }

  # Install
  Write-Log "stopping Codex"
  Get-Process -Name 'Codex' -EA SilentlyContinue | ? { $_.Path -and $_.Path.StartsWith($srcRoot,[StringComparison]::OrdinalIgnoreCase) } | Stop-Process -Force -EA SilentlyContinue
  Write-Log "removing old package"
  try { Remove-AppxPackage -Package $pkg.PackageFullName -PreserveApplicationData -EA Stop } catch { Remove-AppxPackage -Package $pkg.PackageFullName -EA Stop }
  Write-Log "installing"; Add-AppxPackage -Path $msixPath -EA Stop
  $newPkg = Get-AppxPackage -Name OpenAI.Codex -EA Stop | Select -First 1

  Write-Log "post-install local repair"
  & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $cuLocal -VerifyOnly 2>&1 | % { Write-Host "$_" }

  if ($Launch) { $e = Join-Path $newPkg.InstallLocation 'app\Codex.exe'; Start-Process -FilePath $e -WorkingDirectory (Split-Path $e) -WindowStyle Hidden }
  Write-Log "done"
} finally {
  if (-not $KeepWorkDir) { if (Test-Path $workRoot) { Remove-Item $workRoot -Recurse -Force -EA SilentlyContinue } }
}
