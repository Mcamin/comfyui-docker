# syntax=docker/dockerfile:1.12
#
# ComfyUI image. One build per GPU backend ("variant"), see variants.json.
# CI and scripts/build.sh fill in the build arguments from variants.json.
#
#   docker buildx build \
#     --build-arg COMFYUI_VERSION=v0.48.0 \
#     --build-arg COMFYUI_COMMIT=<commit of that tag> \
#     --build-arg VARIANT=cu130 \
#     --build-arg TORCH_VERSION=2.14.1 \
#     --build-arg TORCH_INDEX_URL=https://download.pytorch.org/whl/cu130 \
#     -t comfyui:v0.48.0-cu130 .

ARG PYTHON_VERSION=3.13
ARG DEBIAN_SUITE=trixie
ARG UV_VERSION=0.13.13

FROM ghcr.io/astral-sh/uv:${UV_VERSION} AS uv

# ---------------------------------------------------------------------------
# Builder: fetch ComfyUI at the release tag and install everything into a venv
# ---------------------------------------------------------------------------
FROM python:${PYTHON_VERSION}-slim-${DEBIAN_SUITE} AS builder

ARG COMFYUI_REPO=https://github.com/Comfy-Org/ComfyUI.git
ARG COMFYUI_VERSION
ARG COMFYUI_COMMIT
ARG VARIANT
ARG TORCH_VERSION
ARG TORCH_INDEX_URL
ARG APT_PACKAGES=""

ENV UV_LINK_MODE=copy \
    UV_COMPILE_BYTECODE=1 \
    UV_PYTHON_DOWNLOADS=never \
    UV_HTTP_TIMEOUT=300

COPY --from=uv /uv /usr/local/bin/uv

