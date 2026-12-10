# ComfyUI Docker images

Prebuilt [ComfyUI](https://github.com/Comfy-Org/ComfyUI) images for NVIDIA and AMD GPUs (and CPU),
rebuilt automatically for every ComfyUI release.

- One image per GPU family, each with the matching PyTorch build
- Every tag is a fixed ComfyUI release: no `git pull` on start, so the same tag always runs the same code
- Runs as a normal user (uid 1000), not root
- Tested on start in CI, scanned for vulnerabilities, signed, with an SBOM attached

This is a community project and not affiliated with Comfy Org.

## Quick start (NVIDIA)

Needs the [NVIDIA Container Toolkit](https://docs.nvidia.com/datacenter/cloud-native/container-toolkit/latest/install-guide.html)
and an NVIDIA driver 580 or newer.

```bash
mkdir -p comfyui/{models,input,output,user,custom_nodes}
docker run -d --name comfyui --gpus all -p 8188:8188 \
  -v "$PWD/comfyui/models:/opt/ComfyUI/models" \
  -v "$PWD/comfyui/input:/opt/ComfyUI/input" \
  -v "$PWD/comfyui/output:/opt/ComfyUI/output" \
  -v "$PWD/comfyui/user:/opt/ComfyUI/user" \
  -v "$PWD/comfyui/custom_nodes:/opt/ComfyUI/custom_nodes" \
  ghcr.io/mcamin/comfyui:latest
```

Then open http://localhost:8188. The folders must be writable by uid 1000 (see [Folders and permissions](#folders-and-permissions)).

## Pick your image

| Variant | GPUs | Host requirements | Tested on real hardware |
| :-- | :-- | :-- | :-- |
| `cu130` (default) | NVIDIA RTX 20 series and newer (Turing to Blackwell) | NVIDIA driver 580+, NVIDIA Container Toolkit | ✅ RTX 3050 |
| `cu126` | Older NVIDIA cards (GTX 9/10/16 series, Volta). RTX 20–40 also run, but ComfyUI warns that its optimised CUDA operations need cu130; RTX 50 is not supported | NVIDIA driver 525+, NVIDIA Container Toolkit | ⚠️ not yet |
| `rocm` | AMD GPUs supported by ROCm 7.2 (Radeon RX 7000/9000, Radeon Pro, Instinct) | amdgpu kernel driver, `/dev/kfd` + `/dev/dri` | ⚠️ not yet |
| `cpu` | none, CPU only (slow, meant for testing) | nothing | ✅ CI |

All variants are built and start-tested in CI, but CI machines have no GPU. Intel Arc (`xpu`) is planned.
"Not yet" means nobody has confirmed the variant on that hardware. If you run one of them, please open an issue
with your GPU, driver and whether it worked, and the table gets updated.

PyTorch 2.14.1 and Python 3.13 on Debian 13 (trixie) in every variant. The exact versions of an image are in
`/opt/ComfyUI/.image-build.json` and printed in the log on start.

## Tags

Images are published to `ghcr.io/mcamin/comfyui` and Docker Hub `madtomy/comfy-ui`. Same tags on both.

| Tag | Points to | Moves? |
| :-- | :-- | :-- |
| `latest` | newest ComfyUI release, `cu130` | yes |
| `<variant>`, e.g. `rocm` | newest ComfyUI release for that variant | yes |
| `<version>`, e.g. `v0.48.0` | that release, `cu130` | on rebuilds |
| `<version>-<variant>`, e.g. `v0.48.0-rocm` | that release and variant | on rebuilds |
| `<version>-<variant>-<date>`, e.g. `v0.48.0-rocm-20261210` | one specific build | never |

New ComfyUI releases are picked up within a day. The newest release is also rebuilt once a week to include
security fixes of the base image and libraries; pin a dated tag or a digest if you need a build that never changes.

## Docker Compose

### NVIDIA

```yaml
services:
  comfyui:
    image: ghcr.io/mcamin/comfyui:latest
    ports:
      - "8188:8188"
    volumes:
      - ./comfyui/models:/opt/ComfyUI/models
      - ./comfyui/input:/opt/ComfyUI/input
      - ./comfyui/output:/opt/ComfyUI/output
      - ./comfyui/user:/opt/ComfyUI/user
      - ./comfyui/custom_nodes:/opt/ComfyUI/custom_nodes
    deploy:
      resources:
        reservations:
          devices:
            - driver: nvidia
              count: all
              capabilities: [gpu]
    restart: unless-stopped
```

### AMD (ROCm)

```yaml
services:
  comfyui:
    image: ghcr.io/mcamin/comfyui:rocm
    ports:
      - "8188:8188"
    devices:
      - /dev/kfd
      - /dev/dri
    group_add:
      - video
      - "${RENDER_GID}"   # getent group render | cut -d: -f3
    security_opt:
      - seccomp=unconfined
    volumes:
      - ./comfyui/models:/opt/ComfyUI/models
      - ./comfyui/input:/opt/ComfyUI/input
      - ./comfyui/output:/opt/ComfyUI/output
      - ./comfyui/user:/opt/ComfyUI/user
      - ./comfyui/custom_nodes:/opt/ComfyUI/custom_nodes
    restart: unless-stopped
```

The container user must be in the groups that own `/dev/kfd` and `/dev/dri/renderD*` on the host, which is
what `group_add` does. The render group ID differs between distributions, so look it up on your host.

## Folders and permissions

| Container path | Contents |
| :-- | :-- |
| `/opt/ComfyUI/models` | checkpoints, LoRAs, VAEs, … (ComfyUI's usual subfolders) |
| `/opt/ComfyUI/input` | uploaded images |
| `/opt/ComfyUI/output` | generated files |
| `/opt/ComfyUI/user` | settings, saved workflows, database |
| `/opt/ComfyUI/custom_nodes` | custom nodes |
| `/home/comfy/.cache` | optional: Hugging Face and pip caches |

The container runs as uid 1000 / gid 1000. Give the host folders to that user:

```bash
sudo chown -R 1000:1000 comfyui/
```

The log warns on start about every folder it cannot write to.

To keep an existing model layout (for example from Automatic1111), mount your own
`extra_model_paths.yaml` to `/opt/ComfyUI/extra_model_paths.yaml`.

## Configuration

| Variable | Default | Meaning |
| :-- | :-- | :-- |
| `COMFYUI_PORT` | `8188` | port ComfyUI listens on |
| `COMFYUI_LISTEN` | `0.0.0.0` | address ComfyUI listens on |
| `CLI_ARGS` | empty | extra ComfyUI arguments, e.g. `--enable-manager --preview-method auto` |
| `COMFYUI_INSTALL_CUSTOM_NODE_REQUIREMENTS` | `false` | `true` installs the `requirements.txt` of every custom node on start |

Arguments after the image name are passed to ComfyUI as well, e.g. `docker run … ghcr.io/mcamin/comfyui:latest --enable-manager`.
Run `docker run --rm ghcr.io/mcamin/comfyui:cpu --help` for all ComfyUI options.

## Custom nodes and ComfyUI-Manager

ComfyUI-Manager is installed but off by default. Turn it on with `--enable-manager` (in `CLI_ARGS` or as an argument).

Custom nodes are installed into the image's Python environment. `torch`, `torchvision` and `torchaudio` stay
pinned to the image's builds (`PIP_CONSTRAINT`), so a custom node cannot replace them with a build for another
GPU. A node that needs a different PyTorch version fails to install with a clear error instead.
Packages installed at runtime are lost when the container is recreated; set
`COMFYUI_INSTALL_CUSTOM_NODE_REQUIREMENTS=true` to reinstall them on every start.

## Updating

Pull a newer tag and recreate the container. `COMFYUI_UPDATE_ON_START` is not supported: updating ComfyUI
inside a running container is what makes other images break after a restart.

## Verifying an image

Images are signed with [cosign](https://github.com/sigstore/cosign) keyless signing in GitHub Actions:

```bash
cosign verify ghcr.io/mcamin/comfyui:latest \
  --certificate-identity-regexp '^https://github.com/Mcamin/comfyui-docker/\.github/workflows/build\.yml@' \
  --certificate-oidc-issuer https://token.actions.githubusercontent.com
```

Each image also carries an SBOM and build provenance:

```bash
docker buildx imagetools inspect ghcr.io/mcamin/comfyui:latest --format '{{ json .SBOM }}'
```

## Migrating from `madtomy/comfy-ui` v0.20.1 and older

The older hand-built images on Docker Hub (`madtomy/comfy-ui:v0.20.1`, `latest` before 2026-12) worked differently:

| | Old images | These images |
| :-- | :-- | :-- |
| user | root | uid 1000 (`chown -R 1000:1000` your folders) |
| port | 7860 | 8188 (`COMFYUI_PORT=7860` keeps the old one) |
| update on start | `COMFYUI_UPDATE_ON_START=true` | not supported, pull a new tag |
| cache folder | `/root/.cache` | `/home/comfy/.cache` |
| custom node requirements | installed on start by default | off by default (`COMFYUI_INSTALL_CUSTOM_NODE_REQUIREMENTS=true`) |

## Building it yourself

```bash
scripts/build.sh cu130                # newest ComfyUI release
scripts/build.sh rocm v0.48.0 --load  # a specific release
scripts/smoke-test.sh comfyui:v0.48.0-cu130 --gpu
```

`variants.json` lists the variants and their PyTorch builds.

## Licences

The files in this repository are under the [MIT licence](LICENSE). The images contain third-party software
under its own licence, most importantly ComfyUI (GPL-3.0), PyTorch (BSD-3-Clause) and, in the NVIDIA variants,
NVIDIA's CUDA libraries (NVIDIA software licence). The ComfyUI source of each image is the release tag named
in the image (`/opt/ComfyUI/.image-build.json`).
