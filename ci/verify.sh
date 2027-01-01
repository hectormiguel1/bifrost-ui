#!/usr/bin/env bash
# Bifrost UI CI gate for the Debian trixie container (lavapipe only, no network).
# Runs from any cwd. Skipped here: GPU runs beyond lavapipe, native macOS/
# Windows runtime, hardware Vulkan.
set -euo pipefail
cd "$(dirname "$0")/.."
ROOT="$PWD"

if [ -n "${CI:-}" ]; then ODIN="${ODIN:-/opt/odin/odin}"; else ODIN="${ODIN:-odin}"; fi
export ODIN

mkdir -p build
WORK="$(mktemp -d "$ROOT/build/ci-verify.XXXXXX")"
cleanup() { rm -rf -- "$WORK"; }
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
mkdir -p "$WORK/tmp" "$WORK/run"
chmod 0700 "$WORK/run"
export TMPDIR="$WORK/tmp" TEMP="$WORK/tmp" TMP="$WORK/tmp"
export XDG_RUNTIME_DIR="$WORK/run"

git_head="$(git rev-parse HEAD)"
echo "==> git $git_head"
expected="$(head -n 1 odin-version.txt)"
actual="$("$ODIN" version 2>/dev/null | awk '{print $NF}')"
[ "$actual" = "$expected" ] || { echo "odin $actual != pinned $expected" >&2; exit 1; }
echo "==> odin $actual"

pin="$(git ls-tree HEAD vendor/bifrost | awk '$1 == "160000" && $2 == "commit" && $4 == "vendor/bifrost" {print $3}')"
[ -n "$pin" ] || { echo "no vendor/bifrost gitlink in HEAD" >&2; exit 1; }
[ -f vendor/bifrost/bifrost.odin ] || { echo "vendor/bifrost checkout missing" >&2; exit 1; }
head_sha="$(git -C vendor/bifrost rev-parse HEAD)"
[ "$head_sha" = "$pin" ] || { echo "vendor/bifrost $head_sha != gitlink $pin" >&2; exit 1; }
[ -z "$(git -C vendor/bifrost status --short)" ] || { echo "vendor/bifrost tree dirty" >&2; exit 1; }
echo "==> vendor/bifrost $pin"

icds=(/usr/share/vulkan/icd.d/lvp_icd*.json)
[ -e "${icds[0]}" ] || { echo "no lavapipe ICD in /usr/share/vulkan/icd.d" >&2; exit 1; }
export VK_DRIVER_FILES="$(IFS=:; echo "${icds[*]}")"
echo "==> VK_DRIVER_FILES=$VK_DRIVER_FILES"

echo "==> tools/verify.sh all"
# VIEWPORT_GPU=1 opens hidden SDL3 windows for Vulkan, which need an X11 display in the container.
env -u WAYLAND_DISPLAY XDG_SESSION_TYPE=x11 SDL_VIDEO_DRIVER=x11 xvfb-run -a -s '-screen 0 1280x960x24 -nolisten tcp' bash tools/verify.sh all

echo "==> tools/web.sh build"
bash tools/web.sh build

: "${WEBGPU_MODULE:=/opt/dawn/node_modules/webgpu/index.js}"
[ -f "$WEBGPU_MODULE" ] || { echo "missing WEBGPU_MODULE: $WEBGPU_MODULE" >&2; exit 1; }
export WEBGPU_MODULE
echo "==> node tools/test-web.mjs"
node tools/test-web.mjs

echo "PASS bifrost-ui ci/verify.sh"
echo "skipped: GPU runs beyond lavapipe, native macOS/Windows runtime, hardware Vulkan"