# The variant's system libraries are installed here too, so the import check
# below fails the build when PyTorch is missing a shared library.
# hadolint ignore=DL3008
RUN apt-get update \
 && apt-get install -y --no-install-recommends git ca-certificates ${APT_PACKAGES} \
 && rm -rf /var/lib/apt/lists/*

# Fail early when a build argument is missing.
RUN test -n "${COMFYUI_VERSION}" && test -n "${COMFYUI_COMMIT}" \
 && test -n "${VARIANT}" && test -n "${TORCH_VERSION}" && test -n "${TORCH_INDEX_URL}"

# The release tag must point at the expected commit; .git is removed so the
# image cannot update itself and every tag stays what it says. Every folder
# that users mount must exist in the image: Docker gives a new named volume
# the owner of the folder it is mounted on, and a missing folder means root.
RUN git clone --depth 1 --branch "${COMFYUI_VERSION}" "${COMFYUI_REPO}" /opt/ComfyUI \
 && actual="$(git -C /opt/ComfyUI rev-parse HEAD)" \
 && if [ "${actual}" != "${COMFYUI_COMMIT}" ]; then \
      echo "tag ${COMFYUI_VERSION} is ${actual}, expected ${COMFYUI_COMMIT}" >&2; exit 1; \
    fi \
 && rm -rf /opt/ComfyUI/.git \
 && mkdir -p /opt/ComfyUI/models /opt/ComfyUI/input /opt/ComfyUI/output \
             /opt/ComfyUI/user /opt/ComfyUI/custom_nodes

RUN uv venv --python /usr/local/bin/python /opt/venv

# 1) PyTorch from the variant's index. torchvision and torchaudio are resolved
#    to the builds that match this torch version.
RUN --mount=type=cache,target=/root/.cache/uv \
    uv pip install --python /opt/venv/bin/python \
      --index-url "${TORCH_INDEX_URL}" \
      "torch==${TORCH_VERSION}" torchvision torchaudio

# 2) Pin the installed torch builds, then install ComfyUI's requirements and
#    the optional ComfyUI-Manager package without touching torch.
RUN /opt/venv/bin/python - <<'PY' > /opt/venv/torch-constraints.txt
from importlib.metadata import version
for name in ("torch", "torchvision", "torchaudio"):
    print(f"{name}=={version(name)}")
PY
RUN --mount=type=cache,target=/root/.cache/uv \
    uv pip install --python /opt/venv/bin/python \
      --constraint /opt/venv/torch-constraints.txt \
      -r /opt/ComfyUI/requirements.txt \
      -r /opt/ComfyUI/manager_requirements.txt \
      pip

# Record what went into the image.
RUN /opt/venv/bin/python - <<PY > /opt/ComfyUI/.image-build.json
import json, platform, torch
from importlib.metadata import version
print(json.dumps({
    "comfyui_version": "${COMFYUI_VERSION}",
    "comfyui_commit": "${COMFYUI_COMMIT}",
    "variant": "${VARIANT}",
    "python": platform.python_version(),
    "torch": torch.__version__,
    "torchvision": version("torchvision"),
    "torchaudio": version("torchaudio"),
    "cuda": torch.version.cuda,
    "hip": getattr(torch.version, "hip", None),
    "cuda_arch_list": torch.cuda.get_arch_list() if torch.version.cuda else [],
}, indent=2))
PY

# ---------------------------------------------------------------------------
# Runtime
# ---------------------------------------------------------------------------
FROM python:${PYTHON_VERSION}-slim-${DEBIAN_SUITE}

ARG COMFYUI_VERSION
ARG COMFYUI_COMMIT
ARG VARIANT
ARG TORCH_VERSION
ARG APT_PACKAGES=""
ARG UID=1000
ARG GID=1000

LABEL org.opencontainers.image.title="ComfyUI (${VARIANT})" \
      org.opencontainers.image.description="ComfyUI ${COMFYUI_VERSION} with PyTorch ${TORCH_VERSION} (${VARIANT})" \
      org.opencontainers.image.version="${COMFYUI_VERSION}-${VARIANT}" \
      org.opencontainers.image.url="https://github.com/Mcamin/comfyui-docker" \
      io.comfyui-docker.comfyui.version="${COMFYUI_VERSION}" \
      io.comfyui-docker.comfyui.commit="${COMFYUI_COMMIT}" \
      io.comfyui-docker.variant="${VARIANT}" \
      io.comfyui-docker.torch.version="${TORCH_VERSION}"

# git: custom nodes and ComfyUI-Manager clone with it. ffmpeg: used by many
# video custom nodes. libgl1/libglib2.0-0t64/libegl1: OpenCV and OpenGL-based nodes.
# hadolint ignore=DL3008
RUN apt-get update \
 && apt-get install -y --no-install-recommends \
      ca-certificates git ffmpeg tini \
      libgl1 libegl1 libglib2.0-0t64 \
      ${APT_PACKAGES} \
 && rm -rf /var/lib/apt/lists/*

# ~/.cache is created here for the same reason as the folders above (pip's
# cache for custom node requirements, Hugging Face downloads).
RUN groupadd --gid "${GID}" comfy \
 && useradd --uid "${UID}" --gid "${GID}" --create-home --shell /bin/bash comfy \
 && install -d -o "${UID}" -g "${GID}" /home/comfy/.cache

COPY --from=builder --chown=${UID}:${GID} /opt/venv /opt/venv
COPY --from=builder --chown=${UID}:${GID} /opt/ComfyUI /opt/ComfyUI
COPY --chmod=0755 docker/entrypoint.sh /usr/local/bin/comfyui-entrypoint

ENV PATH="/opt/venv/bin:${PATH}" \
    VIRTUAL_ENV=/opt/venv \
    PYTHONUNBUFFERED=1 \
    PIP_DISABLE_PIP_VERSION_CHECK=1 \
    PIP_CONSTRAINT=/opt/venv/torch-constraints.txt \
    UV_CONSTRAINT=/opt/venv/torch-constraints.txt \
    UV_LINK_MODE=copy \
    HOME=/home/comfy \
    NVIDIA_VISIBLE_DEVICES=all \
    NVIDIA_DRIVER_CAPABILITIES=compute,utility \
    COMFYUI_LISTEN=0.0.0.0 \
    COMFYUI_PORT=8188 \
    COMFYUI_INSTALL_CUSTOM_NODE_REQUIREMENTS=false \
    CLI_ARGS=""

USER ${UID}:${GID}
WORKDIR /opt/ComfyUI
EXPOSE 8188

HEALTHCHECK --interval=30s --timeout=5s --start-period=180s --retries=5 \
  CMD ["python", "-c", "import os, urllib.request; urllib.request.urlopen('http://127.0.0.1:%s/system_stats' % os.environ.get('COMFYUI_PORT', '8188'), timeout=4)"]

ENTRYPOINT ["tini", "--", "comfyui-entrypoint"]
CMD []
