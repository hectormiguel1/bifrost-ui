# Release checks

Use a clean checkout for each repository. Record the date, host OS and architecture, CPU, GPU and driver, scale, exact command and exit code alongside each log. Keep the full logs, including skips. Record a missing prerequisite as **incomplete**. Report target type checks separately from native runs.

Run these commands in each checkout before testing. Compare Odin with the repository's pinned SDK revision.

```sh
git rev-parse HEAD
git status --short
git submodule status --recursive
odin version
odin root
```

## Native checks

Run each command from the named repository. These are separate release jobs and compile multiple binaries. Use the existing scripts to preserve their timeouts, memory checks and compiler options.

| Repository | Command | Evidence to keep |
| --- | --- | --- |
| Bifröst | `bash tools/verify.sh full` | Unit, live Vulkan and platform results. Record the ICD and DXVK availability. |
| Bifröst UI | `git submodule update --init --recursive`, then `bash tools/verify.sh all` | Pinned engine SHA, tracked memory, ASan, Vulkan viewport and cross-target checks |
| Weave | `nasm -v`, then `bash scripts/check.sh` | Debug and speed runs for root, containerfs, external consumers and ABI tests, plus examples |
| Weave | `bash scripts/stress.sh` | Run count, timeout and results for each stress workload |
| Bifröst on macOS | `mkdir -p build/metal`, then `odin run tests/metal -vet -strict-style -out:build/metal/pixels` | Hardware, OS, shader compilation and pixel readback |

## Browser checks

In Bifröst, run `node tests/webgpu/images.mjs` with the Dawn package available. Record its version and adapter. In Bifröst UI, run the following with the pinned submodule initialized. Set `WEBGPU_MODULE` to the installed Dawn module's absolute entry path to include readback.

```sh
bash tools/web.sh build
node tools/test-web.mjs
git diff --exit-code -- docs
```

A difference means the release checkout needs fresh assets or a toolchain comparison. Serve the checkout root on localhost, open [test-browser.html](test-browser.html) and record the browser version and the two reported backends. A fallback-only pass leaves WebGPU unverified. The test uses synthetic DOM events. Test native keyboard layouts, clipboard and IME separately.

## Three-repository workflow

Place Bifröst and Weave alongside Bifröst UI and run the following from the UI root. `-collection:shared=..` loads `../bifrost` and `../weave`. Check out Bifröst UI's pinned engine revision in `../bifrost` for the pinned run, or a candidate engine revision, and record all three revisions. The example runs without a window and draws a CPU preview.

```sh
odin test examples/asset_workflow -collection:shared=.. -define:ODIN_TEST_THREADS=1
```

The test clicks real tiles, holds one request while selecting another, edits through the inspector, injects an I/O error, cancels and removes pending assets, and checks shutdown. It uses fixed-size values for progress and results. For heap-backed results see Weave's `owned_consumer_test.odin`.

The [owned transfer test](../examples/asset_workflow/transfer_test.odin) needs both `weave.then_on_owned` and `bifrost.set_state_owned`. With matching sibling checkouts, run this variant and record all three revisions.

```sh
odin test examples/asset_workflow -collection:shared=.. -define:WORKFLOW_OWNED=true -define:ODIN_TEST_THREADS=1 -define:ODIN_TEST_TRACK_MEMORY=true -define:ODIN_TEST_FAIL_ON_BAD_MEMORY=true
```

The host pumps one completion at a time. The test counts one release per Blob after application, unmount before delivery and dispatcher discard. Weave's `dispatcher_owned_test.odin` covers a full queue and retry. Run the pinned workflow separately to check compatibility.

## Optional measurements

- Set `VIEWPORT_GPU=1 VIEWPORT_BENCH=1` for the UI viewport tests to print mesh upload, render, camera and resize times in nanoseconds. The timing fixture alternates 640 and 800 pixels at a fixed height of 360. The draw-limit fixtures test a different boundary.
- Set `GALLERY_BENCH=1` for the gallery and picker tests. Set `GALLERY_OUTPUT` to a **new** directory to include offscreen Vulkan timing. The submission measurement includes command recording and the fence wait. It cannot isolate GPU execution or presentation.
- Set `WEAVE_MIXED` to a local asset path for Weave's root tests. Record file size, cache state, CPU affinity and worker counts. The benchmark reads 4 KiB windows and computes checksums. A dispatched stream batch can deliver multiple events for one pump item.
