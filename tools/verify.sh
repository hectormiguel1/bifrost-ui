#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/.."
ODIN=${ODIN:-odin}
SHARED_DIR=${SHARED_DIR:-vendor}
COL="-collection:shared=$SHARED_DIR"

if [[ ! -f "$SHARED_DIR/bifrost/bifrost.odin" ]]; then
	echo "Missing Bifröst at '$SHARED_DIR/bifrost'. Run: git submodule update --init --recursive" >&2
	exit 1
fi

mode=${1:-unit}
# Compiler intermediates stay under this checkout's build/, not /tmp.
mkdir -p build/tmp
export TMPDIR="$PWD/build/tmp" TEMP="$PWD/build/tmp" TMP="$PWD/build/tmp"
tmp=$(mktemp -d "$TMPDIR/bifrost-ui-verify-XXXXXX")
trap 'rm -rf -- "$tmp"' EXIT

run_boundaries() {
	echo "==> boundaries (static, read-only)"
	"$ODIN" run tools/check_boundaries -out:"$tmp/check-boundaries" -vet -strict-style
}

run_unit() {
	echo "==> test tests (all packages, tracked memory)"
	"$ODIN" test tests $COL -all-packages -out:"$tmp/t.bin" -vet -strict-style \
		-define:ODIN_TEST_FANCY=false -define:ODIN_TEST_THREADS=2 \
		-define:ODIN_TEST_TRACK_MEMORY=true -define:ODIN_TEST_FAIL_ON_BAD_MEMORY=true
}

run_asan() {
	echo "==> test tests (all packages, ASan)"
	"$ODIN" test tests $COL -all-packages -out:"$tmp/t_asan.bin" -sanitize:address -vet -strict-style \
		-define:ODIN_TEST_FANCY=false -define:ODIN_TEST_THREADS=2
}

run_gpu() {
	echo "==> test viewport (Vulkan GPU)"
	VIEWPORT_GPU=1 "$ODIN" test viewport $COL -out:"$tmp/t_gpu.bin" -vet -strict-style \
		-define:ODIN_TEST_FANCY=false -define:ODIN_TEST_THREADS=1 \
		-define:ODIN_TEST_TRACK_MEMORY=true -define:ODIN_TEST_FAIL_ON_BAD_MEMORY=true
}

run_platforms() {
	for t in linux_amd64 windows_amd64 darwin_arm64; do
		for pkg in . picker viewport; do
			echo "==> check $pkg ($t)"
			"$ODIN" check "$pkg" $COL -no-entry-point -vet -strict-style -target:"$t"
		done
		if [[ "$t" == windows_amd64 || "$t" == darwin_arm64 ]]; then
			"$ODIN" test tests $COL -all-packages -build-mode:obj -vet -strict-style -target:"$t" -out:"$tmp/$t"
		fi
		echo "==> check examples/showcase ($t)"
		"$ODIN" check examples/showcase $COL -vet -strict-style -target:"$t"
	done
}

run_bench() {
	echo "==> benchmark root ui (-o:speed, 300 frames each)"
	"$ODIN" test . $COL -out:"$tmp/t_bench.bin" -o:speed -define:UI_BENCH=true \
		-define:ODIN_TEST_FANCY=false -define:ODIN_TEST_THREADS=1 \
		-define:ODIN_TEST_NAMES=ui.bench_1000_buttons,ui.bench_100k_row_data_table,ui.bench_50k_node_tree_view,ui.bench_100k_entry_log_view,ui.bench_100k_entry_log_view_varied_filtered,ui.bench_2000_clip_timeline,ui.bench_50_closed_dropdowns_500_options,ui.bench_200_key_curve_plot,ui.bench_paragraph,ui.bench_editor_rows,ui.bench_palette
}

case "$mode" in
	unit)      run_boundaries; run_unit ;;
	asan)      run_boundaries; run_asan ;;
	gpu)       run_boundaries; run_gpu ;;
	platforms) run_boundaries; run_platforms ;;
	bench)     run_bench ;;
	all)       run_boundaries; run_unit; run_asan; run_gpu; run_platforms ;;
	*)
		echo "Usage: tools/verify.sh [unit|asan|gpu|platforms|bench|all]" >&2
		exit 2
		;;
esac
