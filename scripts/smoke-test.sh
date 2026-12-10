#!/usr/bin/env bash
# Quick checks for a built image.
#
#   scripts/smoke-test.sh <image> [--gpu]
#
# Without --gpu the checks run on the CPU, so they work on any machine.
# With --gpu the NVIDIA GPUs are passed in (--gpus all) and PyTorch must see them.
set -Eeuo pipefail

image="${1:?usage: scripts/smoke-test.sh <image> [--gpu]}"
gpu="${2:-}"
name="comfyui-smoke-$$"

cleanup() { docker rm -f "${name}" >/dev/null 2>&1 || true; }
trap cleanup EXIT

step() { printf '\n==> %s\n' "$*"; }

CPU_RUNTIME=(--runtime=runc)

step "image metadata"
docker run --rm "${CPU_RUNTIME[@]}" --entrypoint cat "${image}" /opt/ComfyUI/.image-build.json

step "runs as a non-root user"
uid="$(docker run --rm "${CPU_RUNTIME[@]}" --entrypoint id "${image}" -u)"
[[ "${uid}" != "0" ]] || { echo "image runs as root" >&2; exit 1; }
echo "uid ${uid}"

step "torch is still the pinned build after install"
docker run --rm "${CPU_RUNTIME[@]}" --entrypoint python "${image}" -c \
  "import torch, pathlib; want = dict(l.split('==') for l in pathlib.Path('/opt/venv/torch-constraints.txt').read_text().split()); assert torch.__version__ == want['torch'], (torch.__version__, want); print('torch', torch.__version__)"

# libcuda.so.1 and the other libnvidia-* libraries belong to the NVIDIA driver;
# the NVIDIA Container Toolkit mounts them from the host at run time, so they
# are never part of the image and are not reported here.
step "no missing shared libraries in the PyTorch libraries"
docker run --rm "${CPU_RUNTIME[@]}" --entrypoint bash "${image}" -c \
  'missing=$(for f in /opt/venv/lib/python3*/site-packages/torch/lib/*.so*; do ldd "$f" 2>/dev/null | grep "not found" | grep -v -E "^[[:space:]]*(libcuda\.so|libnvidia-)" | sed "s|^|$(basename "$f"): |"; done | sort -u); if [ -n "$missing" ]; then echo "$missing"; exit 1; fi; echo "all resolved (host driver libraries excluded)"'

step "ComfyUI imports and loads its nodes (--quick-test-for-ci)"
docker run --rm "${CPU_RUNTIME[@]}" "${image}" --cpu --quick-test-for-ci

step "server starts and answers on /system_stats and /"
docker run -d "${CPU_RUNTIME[@]}" --name "${name}" "${image}" --cpu >/dev/null
for _ in $(seq 1 90); do
  if docker exec "${name}" python -c "import urllib.request; urllib.request.urlopen('http://127.0.0.1:8188/system_stats', timeout=3)" 2>/dev/null; then
    break
  fi
  sleep 2
done
docker exec -i "${name}" python - <<'PY'
import json, urllib.request
stats = json.load(urllib.request.urlopen("http://127.0.0.1:8188/system_stats", timeout=5))
print("system_stats:", stats["system"]["comfyui_version"], [d["type"] for d in stats["devices"]])
page = urllib.request.urlopen("http://127.0.0.1:8188/", timeout=5)
assert page.status == 200 and b"<html" in page.read(2048).lower(), "frontend not served"
print("frontend: OK")
PY
docker rm -f "${name}" >/dev/null

if [[ "${gpu}" == "--gpu" ]]; then
  step "GPU: PyTorch sees the GPU and can compute on it"
  docker run --rm --gpus all --entrypoint python "${image}" -c \
    "import torch; assert torch.cuda.is_available(), 'no CUDA device'; d = torch.device('cuda'); x = torch.randn(1024, 1024, device=d); print(torch.cuda.get_device_name(0), float((x @ x).sum()))"

  step "GPU: ComfyUI starts on the GPU"
  docker run -d --name "${name}" --gpus all "${image}" >/dev/null
  for _ in $(seq 1 90); do
    if docker exec "${name}" python -c "import urllib.request; urllib.request.urlopen('http://127.0.0.1:8188/system_stats', timeout=3)" 2>/dev/null; then
      break
    fi
    sleep 2
  done
  docker exec -i "${name}" python - <<'PY'
import json, urllib.request
stats = json.load(urllib.request.urlopen("http://127.0.0.1:8188/system_stats", timeout=5))
devices = [d["type"] for d in stats["devices"]]
print("devices:", [(d["type"], d["name"]) for d in stats["devices"]])
assert "cuda" in devices, devices
PY
fi

printf '\nAll checks passed for %s\n' "${image}"
