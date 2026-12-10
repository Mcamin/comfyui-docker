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
The same images are on Docker Hub as `madevhq/comfyui`.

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

Images are published to `ghcr.io/mcamin/comfyui` and Docker Hub `madevhq/comfyui`. Same tags on both.

| Tag | Points to | Moves? |
| :-- | :-- | :-- |
| `latest` | newest ComfyUI release, `cu130` | yes |
| `<variant>`, e.g. `rocm` | newest ComfyUI release for that variant | yes |
| `<version>`, e.g. `v0.48.0` | that release, `cu130` | on rebuilds |
| `<version>-<variant>`, e.g. `v0.48.0-rocm` | that release and variant | on rebuilds |
| `<version>-<variant>-<date>`, e.g. `v0.48.0-rocm-20261210` | one specific build | never |

A second build of the same release on the same day gets `.2`, `.3`, … appended to the dated tag (`v0.48.0-rocm-20261210.2`).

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
| `/home/comfy/.cache` | optional: pip and Hugging Face caches (makes reinstalling custom node requirements fast) |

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

## ComfyUI-Manager and custom nodes

[ComfyUI-Manager](https://github.com/Comfy-Org/ComfyUI-Manager) is installed in every image (the `comfyui_manager`
package that ComfyUI itself requires), but it is off by default. This Compose file turns it on and keeps
everything it installs:

```yaml
services:
  comfyui:
    image: ghcr.io/mcamin/comfyui:latest
    ports:
      - "127.0.0.1:8188:8188"   # local only, see the security note below
    environment:
      CLI_ARGS: --enable-manager
      COMFYUI_INSTALL_CUSTOM_NODE_REQUIREMENTS: "true"
    volumes:
      - ./comfyui/models:/opt/ComfyUI/models
      - ./comfyui/input:/opt/ComfyUI/input
      - ./comfyui/output:/opt/ComfyUI/output
      - ./comfyui/user:/opt/ComfyUI/user
      - ./comfyui/custom_nodes:/opt/ComfyUI/custom_nodes
      - comfyui-cache:/home/comfy/.cache
    deploy:
      resources:
        reservations:
          devices:
            - driver: nvidia
              count: all
              capabilities: [gpu]
    restart: unless-stopped

volumes:
  comfyui-cache:
```

What each part is for:

- `CLI_ARGS: --enable-manager` turns the Manager on.
- `custom_nodes`: nodes installed with the Manager are saved here and survive a new image.
- `user`: the Manager keeps its settings and snapshots in `user/__manager/`, next to your ComfyUI settings.
- `COMFYUI_INSTALL_CUSTOM_NODE_REQUIREMENTS: "true"`: the Python packages that nodes need are installed into the
  container, not into a volume, so they are gone when the container is recreated (for example after pulling a
  new tag). With this setting the container reinstalls them on every start.
- `comfyui-cache`: keeps the download cache (uv, which the Manager also uses), so that reinstall takes seconds
  instead of downloading everything again.

`torch`, `torchvision` and `torchaudio` stay pinned to the image's builds (`PIP_CONSTRAINT`), so a custom node
cannot replace them with a build for another GPU. A node that needs a different PyTorch version fails to
install with a clear error instead.

**What the Manager may do.** Inside a container ComfyUI listens on `0.0.0.0`, which the Manager treats as a
public server. With its default settings (`security_level = normal`, `network_mode = public`) you can install,
disable and uninstall released versions of nodes from the [Comfy Registry](https://registry.comfy.org) and
restart ComfyUI. Blocked are nightly versions, "Update all", model downloads, installs from a git URL or pip,
and restoring snapshots.

Versions that the Comfy Registry has *flagged* are blocked as well, and that includes current releases of
popular packs such as KJNodes, VideoHelperSuite and rgthree. The Manager log then says "Installation of this
flagged CNR version is blocked". To allow a pack you trust, add its registry ID (for example `comfyui-kjnodes`)
as a line to `user/__manager/nodepack-whitelist.list`; this takes effect without a restart.

If only you can reach this ComfyUI (localhost, VPN, or a reverse proxy with a login), you can unlock updates,
nightly versions and model downloads in `user/__manager/config.ini`:

```ini
[default]
network_mode = personal_cloud
```

Add `allow_git_url_install = True` and `allow_pip_install = True` there to also allow installs from a git URL
and pip, or `allow_flagged_nodepack_install = True` to allow all flagged versions. Restart the container after
editing the file.

**Security.** Custom nodes are code from the internet and run with the rights of the container. ComfyUI has no
login of its own, so anyone who can open the page can install nodes through the Manager. Do not publish port
8188 to the internet; put a reverse proxy with authentication in front of it, or keep it on localhost or a VPN.

"Update ComfyUI" in the Manager does not apply to these images: pull a newer tag instead (see [Updating](#updating)).

## Updating

Pull a newer tag and recreate the container. `COMFYUI_UPDATE_ON_START` is not supported: updating ComfyUI
inside a running container is what makes other images break after a restart.

## Verifying an image

Images are signed with [cosign](https://github.com/sigstore/cosign) keyless signing in GitHub Actions. Verifying needs
cosign 3 or newer (cosign 2 cannot read the signature format and reports "no signatures found"):

```bash
cosign verify ghcr.io/mcamin/comfyui:latest \
  --certificate-identity-regexp '^https://github.com/Mcamin/comfyui-docker/\.github/workflows/build\.yml@' \
  --certificate-oidc-issuer https://token.actions.githubusercontent.com
```

The same command works for `madevhq/comfyui:latest` on Docker Hub. Each image also carries an SBOM and build provenance:

```bash
docker buildx imagetools inspect ghcr.io/mcamin/comfyui:latest --format '{{ json .SBOM }}'
```

## Migrating from `madtomy/comfy-ui`

These images replace the older hand-built ones on Docker Hub (`madtomy/comfy-ui`, last release v0.20.1).
Those stay available unchanged, but new releases are published only to `madevhq/comfyui` and
`ghcr.io/mcamin/comfyui`. The old images worked differently:

| | Old images | These images |
| :-- | :-- | :-- |
| user | root | uid 1000 (`chown -R 1000:1000` your folders) |
| port | 7860 | 8188 (`COMFYUI_PORT=7860` keeps the old one) |
| update on start | `COMFYUI_UPDATE_ON_START=true` | not supported, pull a new tag |
| cache folder | `/root/.cache` | `/home/comfy/.cache` |
| custom node requirements | installed on start by default | off by default (`COMFYUI_INSTALL_CUSTOM_NODE_REQUIREMENTS=true`) |
| ComfyUI-Manager | git clone in `custom_nodes/ComfyUI-Manager` | built in, `--enable-manager` |

With `--enable-manager`, ComfyUI ignores an old `ComfyUI-Manager` folder in `custom_nodes`, so you can delete it.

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
