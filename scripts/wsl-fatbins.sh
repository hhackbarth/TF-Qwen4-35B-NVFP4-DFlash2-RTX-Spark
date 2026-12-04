#!/usr/bin/env bash
# WSL half of the Windows build (scripts/build.ps1 runs it): the CUDA kernel fatbins for sm_121 and the
# Qwen4-35B-A3B shape, built with Linux nvcc. Fatbins are GPU code and do not depend on the host OS, so the Windows
# server embeds them (-Dfatbins) and needs neither MSVC nor a Windows CUDA toolkit. They land in build/fatbin-a3b
# with a MANIFEST.txt naming the source tree, which the Windows half checks against its own checkout.
# Usage (in WSL): scripts/wsl-fatbins.sh [--install-nvcc]
#   --install-nvcc  add NVIDIA's CUDA apt repo and install nvcc, its headers and g++ (sudo). No driver packages:
#                   WSL uses the Windows driver's libcuda.
# Environment: WORK (default ~/tf-a3b-build), JOBS (default 8; nvcc jobs need RAM), CUDA_VER (default 13-5), NVCC.
set -euo pipefail
HERE="$(cd "$(dirname "$0")/.." && pwd)"
WORK="${WORK:-$HOME/tf-a3b-build}"
BASE=c05d9ff3
CUDA_VER="${CUDA_VER:-13-5}"
NVCC="${NVCC:-/usr/local/cuda-${CUDA_VER/-/.}/bin/nvcc}"
JOBS="${JOBS:-8}"
OUT="$HERE/build/fatbin-a3b"
ZIGV=0.17.0
ZIGSHA=9e8d11661d4ae3bd57702a3832781e23ad151dde5798e16a5ccd503f65234ff8

if [ "${1:-}" = --install-nvcc ]; then
  . /etc/os-release
  R="https://developer.download.nvidia.com/compute/cuda/repos/ubuntu${VERSION_ID/./}/sbsa"
  if ! dpkg -s cuda-keyring > /dev/null 2>&1; then
    t="$(mktemp -d)"
    curl -fsSL -o "$t/cuda-keyring.deb" "$R/cuda-keyring_1.1-1_all.deb"
    sudo dpkg -i "$t/cuda-keyring.deb"
    rm -rf "$t"
  fi
  sudo apt-get update -qq
  sudo DEBIAN_FRONTEND=noninteractive apt-get install -y -qq --no-install-recommends \
    "cuda-nvcc-$CUDA_VER" "cuda-cudart-dev-$CUDA_VER" "cuda-driver-dev-$CUDA_VER" "cuda-cccl-$CUDA_VER" g++
fi
[ -x "$NVCC" ] || { echo "no nvcc at $NVCC: run with --install-nvcc (or set NVCC=...)"; exit 1; }
command -v g++ > /dev/null || { echo "nvcc needs g++ as its host compiler: run with --install-nvcc"; exit 1; }

mkdir -p "$WORK"
cd "$WORK"
if [ ! -x "zig-aarch64-linux-$ZIGV/zig" ]; then
  curl -fsSLO "https://ziglang.org/download/$ZIGV/zig-aarch64-linux-$ZIGV.tar.xz"
  echo "$ZIGSHA  zig-aarch64-linux-$ZIGV.tar.xz" | sha256sum -c -
  tar -xJf "zig-aarch64-linux-$ZIGV.tar.xz"
  rm "zig-aarch64-linux-$ZIGV.tar.xz"
fi
ZIG="$WORK/zig-aarch64-linux-$ZIGV/zig"

# The patches as LF, whatever line endings the Windows checkout gave them.
rm -rf patches
mkdir patches
for p in "$HERE"/patches/*.patch; do sed 's/\r$//' "$p" > "patches/$(basename "$p")"; done
[ -d TensorFold/.git ] || git clone -q https://github.com/ashhart/TensorFold.git TensorFold
cd TensorFold
git am --abort > /dev/null 2>&1 || true
git checkout -q --detach "$BASE"
git -c user.name=recipe -c user.email=recipe@localhost am -q "$WORK"/patches/*.patch
TREE="$(git rev-parse 'HEAD^{tree}')"
echo "source tree $TREE; $("$NVCC" --version | tail -1); -j$JOBS"

start=$(date +%s)
# fatbins: the server's kernels; kernel-contract-fatbins: the extra images tf-cuda-test embeds
"$ZIG" build fatbins kernel-contract-fatbins -Dnvcc="$NVCC" -Dsm=121 -Dflashnext-shape=a3b -j"$JOBS" --prefix zig-out-a3b
echo "fatbins built in $(($(date +%s) - start)) s"

rm -rf "$OUT"
mkdir -p "$OUT"
cp zig-out-a3b/fatbin/*.fatbin "$OUT/"
{
  echo "tree $TREE"
  echo "nvcc $("$NVCC" --version | tail -1)"
  echo "options -Dsm=121 -Dflashnext-shape=a3b"
  (cd zig-out-a3b/fatbin && sha256sum -- *.fatbin)
} > "$OUT/MANIFEST.txt"
echo "$(ls "$OUT"/*.fatbin | wc -l) fatbins ($(du -sh "$OUT" | cut -f1)) in $OUT"
