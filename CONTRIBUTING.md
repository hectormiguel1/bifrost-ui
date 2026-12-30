# Contributing to Bifröst UI

## Report a bug

A small reproducer is enough to [open an issue](https://github.com/hectormiguel1/bifrost-ui/issues/new). Tell us what you expected, what happened, which revision you used, your OS and the output of `odin version`. Remove private data from examples and logs.

For focus or layout bugs, show the order of clicks and keystrokes. A short view and a screenshot at the affected display scale help. For a picker issue, mention the mode and listing backend. For gallery issues, include the page and theme. For a browser report, include the browser version and the rendering backend shown in the gallery header. For viewport issues, include your GPU, driver and whether you use `Stage` or call `render` directly.

## Send a patch

Start a focused branch such as `feat/my-change` from the latest `next`. Open your pull request against `next`, including for fixes and documentation. Discuss public API changes in an issue first. For a bug fix, add a test that fails on the old code. For documentation, check the links and run any examples you change.

We welcome AI-generated code, documentation and bug reports. If you submit a patch, you're responsible for it. Review the entire diff, run the tests yourself and be ready to explain your choices, including what happens on failure and who owns any new resources. We may review unverified patches more closely or decline them pending validation.

Include the commands you ran, the results and anything you couldn't check in the pull request.

## Releases

`next` stages the next release. Both `next` and `main` require pull requests, including for administrators.

1. Once the release changes land on `next`, branch from it and open a version bump PR against `next`. Update [CHANGELOG.md](CHANGELOG.md) with the version, date and release notes.
2. After the bump merges, verify the exact `next` commit and open the release PR from `next` to `main`. Repeat verification if the head changes.
3. Use a merge commit for the release so `main` retains the history of `next`. Keep `next` for the following release.

## Where to put a widget

Start with the [widget families](README.md#widgets). Keep the implementation and its input tests together. A widget can use a lower-level package directly. Importing the root `ui` package from a family would create a cycle.

For a new public control, export its name and option types in [aliases.odin](aliases.odin) so existing applications can use it through `ui`. Put tests that need several families at the root.

## Testing

Use the [pinned Odin SDK](odin-version.txt). Set `ODIN` if the compiler is outside your path.

```sh
git submodule update --init --recursive
tools/verify.sh unit
```

Run `tools/verify.sh all` before submitting widget, memory, renderer or platform changes. It runs the unit tests, AddressSanitizer, Vulkan viewport tests and cross-target checks. Use `asan`, `gpu` or `platforms` to run one part.

The native suite imports [the widget families, picker and viewport](tests/all.odin). It does not exercise the gallery. For [gallery changes](README.md#widget-gallery), check `examples/gallery` with `-collection:bifrost=vendor/bifrost` and run `tools/web.sh check`. Regenerate browser assets with `tools/web.sh build` before running `node tools/test-web.mjs` against changed Odin views. Check the affected controls in a browser as well.

If you're changing how a widget caches content, include a test that changes the data after a cache hit. For a speedup, compare `tools/verify.sh bench` on both revisions and check that the same rows are visible.
