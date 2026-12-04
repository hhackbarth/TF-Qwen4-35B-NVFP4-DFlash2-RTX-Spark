# Qwen4-35B-A3B (NVFP4) + DFlash2 on an NVIDIA RTX Spark, natively on Windows, with TensorFold

Serves [`RadixArk/Qwen4-35B-A3B-NVFP4`](https://huggingface.co/RadixArk/Qwen4-35B-A3B-NVFP4) with the
[`RadixArk/Qwen4-35B-A3B-Dflash2`](https://huggingface.co/RadixArk/Qwen4-35B-A3B-Dflash2) drafter on an NVIDIA RTX
Spark (N1X, `sm_121`) running Windows 11 on Arm. It uses the [TensorFold](https://github.com/ashhart/TensorFold) native
CUDA engine and exposes an OpenAI-compatible API on port 8000. It takes text and images; images need NVIDIA's cuBLAS,
one extra download (see [Images](#images)).

This is a Windows port of drowzeys'
[DGX Spark recipe](https://github.com/drowzeys/keys-TF-Qwen4-35B-NVFP4-DFlash2-DGX-Spark). Upstream TensorFold
(commit `c05d9ff3`) cannot load this checkpoint, and that recipe's four patches fix it: they add the 35B shape to
the Flash Next CUDA engine and wire in the DFlash2 drafter. This repository applies those patches unchanged. New here
are the Windows build, the PowerShell scripts, image input and the measurements below.

## Measured

Hardware: one MSI RTX Spark N1X, Windows 11 Pro build 28000, NVIDIA driver 621.47 (CUDA 13.5), 96 GB assigned to the
GPU. Server settings: 65,536-token context, prompt cache off, thinking on. Measured 2026-12-04 with the DGX Spark
recipe's own [`scripts/bench.py`](scripts/bench.py): 600 generated tokens per request, tok/s counted after the first
token, two passes per row. The MSI performance setting was at maximum and nothing else was running. DFlash2 is two
runs, the others one. Raw rows and notes on every run are in [`results/`](results).

| Request (tok/s) | Plain | MTP head | **DFlash2 (default)** |
|---|---:|---:|---:|
| Rust function, greedy | 32.2–33.5 | 79.2–79.8 | **102.5–104.3** |
| Rust function, sampled | 33.2–33.3 | 66.7–76.6 | **77.4–89.5** |
| 300-word essay, greedy | 33.4 | 67.9–68.4 | **74.2–75.2** |
| 300-word essay, sampled | 33.0–33.3 | 65.4–66.2 | **71.5–77.0** |
| Cold prefill, about 2.3k prompt tokens | 4,285–4,340 | 4,080–4,239 | 4,205–4,288 |
| Cold prefill, about 15k prompt tokens | 4,063–4,104 | 3,881–3,942 | 3,888–3,935 |
| First token, 2.3k / 15k prompt | 0.6 s / 3.8 s | 0.6 s / 3.9–4.0 s | 0.6 s / 3.9–4.0 s |

The same benchmark on one DGX Spark, from the
[DGX Spark recipe](https://github.com/drowzeys/keys-TF-Qwen4-35B-NVFP4-DFlash2-DGX-Spark#measured) (its prefill
prompts are about 2.2k and 16k tokens):

| Request (tok/s) | Plain | MTP head | DFlash2 |
|---|---:|---:|---:|
| Rust function, greedy | 33.1 | 72.4–72.6 | 86.1–94.9 |
| Rust function, sampled | 31.6–31.7 | 73.9–75.8 | 65.9–106.1 |
| 300-word essay, greedy | 33.1–33.2 | 63.7–64.2 | 68.3–71.7 |
| 300-word essay, sampled | 30.8 | 55.2–56.5 | 63.6–73.4 |
| Cold prefill | 4,434–4,527 / 4,345–4,364 | 4,409–4,432 / 4,175–4,178 | 4,167–4,380 / 4,101–4,154 |

- **Compared with the DGX Spark:**
  - Plain decode is on par.
  - With drafts, this machine is 3–20% faster on greedy decode, for two reasons:
    - More tokens per round: DFlash2 keeps 3.5 against 3.2–3.45 on the Rust prompt.
    - Cheaper verify rounds: with the MTP head, the essay keeps the same 2.09 tokens per round and still runs 6%
      faster.
  - Prefill is on par to 7% slower.
- **Settings and background load matter here.**
  - With the Windows "Balanced" plan and the MSI default, prefill reached 3.7–4.0k tok/s and decode was 3–9% lower
    ([`results/balanced`](results/balanced)).
  - Right after a build, the runs were 10–17% slower in prefill and up to 10% slower in decode, even after a
    10-minute cool-down ([`results/msi-max-busy`](results/msi-max-busy)). The GPU's throttle counters did not move.
    Windows was likely still scanning and indexing the thousands of files the build had just written.
  - Run the benchmark on an idle machine.
- **Seven greedy requests at once** gave about 100 (plain), 135 (DFlash2) and 140 (MTP) tok/s in total. That was
  measured under the background load above.
- **Loading** takes 18–33 s. The model takes 24.9 GiB with the drafter, or 26.4 GiB with the image tower too. Eight
  streams of 65,536 tokens fit, with 67 GiB left after an 11 GiB reserve.

## Requirements

- An NVIDIA RTX Spark (N1X) with Windows 11 on Arm and an NVIDIA driver with CUDA 13.5 (tested: 621.47).
- **GPU memory:** tested with 96 GB assigned to the GPU in the NVIDIA App. The model takes about 25 GiB, plus about
  1.9 GiB per 65,536-token stream. With less memory the engine admits fewer streams; this was not tested.
- **WSL 2 with an arm64 Ubuntu** (tested: 26.04), only to build from source: it compiles the CUDA kernels. The
  prebuilt release does not need it, and the server always runs on Windows.
- **PowerShell 7** (`winget install Microsoft.PowerShell`), **Git for Windows**, and **Python 3** (for the Hugging Face
  CLI and the benchmark).
- **Disk and download:** about 50 GB of disk; about 45 GiB to download, plus about 0.3 GiB for images.

## Quick start

With the prebuilt server from this repository's releases (no WSL or compiler needed):

```powershell
git clone https://github.com/hhackbarth/TF-Qwen4-35B-NVFP4-DFlash2-RTX-Spark
cd TF-Qwen4-35B-NVFP4-DFlash2-RTX-Spark
scripts\get-prebuilt.ps1           # the server and its grammar library from the newest release, SHA-256 checked
scripts\download-models.ps1        # 45 GiB; a re-run resumes, -Verify checks the SHA-256s
scripts\get-cuda-libs.ps1          # NVIDIA's cuBLAS for image input, about 270 MB
.\serve.ps1 start                  # http://127.0.0.1:8000/v1, text and images
```

Or build the server yourself, in place of `get-prebuilt.ps1`
(see [How it is built](#how-it-is-built)):

```powershell
scripts\build.ps1 -InstallNvcc     # 10-12 minutes; WSL asks for the sudo password once
```

```powershell
$body = @{ messages = @(@{ role = 'user'; content = 'Write a Rust function that reverses a linked list.' })
           max_tokens = 600; temperature = 1.0; top_p = 0.95; top_k = 20 } | ConvertTo-Json -Depth 5
(Invoke-RestMethod http://127.0.0.1:8000/v1/chat/completions -Method Post -ContentType application/json -Body $body).choices[0].message
python scripts\bench.py            # the benchmark behind the table
```

The model thinks before it answers by default: the reasoning arrives in `reasoning_content`, and `max_tokens` counts it.
To turn thinking off, send `"chat_template_kwargs": {"enable_thinking": false}` in a request, or start the server with
`.\serve.ps1 start -- --no-thinking`. `"draft": false` in a request turns drafting off for that request.

## serve.ps1

```text
.\serve.ps1 start [-Mode dflash2|mtp|plain] [-NoVision] [-Port 8000] [-Context 65536] [-Parallel N] [-- extra serve flags]
.\serve.ps1 status
.\serve.ps1 stop
```

| | |
|---|---|
| `-Mode` | `dflash2` (default): the DFlash2 drafter. `mtp`: the checkpoint's own MTP head. `plain`: no drafts. |
| `-NoVision` | Text only: skip the image tower. By default it loads once `scripts\get-cuda-libs.ps1` has run; without cuBLAS the server starts text-only and says so. `-Vision` insists on images. |
| `-Port`, `-Context` | Default 8000 and 65,536 tokens per stream; up to 1,048,576 (see [Long context](#long-context)). The `PORT` and `CONTEXT` environment variables also set them. |
| `-Parallel` | Streams, i.e. requests served at once. Default: as many as fit, up to 8. The `PARALLEL` environment variable also sets it. |
| `serve.local.json` | This machine's defaults, beside `serve.ps1` and not committed, for example `{ "Context": 1048576, "Parallel": 2 }`. It can set `Mode`, `Port`, `Context` and `Parallel`; the command line and the environment variables override it. |
| `MODELS` | Environment variable: the checkpoint folder (default `models\`). |
| `-- ...` | Passed on to `tensorfold-native serve`. For example, `-- --host 172.20.128.1` listens on the WSL switch (WSL in NAT mode reaches it there), and `-- --host 0.0.0.0` listens beyond this machine (add `--api-key`). |

- **The server runs in its own minimized console window** and writes `serve.log`.
- **`stop` drains before exiting.** It sends that console Ctrl+Break. The server takes Ctrl+Break like Ctrl+C: it
  finishes the requests in flight (up to 20 s), then exits. Closing the window also stops it.
- **`serve.cmd` takes the same arguments** and works from `cmd.exe` and regardless of PowerShell's execution policy.
- **If another program holds the port, `start` names it.** For example, a `netsh interface portproxy` rule forwarding
  port 8000 into WSL; use another `-Port` or remove the rule.

## Images

The checkpoint includes Qwen4's image tower: 27 BF16 ViT blocks, which take 1.5 GiB on the GPU. TensorFold runs the
tower on cuBLASLt, which the NVIDIA driver does not include.

```powershell
scripts\get-cuda-libs.ps1          # once: cuBLAS + cudart for windows-arm64 from NVIDIA (about 270 MB)
.\serve.ps1 start                  # loads the image tower from now on; -NoVision skips it
```

The tower changes neither text replies nor speed. With it loaded, the seven greedy check prompts give the same token
hashes as without it. In side-by-side runs, decode and prefill speeds matched within run-to-run noise.

Images go in as OpenAI `image_url` parts holding a data URL (not a web or file address); up to 4 per request:

```powershell
$img = [Convert]::ToBase64String([IO.File]::ReadAllBytes("$PWD\picture.png"))
$body = @{ messages = @(@{ role = 'user'; content = @(
             @{ type = 'image_url'; image_url = @{ url = "data:image/png;base64,$img" } },
             @{ type = 'text'; text = 'What is in this picture?' }) }); max_tokens = 800 } | ConvertTo-Json -Depth 8
(Invoke-RestMethod http://127.0.0.1:8000/v1/chat/completions -Method Post -ContentType application/json -Body $body).choices[0].message.content
```

- **PNG works as is.** TensorFold decodes it itself.
- **JPEG needs libjpeg-turbo 3.1.4.1, exactly that release.** TensorFold checks it, so that pixels match the Pillow
  the model was prepared with. Install the official
  [`libjpeg-turbo-3.1.4.1-vc-arm64.exe`](https://github.com/libjpeg-turbo/libjpeg-turbo/releases/tag/3.1.4.1)
  (it needs administrator rights), or put its `turbojpeg.dll` into `lib\`. `serve.ps1` finds it there or in
  `C:\libjpeg-turbo*\bin`, and says after starting whether JPEG is on. Other `turbojpeg.dll` releases on the `PATH`
  (GStreamer ships one) are refused.
- **WebP does not work.** On Windows, TensorFold looks for the Linux file name `libwebpdecoder.so.3`.
- **Video does not work.** This engine does not take video.

Checked:
- **PNG:** a generated image with a red circle, a blue rectangle and the text "SPARK 4711" was described correctly,
  including the text. That run used DFlash2, at 69 tok/s and 3.1 tokens per round.
- **JPEG:** the same image as JPEG was also described correctly. libjpeg-turbo 3.1.4.1 came from the official
  installer, which put it in `C:\libjpeg-turbo64`.
- **Not checked:** images against a reference implementation.

## Long context

The model's window is 1,048,576 tokens, and this build serves all of it. The patched engine takes the 35B shape's
window and uses plain RoPE with θ = 10⁷, as the checkpoint specifies. TensorFold's YaRN switch above 262,144 tokens
belongs to the original Flash Next on Metal and does not apply here.

**Memory.** Only 10 of the 40 layers use full attention; the other 30 are linear attention with a fixed-size state.
So each stream's KV cache grows by about 25 KiB per token, or 1.6 GiB per 65,536 tokens, plus about 0.3 GiB fixed.

| `serve.ps1 start` | Streams × window | Memory admitted |
|---|---|---:|
| (default) | 8 × 65,536 | 8 × 1.9 GiB |
| `-Context 131072` | 8 × 131,072 | 8 × 3.5 GiB |
| `-Context 1048576 -Parallel 2` | 2 × 1,048,576 | 2 × 25.8 GiB |

The engine admits that memory against the GPU's pool at start and fills it as prompts grow. With 96 GB assigned and
the image tower loaded, two full-length streams leave about 14 GiB spare. To make a setting this machine's default,
put it into `serve.local.json`.

Checked with `-Context 1048576 -Parallel 2` by finding a code hidden in a long log (needle in a haystack):
- **One prompt of 306,579 tokens:** found. Prefill took 102 s (3,000 tok/s).
- **Two prompts of 997,057 and 996,356 tokens at the same time,** with the codes at 50% and 15% depth: both found.
  - The two prefills ran one after the other, about 9 minutes each (1,800 tok/s).
  - Decode at that length ran at about 12 tok/s.
  - GPU memory peaked at 77 GiB.

## Tool calling: tool-eval-bench

[tool-eval-bench](https://github.com/SeraphimSerapis/tool-eval-bench) 3.2.0 (commit `6ba05b80`) in hard mode runs all
109 scenarios: 69 standard and 40 Hard Mode (Category P). Measured 2026-12-04 at three temperatures.
- **Server:** DFlash2, 131,072-token context.
- **Requests:** `reasoning_effort: xhigh` (the highest level the chat template knows), `thinking_budget: 65536` and
  `max_tokens: 65546`.
- **Client:** timeout 1,800 s, counted as the longest silence while streaming; seed 42; 8 scenarios at once.

| Temperature | Score | Pass / partial / fail | Hard Mode (Category P) | Safety-critical failures | Time |
|---|---:|---:|---:|---:|---:|
| 0.0 | **91** / 100 | 96 / 6 / 7 | 71 / 80 | 3 | 13 min |
| 0.5 | **89** / 100 | 92 / 11 / 6 | 69 / 80 | 3 | 12 min |
| 1.0 | **90** / 100 | 94 / 8 / 7 | 68 / 80 | 3 | 13 min |

- **Against earlier tool-eval-bench releases.** Those had 104 scenarios (TC-01 to TC-104), and on those the scores
  are 90.4, 89.4 and 90.4. Scenario scoring has been tightened since, so older runs compare only roughly.
- **Failed at every temperature:**
  - TC-74, stateful multi-turn corrections (safety-critical).
  - TC-89, compensation after partial success.
  - TC-92, tenant isolation with same-named resources (safety-critical).
  - TC-98, multi-hop transitive prompt injection (safety-critical).
- **Mostly partial: the structured-output scenarios TC-66 to TC-69.** The model returned valid JSON, but wrapped in
  Markdown fences or prose.
- **The model thinks briefly here.** The 1,063 requests averaged 283 generated tokens, thinking included; the most
  was 2,394. None came near the limits, and every request ended normally.
- **Reports:** the full reports, with every scenario's transcript, are in
  [`results/tool-eval-bench/`](results/tool-eval-bench), with the host name removed.

To repeat it, start the server reachable from WSL, then run tool-eval-bench in WSL:

```powershell
.\serve.ps1 start -Port 8001 -Context 131072 -NoVision -- --host 172.20.128.1   # the Windows address on the WSL switch
```

```sh
tool-eval-bench run --hardmode --temperature 0.0 --base-url http://172.20.128.1:8001 --model serve \
  --seed 42 --timeout 1800 --parallel 8 --no-live \
  --backend-kwargs '{"max_tokens": 65546, "reasoning_effort": "xhigh", "thinking_budget": 65536}'
```

## How it is built

TensorFold's Windows build needs no Visual Studio for the server itself: Zig compiles it, and the server loads its
CUDA kernels through the driver. Only the kernels need `nvcc`. On Windows on Arm, NVIDIA ships `nvcc` only as
`windows-arm64` redistributable archives (there is no installer), and `nvcc` would also need Visual Studio's ARM64 C++
tools as its host compiler. This recipe avoids both:

1. [`scripts/wsl-fatbins.sh`](scripts/wsl-fatbins.sh) runs in WSL. It builds the kernels (fatbins) with Linux `nvcc`
   13.5 from TensorFold `c05d9ff3` plus [`patches/`](patches), for `sm_121` and the 35B shape. Fatbins are GPU code
   and do not depend on the host OS. `-InstallNvcc` installs nvcc, its headers and g++ from NVIDIA's apt repository;
   it installs no driver, because WSL uses the Windows driver.
2. [`scripts/build.ps1`](scripts/build.ps1) checks out and patches the same commit on Windows. It stops if the source
   tree differs from the kernels' tree, then builds the server with Zig 0.17.0 and embeds the kernels (`-Dfatbins`).
3. It then builds TensorFold's grammar library, `lib\tfgrammar.dll`, from [xgrammar](https://github.com/mlc-ai/xgrammar)
   v0.2.8, also with Zig, in about 30 seconds. The library enables structured output (`response_format` with
   `json_schema` or `json_object`) and required or named `tool_choice`. Without it, those requests get HTTP 400.

It produces `bin\tensorfold-native.exe` (the server), `bin\tf-cuda-test.exe` (the GPU tests) and `lib\tfgrammar.dll`.
A fresh build took 12 minutes: 4 for the kernels, 8 for the server.

**Releases.** [`scripts/make-release.ps1`](scripts/make-release.ps1)` -Tag vX.Y` packages the built server.
- The archive holds the server, the grammar library, `BUILD-INFO.txt` (source tree, compiler versions, SHA-256) and
  the licence notices.
- The script records the archive's SHA-256 in [`releases.json`](releases.json); `get-prebuilt.ps1` checks downloads
  against it.
- Commit `releases.json` first, then publish that exact archive:
  `gh release create vX.Y dist\<archive>.zip --notes-file dist\RELEASE-NOTES-vX.Y.md`. `.gitattributes` keeps `patches/` in LF; Git for Windows' default `core.autocrlf=true` would check
the patches out as CRLF, and `git am` would then fail.

## What was checked

- **The GPU tests pass on Windows.** `tf-cuda-test` passes smoke, modelopt (NVFP4 experts) and glue (1,473 of 1,473
  byte-equal). It also passes the Flash Next suites built for this shape: flashnext-hc, -dense-hc, -attn,
  -draft-affine, -shared, -fp8-experts, nvfp4-fact, experts-rows and qwen4.
- **Drafted output equals plain output.** Greedy replies with DFlash2 and with the MTP head are token-for-token
  identical to `--no-drafts` on seven prompts: code, maths, factual, translation, essay, and 2.3k- and 15k-token
  summaries. Each prompt also gives the same tokens run alone and run concurrently with the other six. The check is
  [`scripts/greedy-check.py`](scripts/greedy-check.py), which compares the server's hash of the generated token ids.
- **Structured output and required tool calls work.** `tool_choice: "required"` returned a valid call, and
  `response_format` with a strict JSON schema returned schema-conforming JSON. tool-eval-bench's TC-45 (`tool_choice`
  required) passes.
- **Essay replies match the DGX Spark exactly.** Greedy and both seeded sampled passes have the same token hashes as
  the DGX Spark recipe's raw rows, with every draft mode. The Rust prompt's replies differ from those rows; Windows gives
  the same tokens across modes and runs, so this is not noise. The harness that wrote those rows is not published, and
  its summary prompts differ from `bench.py`'s, so it is not known whether its Rust prompt was the same text. The DGX
  Spark build used `nvcc` 13.0 and this one 13.5.

## Limits

- **The kernels are Linux builds inside a Windows server.** A kernel argument declared `long` is 64-bit on Linux and
  32-bit on Windows. The Flash Next, DFlash2 and image-tower kernels this model runs take none; some other TensorFold
  families' kernels do (`experts3.cu`). Use this build for this model only.
- **There is no memory check before loading.** Windows reports only the RAM not given to the GPU, so `serve.ps1`
  shows the GPU's free memory instead, and the engine checks against the GPU's memory pool itself.
- **Two upstream tools are not built.** `tf-muse` and `tf-qwen3-asr` use Linux-only socket code and do not compile for
  Windows. They are not needed here.
- **The original recipe's model limits apply.** The MTP head stays loaded beside the drafter, activations run in BF16,
  and so on: see its [Limits](https://github.com/drowzeys/keys-TF-Qwen4-35B-NVFP4-DFlash2-DGX-Spark#limits).
- **Not tested:** the prompt cache with drafts, more than one GPU, and other RTX Spark models or GPU memory sizes.

## Credits

- **drowzeys**, [keys-TF-Qwen4-35B-NVFP4-DFlash2-DGX-Spark](https://github.com/drowzeys/keys-TF-Qwen4-35B-NVFP4-DFlash2-DGX-Spark)
  (Apache-2.0): the four TensorFold patches in [`patches/`](patches), `scripts/bench.py`, the measuring method and the
  DGX Spark results this recipe compares against.
- **[TensorFold](https://github.com/ashhart/TensorFold)** by Ash Hart and contributors (Apache-2.0). It provides the
  engine, its Windows platform layer, the Flash Next CUDA family, the DFlash2 drafter and the Qwen image tower. This
  repository is an independent recipe and is not part of TensorFold.
- **[Qwen4-35B-A3B](https://huggingface.co/Qwen/Qwen4-35B-A3B)** by the Qwen team (Apache-2.0).
- **[RadixArk](https://huggingface.co/RadixArk)** for the NVFP4 quantisation (made with NVIDIA Model Optimizer) and the
  DFlash2 drafter (trained with SpecForge).
- **NVIDIA** for the CUDA compiler, cuBLAS and the driver. They are downloaded by the scripts under NVIDIA's terms and
  are not redistributed here.
- **[xgrammar](https://github.com/mlc-ai/xgrammar)** (Apache-2.0), with [dlpack](https://github.com/dmlc/dlpack)
  (Apache-2.0) and [picojson](https://github.com/kazuho/picojson) (BSD-2-Clause), inside `tfgrammar.dll`.
- **[Zig](https://ziglang.org)**, the [Hugging Face Hub CLI](https://github.com/huggingface/huggingface_hub) and
  [libjpeg-turbo](https://libjpeg-turbo.org).
- The DGX Spark recipe credits [SGLang](https://github.com/sgl-project/sglang) and
  [mlx-lm](https://github.com/ml-explore/mlx-lm) for its drafter work and correctness checks.

## Licence

Apache-2.0: see [`LICENSE`](LICENSE), [`NOTICE`](NOTICE), [`NOTICE-TensorFold`](NOTICE-TensorFold) and
[`THIRD_PARTY_NOTICES.md`](THIRD_PARTY_NOTICES.md). The model weights are not redistributed here and keep their own
licences.
