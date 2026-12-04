#Requires -Version 7
<#
Package bin\tensorfold-native.exe (from scripts\build.ps1) as a GitHub release asset.

The archive holds the server, BUILD-INFO.txt and the notices a binary needs: this repository's LICENSE and NOTICE,
and TensorFold's NOTICE, THIRD_PARTY_NOTICES.md and LICENSES\. It writes dist\<asset>.zip and
dist\RELEASE-NOTES-<tag>.md, and records the asset's SHA-256 in releases.json, against which scripts\get-prebuilt.ps1
checks downloads. Commit releases.json, then publish exactly that zip, for example:
  gh release create <tag> dist\<asset>.zip --title "<tag>" --notes-file dist\RELEASE-NOTES-<tag>.md

  scripts\make-release.ps1 -Tag v1.0
#>
param([Parameter(Mandatory)][ValidatePattern('^v\d+\.\d+(\.\d+)?$')][string]$Tag)
$ErrorActionPreference = 'Stop'
$Here = Split-Path -Parent $PSScriptRoot
$exe = Join-Path $Here 'bin\tensorfold-native.exe'
$grammar = Join-Path $Here 'lib\tfgrammar.dll'
$tf = Join-Path $Here 'build\TensorFold'
$xg = Join-Path $Here 'build\xgrammar'
$manifest = Join-Path $Here 'build\fatbin-a3b\MANIFEST.txt'
foreach ($p in $exe, $grammar, $tf, $xg, $manifest) { if (-not (Test-Path $p)) { throw "no ${p}: run scripts\build.ps1 first" } }
$tree = (git -C $tf rev-parse 'HEAD^{tree}').Trim()
if ($tree -ne ((Get-Content $manifest -TotalCount 1) -split ' ')[1]) { throw 'build\TensorFold and the kernels differ: rebuild first' }

$asset = "tensorfold-native-qwen4-35b-a3b-windows-arm64-$Tag.zip"
$dist = Join-Path $Here 'dist'
$stage = Join-Path $dist "stage-$Tag"
if (Test-Path $stage) { Remove-Item $stage -Recurse -Force }
New-Item -ItemType Directory -Force (Join-Path $stage 'bin'), (Join-Path $stage 'lib') | Out-Null
Copy-Item $exe (Join-Path $stage 'bin')
Copy-Item $grammar (Join-Path $stage 'lib')
Copy-Item (Join-Path $Here 'LICENSE'), (Join-Path $Here 'NOTICE'), (Join-Path $Here 'NOTICE-TensorFold'), (Join-Path $Here 'THIRD_PARTY_NOTICES.md') $stage
Copy-Item (Join-Path $tf 'LICENSES') $stage -Recurse
# tfgrammar.dll's components, as TensorFold's own archives carry them (picojson's licence is in THIRD_PARTY_NOTICES.md)
Copy-Item (Join-Path $xg 'LICENSE') (Join-Path $stage 'LICENSES\xgrammar-Apache-2.0.txt')
Copy-Item (Join-Path $xg 'NOTICE') (Join-Path $stage 'LICENSES\xgrammar-NOTICE.txt')
Copy-Item (Join-Path $xg '3rdparty\dlpack\LICENSE') (Join-Path $stage 'LICENSES\dlpack-Apache-2.0.txt')

$version = (& $exe --version).Trim()
$nvcc = ((Get-Content $manifest | Select-String '^nvcc ').Line -replace '^nvcc ', '')
$exeSha = (Get-FileHash $exe -Algorithm SHA256).Hash.ToLower()
$grammarSha = (Get-FileHash $grammar -Algorithm SHA256).Hash.ToLower()
$xgVersion = (git -C $xg describe --tags).Trim()
$patches = (Get-ChildItem (Join-Path $Here 'patches') -Filter '*.patch' | Sort-Object Name | ForEach-Object { "  $($_.Name)" }) -join "`n"
$info = @"
$version for Qwen4-35B-A3B (NVFP4) + DFlash2 on an NVIDIA RTX Spark (Windows 11 on Arm, sm_121)
Release $Tag of TF-Qwen4-35B-NVFP4-DFlash2-RTX-Spark.

