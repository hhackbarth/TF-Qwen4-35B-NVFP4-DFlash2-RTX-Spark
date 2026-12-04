#Requires -Version 7
<#
Start, check or stop the OpenAI-compatible server for Qwen4-35B-A3B (NVFP4) with its DFlash2 drafter.

  .\serve.ps1 start [-Mode dflash2|mtp|plain] [-NoVision] [-Port 8000] [-Context 65536] [-Parallel N] [-- extra serve flags]
  .\serve.ps1 status
  .\serve.ps1 stop

  -Mode     dflash2 (default): the DFlash2 drafter; mtp: the checkpoint's own MTP head; plain: no drafts
  -NoVision text only: skip the checkpoint's image tower (1.5 GiB of GPU memory). By default it loads whenever
            scripts\get-cuda-libs.ps1 has fetched the cuBLAS it runs on; -Vision insists on it.
  -Port     default 8000, or the PORT environment variable
  -Context  tokens per stream, default 65536, or the CONTEXT environment variable; the model's own window is 1048576
  -Parallel streams, i.e. requests served at once; default: as many as fit, up to 8 (or the PARALLEL environment
            variable). Each 65,536 tokens of window take about 1.6 GiB per stream: -Context 1048576 -Parallel 2 takes
            2 x 25.8 GiB.
  after --  passed on to `tensorfold-native serve`, for example `-- --host 0.0.0.0` to listen beyond this machine

Defaults for one machine go into serve.local.json beside this script (not committed), for example
  { "Context": 1048576, "Parallel": 2 }
It can set Mode, Port, Context and Parallel; the command line and the environment variables still win.
MODELS overrides the checkpoint folder (default: models\). The server runs in its own minimized console window and
writes serve.log. `stop` sends that console Ctrl+Break, which the server takes like Ctrl+C: it finishes the requests
in flight (up to 20 s) and exits. serve.cmd runs this script from cmd.exe or Explorer.
#>
param(
  [Parameter(Position = 0)][ValidateSet('start', 'status', 'stop')][string]$Action = 'status',
  [ValidateSet('dflash2', 'mtp', 'plain')][string]$Mode = 'dflash2',
  [switch]$Vision,
  [switch]$NoVision,
  [int]$Port = $(if ($env:PORT) { [int]$env:PORT } else { 8000 }),
  [int]$Context = $(if ($env:CONTEXT) { [int]$env:CONTEXT } else { 65536 }),
  [int]$Parallel = $(if ($env:PARALLEL) { [int]$env:PARALLEL } else { 0 }),
  [Parameter(ValueFromRemainingArguments = $true)][string[]]$Extra = @()
)
$ErrorActionPreference = 'Stop'
$Here = $PSScriptRoot
# This machine's defaults: serve.local.json, below the command line and the environment variables.
$LocalConfig = Join-Path $Here 'serve.local.json'
if (Test-Path $LocalConfig) {
  $cfg = Get-Content $LocalConfig -Raw | ConvertFrom-Json
  foreach ($k in @(@('Mode', $null), @('Port', 'PORT'), @('Context', 'CONTEXT'), @('Parallel', 'PARALLEL'))) {
    $name, $envName = $k
    $value = $cfg.PSObject.Properties[$name]?.Value
    if ($null -eq $value -or $PSBoundParameters.ContainsKey($name)) { continue }
    if ($envName -and [Environment]::GetEnvironmentVariable($envName)) { continue }
    try { Set-Variable -Name $name -Value $(if ($name -eq 'Mode') { [string]$value } else { [int]$value }) }
    catch { throw "${LocalConfig}: $name '$value' is not valid (Mode: dflash2, mtp or plain; Port, Context, Parallel: numbers)" }
  }
}
$Models = if ($env:MODELS) { $env:MODELS } else { Join-Path $Here 'models' }
$State = Join-Path $Here 'serve.json'
$Log = Join-Path $Here 'serve.log'
$Bin = Join-Path $Here 'bin\tensorfold-native.exe'
$CudaLibs = Join-Path $Here 'build\cuda-libs'

