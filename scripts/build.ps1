#Requires -Version 7
<#
Build the TensorFold server for Qwen4-35B-A3B natively for Windows on Arm (RTX Spark N1X, sm_121).

The CUDA kernels are built in WSL with Linux nvcc (scripts/wsl-fatbins.sh). Kernels are GPU code (fatbins) and do
not depend on the host OS. The Windows server is then built by Zig alone and embeds them (-Dfatbins), so neither
Visual Studio nor a Windows CUDA toolkit is needed. Both halves are built from upstream TensorFold c05d9ff3 plus
patches/, and the build stops if the kernels' source tree is not the Windows checkout's.

  scripts\build.ps1 [-InstallNvcc] [-SkipFatbins] [-Distro Ubuntu]

  -InstallNvcc  let the WSL half install nvcc 13.5, its headers and g++ from NVIDIA's apt repository (asks for the
                WSL user's sudo password; installs no driver: WSL uses the Windows driver)
  -SkipFatbins  reuse build\fatbin-a3b as it is
  -Distro       the WSL distribution (an Ubuntu on arm64; wsl -l -v lists them)

Results: bin\tensorfold-native.exe (the server), bin\tf-cuda-test.exe (GPU tests: info, smoke, glue, ...) and
lib\tfgrammar.dll (structured output and required tool calls; built from xgrammar v0.2.8).
#>
param([switch]$InstallNvcc, [switch]$SkipFatbins, [string]$Distro = 'Ubuntu')
$ErrorActionPreference = 'Stop'
$Here = Split-Path -Parent $PSScriptRoot
$Build = Join-Path $Here 'build'
$Bin = Join-Path $Here 'bin'
$Base = 'c05d9ff3'
$ZigV = '0.17.0'
$ZigSha = '0a59d91fa1cb40cf068e9b0954434ce973500c7a2ea749f1e01af62cdab52d26'
$Fatbins = Join-Path $Build 'fatbin-a3b'
New-Item -ItemType Directory -Force $Build, $Bin | Out-Null
$sw = [Diagnostics.Stopwatch]::StartNew()

# 1. The kernels, in WSL.
if (-not $SkipFatbins) {
  $wslScript = (wsl.exe -d $Distro --exec wslpath -a (Join-Path $PSScriptRoot 'wsl-fatbins.sh')).Trim()
  if ($LASTEXITCODE -ne 0 -or -not $wslScript) { throw "WSL distribution '$Distro' is not reachable (wsl -l -v lists them)" }
  $wslArgs = @('-d', $Distro, '--exec', 'bash', $wslScript)   # --exec: no login shell expanding the arguments
  if ($InstallNvcc) { $wslArgs += '--install-nvcc' }
  & wsl.exe @wslArgs
  if ($LASTEXITCODE -ne 0) { throw 'building the kernels in WSL failed' }
}
$manifest = Join-Path $Fatbins 'MANIFEST.txt'
if (-not (Test-Path $manifest)) { throw "no ${manifest}: run without -SkipFatbins" }

# 2. Zig for Windows on Arm.
$zigDir = Join-Path $Build "zig-aarch64-windows-$ZigV"
$zig = Join-Path $zigDir 'zig.exe'
if (-not (Test-Path $zig)) {
  $zip = "$zigDir.zip"
  curl.exe -fsSL -o $zip "https://ziglang.org/download/$ZigV/zig-aarch64-windows-$ZigV.zip"
  if ($LASTEXITCODE -ne 0) { throw 'downloading Zig failed' }
  $h = (Get-FileHash $zip -Algorithm SHA256).Hash.ToLower()
  if ($h -ne $ZigSha) { Remove-Item $zip; throw "Zig download: SHA-256 mismatch ($h)" }
  & "$env:SystemRoot\System32\tar.exe" -xf $zip -C $Build   # Windows' own tar reads zips quickly
  Remove-Item $zip
}

# 3. TensorFold at the pinned commit, plus the patches.
$tf = Join-Path $Build 'TensorFold'
if (-not (Test-Path (Join-Path $tf '.git'))) {
  git clone -q -c core.autocrlf=false https://github.com/ashhart/TensorFold.git $tf
  if ($LASTEXITCODE -ne 0) { throw 'cloning TensorFold failed' }
}
git -C $tf am --abort 2>$null
git -C $tf checkout -q --detach $Base
if ($LASTEXITCODE -ne 0) { throw "checking out $Base failed (local changes in $tf?)" }
$patches = @(Get-ChildItem (Join-Path $Here 'patches') -Filter '*.patch' | Sort-Object Name | ForEach-Object FullName)
git -C $tf -c user.name=recipe -c user.email=recipe@localhost am -q @patches
if ($LASTEXITCODE -ne 0) { git -C $tf am --abort 2>$null; throw 'applying patches/ failed' }
$tree = (git -C $tf rev-parse 'HEAD^{tree}').Trim()
$kernelTree = ((Get-Content $manifest -TotalCount 1) -split ' ')[1]
if ($tree -ne $kernelTree) { throw "the kernels were built from tree $kernelTree, this checkout is ${tree}: rebuild them (without -SkipFatbins)" }
"source tree $tree (the kernels' too)"

# 4. The server and the GPU test runner, embedding the kernels. Only these two: upstream's other native tools
#    (tf-muse, tf-qwen3-asr) use Linux-only socket code and do not build for Windows.
Push-Location $tf
try {
  & $zig build native install-cuda-contract-runner -Dsm=121 -Dflashnext-shape=a3b -Dstrip=true "-Dfatbins=$Fatbins" --prefix zig-out-a3b
  if ($LASTEXITCODE -ne 0) { throw 'zig build failed' }
} finally { Pop-Location }
foreach ($exe in 'native\bin\tensorfold-native.exe', 'bin\tf-cuda-test.exe') {
  $src = Join-Path $tf "zig-out-a3b\$exe"
  $dst = Join-Path $Bin (Split-Path $exe -Leaf)
  Copy-Item $src "$dst.new" -Force
  Move-Item "$dst.new" $dst -Force
}

# 5. The grammar library for structured output and required or named tool calls: TensorFold's tf_grammar.cc with
#    xgrammar v0.2.8, compiled by Zig. The server loads it from lib\ beside bin\.
$xg = Join-Path $Build 'xgrammar'
if (-not (Test-Path (Join-Path $xg '.git'))) {
  git clone -q -c core.autocrlf=false -c advice.detachedHead=false --branch v0.2.8 --recurse-submodules https://github.com/mlc-ai/xgrammar $xg
  if ($LASTEXITCODE -ne 0) { throw 'cloning xgrammar failed' }
}
Push-Location $tf
try {
  & $zig build grammar "-Dxgrammar=$xg" --prefix zig-out-a3b
  if ($LASTEXITCODE -ne 0) { throw 'zig build grammar failed' }
} finally { Pop-Location }
$lib = Join-Path $Here 'lib'
New-Item -ItemType Directory -Force $lib | Out-Null
Copy-Item (Join-Path $tf 'zig-out-a3b\native\lib\tfgrammar.dll') $lib -Force
"built in $([int]$sw.Elapsed.TotalSeconds) s"
& (Join-Path $Bin 'tensorfold-native.exe') --version
& (Join-Path $Bin 'tf-cuda-test.exe') info
