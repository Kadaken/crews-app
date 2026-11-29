# pack-windows.ps1 - build the user-facing Windows zip for Crews
# Native. Mirrors CodeOp's scripts/pack-windows.ps1 (the proven PQPW zip
# shape: READ ME FIRST.txt + Install/Uninstall .cmd + app\), adjusted for
# Crews's one structural difference: the app needs its Python bridge beside
# it, so the package carries a bridge\ folder and a setup script the
# installer runs.
#
# Run on the Windows build machine, AFTER a release build:
#   cd C:\src\crews\app
#   flutter build windows --release
#   powershell -ExecutionPolicy Bypass -File ..\scripts\pack-windows.ps1
#
# Pass -Repo if the clone lives somewhere other than C:\src\crews.

param([string]$Repo = 'C:\src\crews')

$ErrorActionPreference = 'Stop'

$runner  = Join-Path $Repo 'app\build\windows\x64\runner'
$release = Join-Path $runner 'Release'
if (-not (Test-Path (Join-Path $release 'crews.exe'))) {
  throw "No release build at $release - run 'flutter build windows --release' in $Repo\app first."
}

# The version in Windows Settings > Apps comes from pubspec.yaml, not a
# hand-typed number here, so it cannot go stale. A package that lies about
# its version is worse than a package that failed to build.
$pubspec = Join-Path $Repo 'app\pubspec.yaml'
$versionMatch = Select-String -Path $pubspec -Pattern '^version:\s*([0-9][^+\s]*)' | Select-Object -First 1
if (-not $versionMatch) {
  throw "Could not find the version in $pubspec - refusing to package with an unknown version."
}
$crewsVersion = $versionMatch.Matches[0].Groups[1].Value

$out = Join-Path $runner "crews-$crewsVersion-windows"
$zip = Join-Path $runner "crews-$crewsVersion-windows-x64.zip"
Remove-Item -Recurse -Force $out -ErrorAction SilentlyContinue
Remove-Item -Force $zip -ErrorAction SilentlyContinue
New-Item -ItemType Directory -Force -Path $out | Out-Null
Copy-Item -Recurse -Force $release (Join-Path $out 'app')

# MSVC runtime beside the exe: without these a PC that never installed the
# redistributable kills the app silently on launch. Sourced ONLY from the
# licensed Visual Studio Redistributable directory (VCToolsRedistDir), for
# app-local deployment, per Microsoft's own guidance -- never from a
# machine's centrally installed C:\Windows\System32 copy, which carries no
# redistribution licence of its own:
#   https://learn.microsoft.com/en-us/cpp/windows/determining-which-dlls-to-redistribute?view=msvc-170
#   https://learn.microsoft.com/en-us/visualstudio/releases/2026/redistribution
$vcRedistRoot = $env:VCToolsRedistDir
if (-not $vcRedistRoot) {
  throw 'VCToolsRedistDir is not set. Run this script from a Visual Studio Developer PowerShell (which sets it to the licensed VC Redistributable directory) so the MSVC runtime DLLs come from an approved source -- never from C:\Windows\System32.'
}
$vcRedistCrtCandidates = @(Get-ChildItem -Path (Join-Path $vcRedistRoot 'x64') -Directory -Filter 'Microsoft.VC*.CRT' -ErrorAction SilentlyContinue)
if ($vcRedistCrtCandidates.Count -ne 1) {
  throw "Expected exactly one x64 Microsoft.VC*.CRT folder under $vcRedistRoot; found $($vcRedistCrtCandidates.Count). Refusing to guess which one is the real redistributable source."
}
$vcRedistCrtDir = $vcRedistCrtCandidates[0].FullName
foreach ($f in 'msvcp140.dll','vcruntime140.dll','vcruntime140_1.dll') {
  $vcSrc = Join-Path $vcRedistCrtDir $f
  if (-not (Test-Path $vcSrc)) { throw "Missing MSVC redistributable file: $vcSrc" }
  Copy-Item -Force $vcSrc (Join-Path $out 'app')
}

# The bridge: the same four files install-windows.ps1 installs. Python itself
# is NOT bundled - the installer checks for a real Python 3 and says exactly
# what to do when it is missing.
$bridgeOut = Join-Path $out 'bridge'
$toolsOut  = Join-Path $bridgeOut 'tools'
New-Item -ItemType Directory -Force -Path $bridgeOut, $toolsOut | Out-Null
Copy-Item -Force (Join-Path $Repo 'crews_server.py')          $bridgeOut
Copy-Item -Force (Join-Path $Repo 'commands.py')                $bridgeOut
Copy-Item -Force (Join-Path $Repo 'ed25519_verify.py')          $bridgeOut
Copy-Item -Force (Join-Path $Repo 'tools\crews_batch_server.py') $toolsOut
Copy-Item -Force (Join-Path $Repo 'tools\qwen_mcp_bridge.mjs')  $toolsOut

# Packaging pieces, with the real version stamped where @CREWS_VERSION@ sits.
$pk = Join-Path $Repo 'app\windows\packaging'
foreach ($name in 'READ ME FIRST.txt','Install Crews.cmd') {
  (Get-Content -Path (Join-Path $pk $name) -Raw) -replace '@CREWS_VERSION@', $crewsVersion |
    Set-Content -Path (Join-Path $out $name) -NoNewline -Encoding ASCII
}
Copy-Item -Force (Join-Path $pk 'Uninstall Crews.cmd') $out
Copy-Item -Force (Join-Path $pk 'setup-bridge.ps1')              $out
Copy-Item -Force (Join-Path $pk 'start-crews.cmd')     $out
Copy-Item -Recurse -Force (Join-Path $pk 'remove everything')    $out
Copy-Item -Force (Join-Path $Repo 'LICENSE') (Join-Path $out 'LICENSE.txt')

# Third-party legal payload: the bundled fonts, direct Flutter packages,
# and the LobeHub Lobe Icons provenance all need their own notices beside
# Crews's own proprietary licence -- without these the Windows archive
# ships the fonts and icons but not what they require of it.
foreach ($doc in 'THIRD_PARTY_NOTICES.md','OFL-1.1.txt','LOBE_ICONS_MIT.txt') {
  $src = Join-Path $Repo "docs\$doc"
  if (-not (Test-Path $src)) { throw "missing release document: docs\$doc" }
  Copy-Item -Force $src (Join-Path $out $doc)
}

# Sanity: the files whose absence makes the package a brick.
if (-not (Test-Path (Join-Path $out 'app\crews.exe'))) { throw 'crews.exe missing' }
if (-not (Test-Path (Join-Path $out 'app\flutter_windows.dll')))        { throw 'flutter_windows.dll missing' }
if (-not (Test-Path (Join-Path $out 'app\msvcp140.dll')))               { throw 'MSVC runtime missing from the package - the app would die silently on a clean PC' }
if (-not (Test-Path (Join-Path $out 'bridge\crews_server.py')))       { throw 'bridge missing from the package - the app would open an empty white window' }
if (-not (Test-Path (Join-Path $out 'bridge\ed25519_verify.py')))    { throw 'bridge signature verifier missing from the package' }
foreach ($doc in 'THIRD_PARTY_NOTICES.md','OFL-1.1.txt','LOBE_ICONS_MIT.txt') {
  if (-not (Test-Path (Join-Path $out $doc))) { throw "$doc missing from the package - third-party legal payload incomplete" }
}

Compress-Archive -Path $out -DestinationPath $zip -Force
$zipItem = Get-Item $zip
Write-Host ("PACKOK " + $zipItem.Length)