# The running server, from serve.json, or $null (a stale file is removed).
function Get-Server {
  if (-not (Test-Path $State)) { return $null }
  $s = Get-Content $State -Raw | ConvertFrom-Json
  $p = Get-Process -Id $s.pid -ErrorAction SilentlyContinue
  if ($p -and $p.ProcessName -eq 'tensorfold-native') { return [pscustomobject]@{ state = $s; process = $p } }
  Remove-Item $State -ErrorAction SilentlyContinue
  return $null
}

# Ctrl+Break into the server's console (the server takes it as SIGINT, like Ctrl+C), from a helper process so this
# console is left alone. Not Ctrl+C: a process started from a shell that ignores Ctrl+C inherits that and would never
# see it, while Ctrl+Break cannot be ignored.
function Send-CtrlBreak([int]$TargetPid) {
  $code = @"
using System; using System.Runtime.InteropServices;
public static class Ctl {
  public delegate bool Handler(uint ev);
  static Handler keep = ev => true;  // the helper survives the event it sends
  [DllImport("kernel32.dll")] public static extern bool FreeConsole();
  [DllImport("kernel32.dll")] public static extern bool AttachConsole(uint pid);
  [DllImport("kernel32.dll")] public static extern bool SetConsoleCtrlHandler(Handler h, bool add);
  [DllImport("kernel32.dll")] public static extern bool GenerateConsoleCtrlEvent(uint ev, uint group);
  public static int Send(uint pid) {
    FreeConsole();
    if (!AttachConsole(pid)) return 1;
    SetConsoleCtrlHandler(keep, true);
    bool ok = GenerateConsoleCtrlEvent(1, 0);
    System.Threading.Thread.Sleep(500);
    FreeConsole();
    return ok ? 0 : 2;
  }
}
"@
  $script = "Add-Type -TypeDefinition @'`n$code`n'@; exit [Ctl]::Send($TargetPid)"
  $enc = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($script))
  $ps = (Get-Command pwsh -ErrorAction SilentlyContinue)?.Source ?? (Get-Process -Id $PID).Path
  $h = Start-Process $ps -ArgumentList '-NoProfile', '-NonInteractive', '-EncodedCommand', $enc -WindowStyle Hidden -PassThru -Wait
  return $h.ExitCode
}

# Who listens on a port, in words; $null when it is free.
function Get-PortOwner([int]$P) {
  $l = Get-NetTCPConnection -State Listen -LocalPort $P -ErrorAction SilentlyContinue | Select-Object -First 1
  if (-not $l) { return $null }
  $proc = Get-Process -Id $l.OwningProcess -ErrorAction SilentlyContinue
  $who = "$($proc.ProcessName) (PID $($l.OwningProcess))"
  $svc = @(Get-CimInstance Win32_Service -Filter "ProcessId=$($l.OwningProcess)" -ErrorAction SilentlyContinue).Name
  if ($svc) { $who += ", service $($svc -join ', ')" }
  if ($svc -contains 'iphlpsvc') {
    $who += ": a port forwarding rule (netsh interface portproxy show all), for example to WSL; remove it with " +
            "netsh interface portproxy delete v4tov4 listenport=$P listenaddress=$($l.LocalAddress) (as administrator)"
  }
  return "$($l.LocalAddress):$P is held by $who"
}

function Initialize-ServeDir {
  # The folder the server reads: the NVFP4 checkpoint with tokenizer-compat/'s tokenizer.json and chat template over
  # the originals. Hard links: no extra space (symbolic links would need Developer Mode).
  $src = Join-Path $Models 'Qwen4-35B-A3B-NVFP4'
  $dst = Join-Path $Models 'serve'
  if (-not (Test-Path (Join-Path $src 'config.json'))) { throw "no $src\config.json: run scripts\download-models.ps1 first" }
  $index = Get-Content (Join-Path $src 'model.safetensors.index.json') -Raw | ConvertFrom-Json
  $need = @($index.weight_map.PSObject.Properties.Value | Sort-Object -Unique)
  $missing = @($need | Where-Object { -not (Test-Path (Join-Path $src $_)) })
  if ($missing.Count) { throw "the checkpoint is incomplete, missing: $($missing -join ', '): re-run scripts\download-models.ps1" }
  New-Item -ItemType Directory -Force $dst | Out-Null
  $files = @(Get-ChildItem $src -File | Where-Object { $_.Extension -in '.safetensors', '.json' }) +
           @(Get-ChildItem (Join-Path $src 'tokenizer-compat') -File)
  foreach ($f in $files) {
    $link = Join-Path $dst $f.Name
    if (Test-Path $link) { Remove-Item $link -Force }
    New-Item -ItemType HardLink -Path $link -Target $f.FullName | Out-Null
  }
}

