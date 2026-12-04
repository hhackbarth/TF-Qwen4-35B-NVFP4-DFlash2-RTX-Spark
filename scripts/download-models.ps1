#Requires -Version 7
<#
Download (or resume) RadixArk/Qwen4-35B-A3B-NVFP4 (44 GiB) and RadixArk/Qwen4-35B-A3B-Dflash2 (0.75 GiB) into
models\ (or $env:MODELS). Safe to re-run: finished files are skipped and partial ones resume. The Hugging Face CLI
lives in a venv under build\, so the system Python stays untouched. -Verify checks every weight file against the
SHA-256 Hugging Face lists for it (about a minute).
  scripts\download-models.ps1 [-Verify]
#>
param([switch]$Verify)
$ErrorActionPreference = 'Stop'
$Here = Split-Path -Parent $PSScriptRoot
$Models = if ($env:MODELS) { $env:MODELS } else { Join-Path $Here 'models' }
$Repos = 'Qwen4-35B-A3B-Dflash2', 'Qwen4-35B-A3B-NVFP4'
$venv = Join-Path $Here 'build\venv'
$hf = Join-Path $venv 'Scripts\hf.exe'
if (-not (Test-Path $hf)) {
  if (-not (Get-Command python -ErrorAction SilentlyContinue)) { throw 'needs Python 3 on PATH, for the Hugging Face CLI (winget install Python.Python.3.13)' }
  python -m venv $venv
  if ($LASTEXITCODE -ne 0) { throw 'creating the venv failed' }
  & (Join-Path $venv 'Scripts\python.exe') -m pip install -q -U pip huggingface_hub
  if ($LASTEXITCODE -ne 0) { throw 'installing huggingface_hub failed' }
}
$env:HF_HUB_DISABLE_XET = '1'   # plain HTTP: partial files resume
$env:HF_HUB_DOWNLOAD_TIMEOUT = '60'
foreach ($m in $Repos) {
  for ($try = 1; ; $try++) {
    & $hf download "RadixArk/$m" --local-dir (Join-Path $Models $m) --max-workers 2
    if ($LASTEXITCODE -eq 0) { break }
    if ($try -ge 20) { throw "downloading $m failed 20 times" }
    Write-Warning "download of $m interrupted (try $try); resuming in 30 s"
    Start-Sleep -Seconds 30
  }
}
if ($Verify) {
  $bad = 0
  foreach ($m in $Repos) {
    foreach ($e in (Invoke-RestMethod "https://huggingface.co/api/models/RadixArk/$m/tree/main") | Where-Object { $_.lfs }) {
      $p = Join-Path (Join-Path $Models $m) $e.path
      $ok = (Test-Path $p) -and (Get-FileHash $p -Algorithm SHA256).Hash -eq $e.lfs.oid
      if (-not $ok) { $bad++ }
      "{0} {1}/{2}" -f $(if ($ok) { 'ok ' } else { 'BAD' }), $m, $e.path
    }
  }
  if ($bad) { throw "$bad file(s) differ from Hugging Face's: delete them and re-run" }
}
