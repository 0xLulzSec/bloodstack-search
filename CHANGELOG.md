# Changelog

All notable changes to this package are documented in this file.
The format follows Keep a Changelog, and versions follow semantic versioning.

## [Unreleased]

- Library shape for registry listing (bloodbank): removed `entry` from the
  library manifest, declared `caps: []` (smallest true set; see manifest),
  moved the example program to the `examples/` workspace member, and pinned
  the toolchain in `workspace.blood`.

## [0.1.0] - 2026-12-31

### Added

- Inverted index over title, body, and field values, with title
  tokens weighted 3× and exact statistics on replace and remove.
- BM25 ranking (k1 = 1.2, b = 0.75 by default, both configurable)
  with a non-negative idf variant and deterministic tie-breaking.
- Tokenizer with ASCII case folding, UTF-8 tokens kept whole, and an
  optional English stopword list.
- Prefix expansion and edit-distance fuzzy expansion, each capped
  at 32 terms per query term with discounted weights.
- Exact-match filters combined with AND, facet counts over the full
  matched set, limit/offset paging, and empty-query browsing.
- Prefix suggestions ordered by document frequency.
- JSON persistence of documents and ranking parameters, rebuilding
  postings on load, with validation of version, parameters, and ids.
- A naive scan baseline with identical scoring, plus a deterministic
  benchmark comparing it against indexed search.

Tested with Blood toolchain 0.0.28.
