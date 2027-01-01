#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/.."
ODIN=${ODIN:-odin}
SHARED_DIR=${SHARED_DIR:-vendor}
bifrost_dir="$SHARED_DIR/bifrost"
mode=${1:-check}

case "$mode" in
	check|build) ;;
	*)
		echo "Usage: tools/web.sh [check|build]" >&2
		exit 2
		;;
esac

if [[ ! -f "$bifrost_dir/bifrost.odin" ]]; then
	echo "Missing Bifröst at '$bifrost_dir'. Run: git submodule update --init --recursive" >&2
	exit 1
fi

# Keep compiler scratch on disk under this checkout's build/.
mkdir -p build/tmp
export TMPDIR="$PWD/build/tmp" TMP="$PWD/build/tmp" TEMP="$PWD/build/tmp"

flags=(
	"-collection:shared=$SHARED_DIR"
	-target:js_wasm32
	-vet
	-strict-style
	-thread-count:2
)

if [[ "$mode" == check ]]; then
	echo "==> check examples/gallery (js_wasm32)"
	"$ODIN" check examples/gallery "${flags[@]}"
	"$ODIN" run tools/gallery_renderer -out:build/tmp/gallery-renderer -vet -strict-style -- --check
	exit 0
fi

odin_root=$("$ODIN" root)
liberation_license="$bifrost_dir/text/LiberationSans-LICENSE.txt"
for f in "$odin_root/core/sys/wasm/js/odin.js" "$odin_root/LICENSE" "$liberation_license" "$bifrost_dir/LICENSE" "$bifrost_dir/webgpu/renderer.mjs"; do
	if [[ ! -f "$f" ]]; then
		echo "Missing required asset: $f" >&2
		exit 1
	fi
done

mkdir -p docs
echo "==> build examples/gallery (js_wasm32)"
"$ODIN" build examples/gallery "${flags[@]}" \
	-source-code-locations:filename \
	-o:speed \
	-extra-linker-flags:"-z stack-size=8388608" \
	-out:build/gallery.wasm
"$ODIN" run tools/gallery_renderer -out:build/tmp/gallery-renderer -vet -strict-style -- --write

cp "$odin_root/core/sys/wasm/js/odin.js" docs/odin.js
cp "$odin_root/LICENSE" docs/ODIN-LICENSE
cp "$liberation_license" docs/LiberationSans-LICENSE.txt
cp "$bifrost_dir/LICENSE" docs/Bifrost-LICENSE.txt
cp "$bifrost_dir/webgpu/renderer.mjs" docs/webgpu.mjs
cp build/gallery.wasm docs/gallery.wasm
echo "==> wrote docs/gallery.wasm, docs/odin.js, docs/ODIN-LICENSE, docs/LiberationSans-LICENSE.txt, docs/Bifrost-LICENSE.txt, docs/webgpu.mjs, docs/renderer.js"