switch ($Action) {
  'status' {
    $s = Get-Server
    if (-not $s) { 'not running'; break }
    $up = (Get-Date) - $s.process.StartTime
    $at = $s.state.host ?? '127.0.0.1'
    $ready = try { $null = Invoke-RestMethod "http://${at}:$($s.state.port)/v1/models" -TimeoutSec 3; 'serving' } catch { 'starting or busy' }
    "{0}: PID {1}, mode {2}{3}, http://{4}:{5}/v1, up {6:%d}d {6:hh}h {6:mm}m (log: {7})" -f $ready, $s.state.pid,
      $s.state.mode, $(if ($s.state.vision) { ' + vision' } else { '' }), $at, $s.state.port, $up, $Log
    # the engine's own admission line: streams, their window and memory
    $m = Select-String -Path $Log -Pattern '(\d+) streams? at once, ([\d.]+) GiB each at a (\d+)-token window, of ([\d.]+) GiB left' | Select-Object -Last 1
    if ($m) {
      $g = $m.Matches[0].Groups
      [string]::Format([cultureinfo]::InvariantCulture, 'streams: {0} x {1:N0} tokens, {2} GiB each ({3:N1} GiB of the {4} GiB the GPU had left after the model)',
        $g[1].Value, [int]$g[3].Value, $g[2].Value, ([int]$g[1].Value * [double]::Parse($g[2].Value, [cultureinfo]::InvariantCulture)), $g[4].Value)
    }
  }
  'stop' {
    $s = Get-Server
    if (-not $s) { 'not running'; break }
    $null = Send-CtrlBreak $s.state.pid
    if (-not $s.process.WaitForExit(30000)) {
      Write-Warning 'no clean exit within 30 s; terminating'
      Stop-Process -Id $s.state.pid -Force
      $s.process.WaitForExit()
    }
    Remove-Item $State -ErrorAction SilentlyContinue
    'stopped'
  }
  'start' {
    if ($Vision -and $NoVision) { throw '-Vision and -NoVision exclude each other' }
    if ($s = Get-Server) { throw "already running (PID $($s.state.pid), port $($s.state.port)): .\serve.ps1 stop first" }
    if (-not (Test-Path $Bin)) { throw "no ${Bin}: run scripts\build.ps1 first" }
    if ($owner = Get-PortOwner $Port) { throw "port $Port is in use: $owner. Pick another with -Port or PORT." }
    # Images are on by default once cuBLAS is there; -NoVision turns them off, -Vision insists on them.
    $haveCublas = Test-Path (Join-Path $CudaLibs 'cublasLt64_13.dll')
    if ($Vision -and -not $haveCublas) { throw "-Vision needs cuBLAS: run scripts\get-cuda-libs.ps1 first" }
    if (-not $NoVision -and -not $haveCublas) {
      Write-Warning 'starting without image input: run scripts\get-cuda-libs.ps1 once for the cuBLAS it needs (-NoVision skips this note)'
    }
    $Vision = [switch](-not $NoVision -and $haveCublas)
    if (-not (Test-Path (Join-Path $Models 'serve\config.json'))) { Initialize-ServeDir }
    # The engine admits against the GPU's own (WDDM) memory pool; Windows' RAM figure excludes what the GPU was given.
    $smi = & nvidia-smi -i 0 --query-gpu=memory.total,memory.used --format=csv,noheader,nounits 2>$null | Select-Object -First 1
    if ($smi -match '^\d+,\s*\d+') { $t, $u = $smi -split ',\s*'; "GPU memory: {0:N1} GiB free of {1:N1} GiB" -f (([int]$t - [int]$u) / 1024), ([int]$t / 1024) }

    $serveArgs = @('serve', (Join-Path $Models 'serve'), '--port', $Port, '--context', $Context, '--prompt-cache-gib', '0')
    switch ($Mode) {
      'dflash2' { $serveArgs += @('--drafter', (Join-Path $Models 'Qwen4-35B-A3B-Dflash2')) }
      'plain' { $serveArgs += '--no-drafts' }
    }
    if ($Vision) { $serveArgs += '--vision' }
    if ($Parallel -gt 0) { $serveArgs += @('--parallel', $Parallel) }
    $serveArgs += $Extra
    # Where to reach it: the address after --host (a wildcard means every interface, this machine's included).
    $at = '127.0.0.1'
    for ($i = 0; $i -lt $Extra.Count; $i++) {
      if ($Extra[$i] -eq '--host' -and $i + 1 -lt $Extra.Count) { $at = $Extra[$i + 1] }
      elseif ($Extra[$i] -like '--host=*') { $at = $Extra[$i].Substring(7) }
    }
    if ($at -in '0.0.0.0', '::', '[::]') { $at = '127.0.0.1' }
    $quoted = ($serveArgs | ForEach-Object { if ("$_" -match '\s') { '"' + $_ + '"' } else { "$_" } }) -join ' '
    # cmd /c gives the server its own console (for Ctrl+Break) and sends its output to serve.log.
    $cmdLine = "/c `"title TensorFold Qwen4-35B-A3B :$Port & `"$Bin`" $quoted > `"$Log`" 2>&1`""
    # JPEG input needs libjpeg-turbo 3.1.4.1's turbojpeg.dll (the server checks the release): TENSORFOLD_LIBTURBOJPEG,
    # lib\ beside bin\ (the server looks there itself), or the official installer's folder.
    $jpeg = @($env:TENSORFOLD_LIBTURBOJPEG, (Join-Path $Here 'lib\turbojpeg.dll')) +
            @(Get-ChildItem 'C:\libjpeg-turbo*\bin\turbojpeg.dll' -ErrorAction SilentlyContinue | ForEach-Object FullName) |
            Where-Object { $_ -and (Test-Path $_) } | Select-Object -First 1
    $oldPath, $oldJpeg = $env:PATH, $env:TENSORFOLD_LIBTURBOJPEG
    try {
      if ($Vision) {   # inherited by the server only
        $env:PATH = "$CudaLibs;$env:PATH"   # cuBLASLt, for the image tower
        if ($jpeg) { $env:TENSORFOLD_LIBTURBOJPEG = $jpeg }
      }
      $wrapper = Start-Process cmd.exe -ArgumentList $cmdLine -WindowStyle Minimized -PassThru
    } finally { $env:PATH, $env:TENSORFOLD_LIBTURBOJPEG = $oldPath, $oldJpeg }
    $server = $null
    for ($i = 0; $i -lt 50 -and -not $server; $i++) {
      Start-Sleep -Milliseconds 200
      $server = Get-CimInstance Win32_Process -Filter "ParentProcessId=$($wrapper.Id) and Name='tensorfold-native.exe'"
    }
    if (-not $server) { Get-Content $Log -Tail 15 -ErrorAction SilentlyContinue; throw 'the server did not start' }
    @{ pid = $server.ProcessId; host = $at; port = $Port; mode = $Mode; vision = [bool]$Vision } | ConvertTo-Json | Set-Content $State
    for ($i = 0; $i -lt 300; $i++) {
      try {
        $null = Invoke-RestMethod "http://${at}:$Port/v1/models" -TimeoutSec 2
        "serving ($Mode$(if ($Vision) { ' + vision' })) on http://${at}:$Port/v1  (log: $Log)"
        if ($Vision) {
          $refused = Select-String -Path $Log -Pattern 'JPEG images are refused|JPEG images need' -Quiet
          "images: PNG yes; JPEG {0}; WebP no (not on Windows)" -f $(if ($refused) { 'no (needs libjpeg-turbo 3.1.4.1, see README)' } else { 'yes' })
        }
        exit 0
      } catch {}
      if (-not (Get-Server)) { 'the server exited:'; Get-Content $Log -Tail 15; exit 1 }
      Start-Sleep -Seconds 1
    }
    "the server did not answer within 300 s; see $Log"
    exit 1
  }
}
