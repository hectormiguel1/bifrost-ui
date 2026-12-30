# Bifröst UI source graphs

Snapshot of [`a703a3bc`](https://github.com/hectormiguel1/bifrost-ui/tree/a703a3bc15a9fa5edfb16ff1bab072af8d7d344c). Includes the pinned Bifröst source at `dfca4cd`.

Download an HTML file and open it locally. Both viewers work offline.

- [Source graph](graph.html) includes all 31,672 indexed nodes and 46,099 edges in 239 files. Search by symbol or filter by source group.
- [Semantic graph](semantic.html) connects 59 concepts through 72 relationships. Select a node or arrow to see the source line behind each interpretation.

Query the snapshots from the repository root with Graphify.

```sh
graphify query "tree_prefix file_icon" --graph graphs/graph.json
graphify query "Virtual rows" --graph graphs/semantic.json
```

The local post-commit hook updates the working index in `graphify-out/`. These snapshots stay at the revision above until republished. Keep memories and reflections local.

See [NOTICE](NOTICE) for the viewer licenses.