Source:  TensorFold https://github.com/ashhart/TensorFold at c05d9ff3, with these patches (by drowzeys):
$patches
         source tree $tree
Kernels: NVIDIA nvcc ($nvcc) in WSL, -Dsm=121 -Dflashnext-shape=a3b
Server:  Zig 0.17.0 for aarch64-windows: zig build native -Dsm=121 -Dflashnext-shape=a3b -Dstrip=true -Dfatbins=<kernels>
Grammar: lib/tfgrammar.dll, zig build grammar -Dxgrammar=<xgrammar $xgVersion> (structured output, required tool calls)
SHA-256: bin/tensorfold-native.exe $exeSha
         lib/tfgrammar.dll         $grammarSha

This build serves the Qwen4-35B-A3B shape only. Use it with the repository's scripts (serve.ps1). Image input
additionally needs NVIDIA's cuBLAS (scripts\get-cuda-libs.ps1). Licence: Apache-2.0 (LICENSE). Notices: NOTICE,
NOTICE-TensorFold, THIRD_PARTY_NOTICES.md and LICENSES/.
"@
[IO.File]::WriteAllText((Join-Path $stage 'BUILD-INFO.txt'), ($info -replace "`r`n", "`n") + "`n", [Text.UTF8Encoding]::new($false))

$zip = Join-Path $dist $asset
if (Test-Path $zip) { Remove-Item $zip }
Compress-Archive -Path (Join-Path $stage '*') -DestinationPath $zip -CompressionLevel Optimal
Remove-Item $stage -Recurse -Force
$zipSha = (Get-FileHash $zip -Algorithm SHA256).Hash.ToLower()

$relFile = Join-Path $Here 'releases.json'
$rel = if (Test-Path $relFile) { Get-Content $relFile -Raw | ConvertFrom-Json -AsHashtable } else { [ordered]@{} }
$rel[$Tag] = [ordered]@{ asset = $asset; sha256 = $zipSha; server = $version; tree = $tree; exe_sha256 = $exeSha; grammar_sha256 = $grammarSha }
[IO.File]::WriteAllText($relFile, (($rel | ConvertTo-Json -Depth 3) -replace "`r`n", "`n") + "`n", [Text.UTF8Encoding]::new($false))

$notes = @"
Prebuilt server for Qwen4-35B-A3B (NVFP4) with the DFlash2 drafter on an NVIDIA RTX Spark (N1X), Windows 11 on Arm.
With it, you need neither WSL nor a compiler.

**Install** (in a clone of this repository):
``````powershell
scripts\get-prebuilt.ps1           # downloads $asset and checks its SHA-256
scripts\download-models.ps1        # the checkpoints, 45 GiB
.\serve.ps1 start                  # http://127.0.0.1:8000/v1
``````

**Contents:**
- ``bin/tensorfold-native.exe``: $version, built from TensorFold ``c05d9ff3`` with the four patches in ``patches/``
  (source tree ``$tree``). The kernels were compiled with NVIDIA nvcc 13.5 in WSL and the server with Zig 0.17.0. It
  serves this checkpoint's shape only.
- ``lib/tfgrammar.dll``: TensorFold's grammar library with xgrammar $xgVersion, also built by Zig. It enables
  structured output (``response_format``) and required or named ``tool_choice``.
- ``BUILD-INFO.txt``, plus the licence notices: ``LICENSE`` (Apache-2.0), ``NOTICE``, ``NOTICE-TensorFold``,
  ``THIRD_PARTY_NOTICES.md`` and ``LICENSES/``. ``LICENSES/`` includes xgrammar's and dlpack's licences and xgrammar's
  notice.

**SHA-256:**
- ``$asset``: ``$zipSha``
- ``tensorfold-native.exe``: ``$exeSha``
- ``tfgrammar.dll``: ``$grammarSha``
"@
$notesFile = Join-Path $dist "RELEASE-NOTES-$Tag.md"
[IO.File]::WriteAllText($notesFile, ($notes -replace "`r`n", "`n") + "`n", [Text.UTF8Encoding]::new($false))
"{0}  {1:N1} MiB  sha256 {2}" -f $zip, ((Get-Item $zip).Length / 1MB), $zipSha
"release notes: $notesFile; releases.json updated (commit it before publishing)"
