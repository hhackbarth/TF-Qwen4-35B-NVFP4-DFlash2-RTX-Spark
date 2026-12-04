#Requires -Version 7
<#
Fetch the CUDA runtime libraries the server needs for image input (serve.ps1 -Vision): its image tower runs on
cuBLASLt, which the NVIDIA driver does not include. cuBLAS 13.10 and cudart 13.5 for windows-arm64 come from NVIDIA's
CUDA 13.5.0 redistributable archives, are checked against pinned SHA-256s, and their DLLs land in build\cuda-libs.
They are covered by the NVIDIA CUDA EULA (https://docs.nvidia.com/cuda/eula/) and are downloaded, never committed.
  scripts\get-cuda-libs.ps1
#>
$ErrorActionPreference = 'Stop'
$Here = Split-Path -Parent $PSScriptRoot
$Out = Join-Path $Here 'build\cuda-libs'
$Tmp = Join-Path $Here 'build\cuda-redist'
$Base = 'https://developer.download.nvidia.com/compute/cuda/redist'
$Pkgs = @(
  @{ path = 'libcublas/windows-arm64/libcublas-windows-arm64-13.10.0.20-archive.zip'
     sha = '346c7a5a18b2b1955b48d8a9daf7b7090eba3175e3b721538b2b41ac61954685' }
  @{ path = 'cuda_cudart/windows-arm64/cuda_cudart-windows-arm64-13.5.37-archive.zip'
     sha = '2327bb5c60b24dfdfec4ab12504afc32d93eb22b35c116d1ba8a6f63648e2376' }
)
$stamp = Join-Path $Out 'VERSIONS.txt'
$want = ($Pkgs | ForEach-Object { Split-Path $_.path -Leaf }) -join "`n"
if ((Test-Path $stamp) -and (Get-Content $stamp -Raw).Trim() -eq $want) { "up to date: $Out"; exit 0 }

New-Item -ItemType Directory -Force $Out, $Tmp | Out-Null
foreach ($p in $Pkgs) {
  $zip = Join-Path $Tmp (Split-Path $p.path -Leaf)
  if (-not ((Test-Path $zip) -and (Get-FileHash $zip -Algorithm SHA256).Hash -eq $p.sha)) {
    curl.exe -fL --retry 5 -C - -o $zip "$Base/$($p.path)"   # -C -: a re-run resumes a partial file
    if ($LASTEXITCODE -ne 0) { throw "downloading $($p.path) failed (re-run to resume)" }
    $h = (Get-FileHash $zip -Algorithm SHA256).Hash.ToLower()
    if ($h -ne $p.sha) { Remove-Item $zip; throw "SHA-256 mismatch for $($p.path): $h" }
  }
  $dir = Join-Path $Tmp ([IO.Path]::GetFileNameWithoutExtension($zip))
  if (Test-Path $dir) { Remove-Item $dir -Recurse -Force }
  & "$env:SystemRoot\System32\tar.exe" -xf $zip -C $Tmp
  if ($LASTEXITCODE -ne 0) { throw "extracting $zip failed" }
  Get-ChildItem $dir -Recurse -Filter '*.dll' | Copy-Item -Destination $Out -Force
  Remove-Item $dir -Recurse -Force
}
Set-Content $stamp $want
Remove-Item $Tmp -Recurse -Force
Get-ChildItem $Out -Filter '*.dll' | ForEach-Object { "{0,-28} {1,8:N0} MiB" -f $_.Name, ($_.Length / 1MB) }
