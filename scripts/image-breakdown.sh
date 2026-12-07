#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/.."
image="${1:-tf-after}"

if ! docker image inspect "$image" >/dev/null 2>&1; then
  echo "Image '$image' is not built. Build it first, then rerun this script." >&2
  exit 1
fi

printf 'Local Docker image size for %s: ' "$image"
docker image inspect --format='{{.Size}} bytes' "$image"

printf '\nDocker layer history for %s (large COPY layers are not split by package):\n' "$image"
docker history --human=false --no-trunc --format='{{.Size}}\t{{.CreatedBy}}' "$image"
history_bytes="$(docker history --human=false --format='{{.Size}}' "$image" | awk '{total += $1} END {printf "%.0f", total}')"
printf '\nDocker history layer-size sum: %s bytes\n' "$history_bytes"

printf '\nPackage and model directory sizes inside %s:\n' "$image"
docker run --rm -i --entrypoint python "$image" - <<'PY'
import glob
import os
import re
import site
import subprocess

def directory_bytes(path):
    if os.path.isfile(path):
        return os.path.getsize(path)
    total = 0
    if os.path.isdir(path):
        for root, dirs, files in os.walk(path, followlinks=False):
            dirs[:] = [name for name in dirs if not os.path.islink(os.path.join(root, name))]
            for name in files:
                filename = os.path.join(root, name)
                if not os.path.islink(filename):
                    total += os.path.getsize(filename)
    return total

def matched_paths(root, exact=(), patterns=()):
    paths = [os.path.join(root, name) for name in exact]
    for pattern in patterns:
        paths.extend(glob.glob(os.path.join(root, pattern)))
    return sorted({path for path in paths if os.path.exists(path)})

def group_bytes(paths):
    return sum(directory_bytes(path) for path in paths)

def gb(size):
    return f"{size / 1_000_000_000:.3f} GB ({size:,} bytes)"

site_packages = next(
    path for path in site.getsitepackages()
    if path.endswith("site-packages") and os.path.isdir(path)
)
groups = {
    "PyTorch + Triton": matched_paths(
        site_packages,
        exact=("torch", "triton"),
        patterns=("torch-*.dist-info", "triton-*.dist-info"),
    ),
    "Transformers/tokenizers ecosystem": matched_paths(
        site_packages,
        exact=("transformers", "tokenizers", "huggingface_hub", "safetensors", "hf_xet"),
        patterns=(
            "transformers-*.dist-info", "tokenizers-*.dist-info",
            "huggingface_hub-*.dist-info", "safetensors-*.dist-info", "hf_xet-*.dist-info",
        ),
    ),
    "NVIDIA/CUDA Python wheels": matched_paths(
        site_packages,
        exact=("nvidia", "cuda", "cuda_bindings", "cuda_pathfinder", "cuda_toolkit"),
        patterns=("nvidia_*.dist-info", "cuda_*.dist-info"),
    ),
}
group_sizes = {name: group_bytes(paths) for name, paths in groups.items()}
venv_size = directory_bytes("/opt/venv")
print(f"  PyTorch + Triton:                 {gb(group_sizes['PyTorch + Triton'])}")
print(f"  Transformers/tokenizers:          {gb(group_sizes['Transformers/tokenizers ecosystem'])}")
print(f"  NVIDIA/CUDA Python wheels:        {gb(group_sizes['NVIDIA/CUDA Python wheels'])}")
print(f"  Remaining Python environment:     {gb(max(0, venv_size - sum(group_sizes.values())))}")
print(f"  Full /opt/venv directory:         {gb(venv_size)}")
print(f"  Model cache (/opt/huggingface):   {gb(directory_bytes('/opt/huggingface'))}")

try:
    output = subprocess.check_output(
        ["dpkg-query", "-W", "-f=${binary:Package}\\t${Installed-Size}\\n"],
        text=True,
        stderr=subprocess.DEVNULL,
    )
    pattern = re.compile(r"^(cuda-|libcudnn|libcublas|libcufft|libcufile|libcusolver|libcusparse|libnpp|libnv|nvidia-)")
    installed_kib = sum(
        int(size_kib)
        for line in output.splitlines()
        if len(parts := line.split("\t")) == 2
        and pattern.search(parts[0])
        and parts[1].isdigit()
        for size_kib in (parts[1],)
    )
    print(f"  CUDA/NVIDIA base Debian packages (dpkg Installed-Size): {gb(installed_kib * 1024)}")
except (FileNotFoundError, subprocess.CalledProcessError):
    print("  CUDA/NVIDIA base Debian packages: unavailable (dpkg-query not found)")
PY
