#!/usr/bin/env bash
# Container entrypoint for the ComfyUI image.
#
# - Warns about folders that the container user cannot write to.
# - Optionally installs the requirements of mounted custom nodes
#   (COMFYUI_INSTALL_CUSTOM_NODE_REQUIREMENTS=true). torch, torchvision and
#   torchaudio stay pinned through UV_CONSTRAINT / PIP_CONSTRAINT. Uses uv
#   (a ComfyUI-Manager dependency) so it shares the Manager's download cache in
#   ~/.cache/uv; mount /home/comfy/.cache to make restarts fast.
# - Prints the PyTorch build and the GPUs it can see.
# - Starts ComfyUI. Arguments that start with "-" are passed to main.py;
#   anything else is executed as a command instead.
set -Eeuo pipefail

ROOT=/opt/ComfyUI

log() { printf '[comfyui-docker] %s\n' "$*"; }

if [[ "${COMFYUI_UPDATE_ON_START:-false}" == "true" ]]; then
  log "WARNING: COMFYUI_UPDATE_ON_START is not supported. Each image tag is a fixed ComfyUI release; pull a newer tag to update."
fi

for dir in models input output user custom_nodes; do
  mkdir -p "${ROOT}/${dir}" 2>/dev/null || true
  if [[ ! -w "${ROOT}/${dir}" ]]; then
    log "WARNING: ${ROOT}/${dir} is not writable by uid $(id -u). Give the mounted folder to that user, e.g. 'chown -R $(id -u):$(id -g) <host folder>'."
  fi
done

if [[ "${COMFYUI_INSTALL_CUSTOM_NODE_REQUIREMENTS:-false}" == "true" ]]; then
  if [[ -w /opt/venv/lib ]]; then
    if python -c 'import uv' 2>/dev/null; then
      installer=(python -m uv pip install --python /opt/venv/bin/python)
    else
      installer=(python -m pip install)
    fi
    started=${SECONDS}
    while IFS= read -r req; do
      log "Installing custom node requirements: ${req#"${ROOT}/"}"
      "${installer[@]}" -r "${req}" || log "WARNING: failed to install ${req#"${ROOT}/"}"
    done < <(find "${ROOT}/custom_nodes" -mindepth 2 -maxdepth 2 -type f -name requirements.txt | sort)
    log "Custom node requirements done in $((SECONDS - started)) s"
  else
    log "WARNING: /opt/venv is not writable by uid $(id -u); skipping custom node requirements."
  fi
fi

python - <<'PY' || true
import json
import torch

build = {}
try:
    with open("/opt/ComfyUI/.image-build.json", encoding="utf-8") as f:
        build = json.load(f)
except OSError:
    pass

parts = [f"ComfyUI {build.get('comfyui_version', '?')}", f"variant {build.get('variant', '?')}", f"torch {torch.__version__}"]
if torch.version.cuda:
    parts.append(f"CUDA {torch.version.cuda}")
if getattr(torch.version, "hip", None):
    parts.append(f"ROCm/HIP {torch.version.hip}")
print("[comfyui-docker] " + ", ".join(parts))

if torch.cuda.is_available():
    for i in range(torch.cuda.device_count()):
        props = torch.cuda.get_device_properties(i)
        print(f"[comfyui-docker] GPU {i}: {props.name}, {props.total_memory / 2**30:.1f} GiB")
elif hasattr(torch, "xpu") and torch.xpu.is_available():
    for i in range(torch.xpu.device_count()):
        print(f"[comfyui-docker] XPU {i}: {torch.xpu.get_device_name(i)}")
else:
    print("[comfyui-docker] No GPU visible to PyTorch. Pass the GPU to the container, or add --cpu to CLI_ARGS.")
PY

if [[ $# -eq 0 || "${1}" == -* ]]; then
  # CLI_ARGS is split on purpose so it can hold several flags.
  # shellcheck disable=SC2086
  exec python -u "${ROOT}/main.py" --listen "${COMFYUI_LISTEN:-0.0.0.0}" --port "${COMFYUI_PORT:-8188}" ${CLI_ARGS:-} "$@"
fi

exec "$@"
