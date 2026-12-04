#Requires -Version 7
<#
Install the prebuilt server from this repository's GitHub release, instead of building it with scripts\build.ps1.
You need neither WSL nor a compiler.

The archive is checked against the SHA-256 recorded in releases.json. tensorfold-native.exe goes into bin\,
tfgrammar.dll into lib\, and the archive's BUILD-INFO.txt and licence notices into build\prebuilt\.

  scripts\get-prebuilt.ps1 [-Tag v1.0] [-Repo owner/name] [-Zip archive.zip]

  -Tag   the release (default: the newest in releases.json)
  -Repo  the GitHub repository (default: this clone's "origin" remote)
  -Zip   install from an archive you already downloaded
#>
param([string]$Tag, [string]$Repo, [string]$Zip)
$ErrorActionPreference = 'Stop'
$Here = Split-Path -Parent $PSScriptRoot
$rel = Get-Content (Join-Path $Here 'releases.json') -Raw | ConvertFrom-Json -AsHashtable
if (-not $Tag) { $Tag = $rel.Keys | Sort-Object { [version]$_.TrimStart('v') } | Select-Object -Last 1 }
$r = $rel[$Tag]
if (-not $r) { throw "releases.json lists no release $Tag (it has: $($rel.Keys -join ', '))" }

if (-not $Zip) {
  if (-not $Repo) {
    $url = git -C $Here remote get-url origin 2>$null
    # "$url", not $url: $null -notmatch gives an empty array, which is false
    if ("$url" -notmatch 'github\.com[:/]([^/]+/[^/]+?)(\.git)?/?$') { throw 'this clone has no GitHub remote "origin": pass -Repo owner/name, or download the archive yourself and pass -Zip' }
    $Repo = $Matches[1]
  }
  New-Item -ItemType Directory -Force (Join-Path $Here 'build') | Out-Null
  $Zip = Join-Path $Here "build\$($r.asset)"
  curl.exe -fL --retry 5 -o $Zip "https://github.com/$Repo/releases/download/$Tag/$($r.asset)"
  if ($LASTEXITCODE -ne 0) { throw "downloading $($r.asset) from github.com/$Repo (release $Tag) failed" }
}
$h = (Get-FileHash $Zip -Algorithm SHA256).Hash.ToLower()
if ($h -ne $r.sha256) { throw "SHA-256 mismatch for ${Zip}: $h, releases.json expects $($r.sha256)" }

$dst = Join-Path $Here 'build\prebuilt'
if (Test-Path $dst) { Remove-Item $dst -Recurse -Force }
New-Item -ItemType Directory -Force $dst | Out-Null
& "$env:SystemRoot\System32\tar.exe" -xf $Zip -C $dst
if ($LASTEXITCODE -ne 0) { throw "extracting $Zip failed" }
$exe = Join-Path $dst 'bin\tensorfold-native.exe'
if ((Get-FileHash $exe -Algorithm SHA256).Hash.ToLower() -ne $r.exe_sha256) { throw 'the archive holds an unexpected tensorfold-native.exe' }
$bin = Join-Path $Here 'bin'
New-Item -ItemType Directory -Force $bin | Out-Null
Copy-Item $exe (Join-Path $bin 'tensorfold-native.exe.new') -Force
Move-Item (Join-Path $bin 'tensorfold-native.exe.new') (Join-Path $bin 'tensorfold-native.exe') -Force
Remove-Item (Join-Path $dst 'bin') -Recurse -Force
$grammar = Join-Path $dst 'lib\tfgrammar.dll'   # structured output and required tool calls; lib\ beside bin\
$hasGrammar = Test-Path $grammar
if ($hasGrammar) {
  New-Item -ItemType Directory -Force (Join-Path $Here 'lib') | Out-Null
  Copy-Item $grammar (Join-Path $Here 'lib\tfgrammar.dll') -Force
  Remove-Item (Join-Path $dst 'lib') -Recurse -Force
}
"installed $($r.server) ($Tag) into $bin$(if ($hasGrammar) { ' and lib\tfgrammar.dll' }); notices in $dst"
& (Join-Path $bin 'tensorfold-native.exe') --version
