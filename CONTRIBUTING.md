# Contributing to Bifröst UI

## Report a bug

A small reproducer is enough to [open an issue](https://github.com/hectormiguel1/bifrost-ui/issues/new). Tell us what you expected, what happened, which revision you used, your OS and the output of `odin version`. Remove private data from examples and logs.

For focus or layout bugs, show the order of clicks and keystrokes. A short view and a screenshot at the affected display scale help. For a picker issue, mention the mode and listing backend. For viewport issues, include your GPU, driver and whether you use `Stage` or call `render` directly.

## Send a patch

Branch from `next` and open your pull request against `next`. We merge release changes into `main` by pull request. Discuss public API changes in an issue first. For a bug fix, add a test that fails on the old code. For documentation, check the links and run any examples you change.

We welcome AI-generated code, documentation and bug reports. If you submit a patch, you're responsible for it. Review the entire diff, run the tests yourself and be ready to explain your choices, including what happens on failure and who owns any new resources. We may review unverified patches more closely or decline them pending validation.

Open the pull request against `main`. Include the commands you ran, the results and anything you couldn't check.

## Testing

Use the [pinned Odin SDK](odin-version.txt). Set `ODIN` if the compiler is outside your path.

```sh
git submodule update --init --recursive
tools/verify.sh unit
```

Run `tools/verify.sh all` before submitting widget, memory, renderer or platform changes. It runs the unit tests, AddressSanitizer, Vulkan viewport tests and cross-target checks. Use `asan`, `gpu` or `platforms` to run one part.

If you're changing how a widget caches content, include a test that changes the data after a cache hit. For a speedup, compare `tools/verify.sh bench` on both revisions and check that the same rows are visible.
