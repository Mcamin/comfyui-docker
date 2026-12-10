#!/usr/bin/env bash
# Build one image variant locally.
#
#   scripts/build.sh <variant> [comfyui-version] [extra docker buildx args...]
#   scripts/build.sh cu130                 # newest ComfyUI release
#   scripts/build.sh rocm v0.48.0 --load
#
# Prints the build arguments only (one per line) with: PRINT_ARGS=1 scripts/build.sh <variant> [version]
set -Eeuo pipefail

cd "$(dirname "$0")/.."

variant="${1:?usage: scripts/build.sh <variant> [comfyui-version] [docker args...]}"
version="${2:-latest}"
shift $(( $# >= 2 ? 2 : 1 ))

read_config() {
  python3 - "$variant" <<'PY'
import json, sys
cfg = json.load(open("variants.json", encoding="utf-8"))
match = [v for v in cfg["variants"] if v["name"] == sys.argv[1]]
if not match:
    names = ", ".join(v["name"] for v in cfg["variants"])
    sys.exit(f"unknown variant {sys.argv[1]!r} (known: {names})")
v = match[0]
print(cfg["comfyui_repo"], cfg["python_version"], v["torch"], v["index_url"], v["apt_packages"].replace(" ", ","))
PY
}
read -r repo python_version torch_version index_url apt_csv < <(read_config)

# "latest" = ComfyUI's newest published GitHub release (not just the newest
# tag: patch tags can appear hours before their release is published).
if [[ "${version}" == "latest" ]]; then
  version="$(python3 - <<'PY'
import json, os, urllib.request
cfg = json.load(open("variants.json", encoding="utf-8"))
req = urllib.request.Request(
    f"https://api.github.com/repos/{cfg['comfyui_github']}/releases/latest",
    headers={"Accept": "application/vnd.github+json", "User-Agent": "comfyui-docker"},
)
if os.environ.get("GITHUB_TOKEN"):
    req.add_header("Authorization", f"Bearer {os.environ['GITHUB_TOKEN']}")
print(json.load(urllib.request.urlopen(req, timeout=30))["tag_name"])
PY
)"
fi
commit="$(git ls-remote "${repo}" "refs/tags/${version}^{}" | awk '{print $1}')"
[[ -n "${commit}" ]] || commit="$(git ls-remote "${repo}" "refs/tags/${version}" | awk '{print $1}')"
[[ -n "${commit}" ]] || { echo "tag ${version} not found in ${repo}" >&2; exit 1; }

args=(
  --build-arg "COMFYUI_REPO=${repo}"
  --build-arg "COMFYUI_VERSION=${version}"
  --build-arg "COMFYUI_COMMIT=${commit}"
  --build-arg "VARIANT=${variant}"
  --build-arg "PYTHON_VERSION=${python_version}"
  --build-arg "TORCH_VERSION=${torch_version}"
  --build-arg "TORCH_INDEX_URL=${index_url}"
  --build-arg "APT_PACKAGES=${apt_csv//,/ }"
)

if [[ "${PRINT_ARGS:-0}" == "1" ]]; then
  printf '%s\n' "${args[@]}"
  exit 0
fi

exec docker buildx build "${args[@]}" -t "comfyui:${version}-${variant}" "$@" .
