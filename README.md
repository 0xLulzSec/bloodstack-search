# bloodstack-search

Full-text search in pure **Blood Lang**: an inverted index with BM25
ranking, prefix and fuzzy term expansion, exact-match filters, facet
counts, and JSON persistence. No dependencies and no FFI — the index
lives in memory, and a saved file rebuilds it exactly.

## Quick start

```blood
let idx = Index.new()
let _ = idx.add(doc("d1", "Search ranking notes",
        "BM25 ranking over an inverted index.")
    .with_field("kind", "notes").with_field("lang", "en"))
let _ = idx.add(doc("d2", "Cooking rice",
        "Rinse the rice and rest it after cooking.")
    .with_field("kind", "notes").with_field("lang", "en"))

let result = idx.search(query("ranking").facet("kind"))
// result.total == 1
// result.hits[0].id == "d1", with .score and .matched terms
// result.facets == [kind=notes count=1]
```

Run the bundled example and the test suite from the package root:

```bash
cd examples && blood run
blood test
```

To use the package from another Blood program, vendor this directory
and add it as a path dependency in `package.blood`, granting the
capabilities your program uses (`.Fs` for `save`/`load`, `.Stdio` and
`.Clock` only for the example entry point).

## Documents and fields

A `Document` has an `id`, a `title`, a `body`, and any number of
`Field` name/value pairs. Title tokens weigh 3, body and field-value
tokens weigh 1, and document length uses the same weights, so BM25
length normalization matches the frequencies it normalizes.

Field names may repeat to carry several values (tags, categories).
Field values are searchable text and also the values filters and
facets work on. Adding a document whose id already exists replaces
it; `remove(id)` rebuilds the postings from the remaining documents,
which keeps every statistic exact. An empty id is an error and leaves
the index unchanged.

## Tokenizer

`tokenize` lowercases ASCII letters and splits on anything that is not
a letter, digit, or non-ASCII byte. Non-ASCII text stays in tokens
byte for byte, so UTF-8 words index and search as whole tokens; case
folding is ASCII-only. A small English stopword list (`the`, `and`,
`of`, …) is dropped from documents and queries by default;
`Index.with_params(k1, b, false)` keeps every token. No stemming is
applied: `rank` and `ranking` are different terms until prefix
expansion connects them.

## Ranking

Scoring is BM25 with the non-negative idf variant:

```text
idf   = ln(1 + (N - df + 0.5) / (df + 0.5))
score = Σ weight · idf · tf · (k1 + 1) / (tf + k1 · (1 - b + b · dl / avgdl))
```

Defaults are `k1 = 1.2` and `b = 0.75`; both are settable per index
through `Index.with_params`. Hits order by score descending, then id
ascending, so equal scores page deterministically. Each hit reports
the index terms that matched it.

## Queries

`query(text)` builds a query; builder calls chain:

| Call | Effect |
| --- | --- |
| `.limit(n)` / `.offset(n)` | Page through hits (default limit 10; limit 0 returns counts and facets only). `total` always reports the full match count. |
| `.require_all(true)` | Every query term must match; otherwise any term ranks a document. |
| `.prefix(true)` | Terms of 2+ characters also match vocabulary terms they prefix, at weight 0.75, capped at 32 expansions per term. |
| `.fuzzy(n)` | Terms also match vocabulary within edit distance `n`, at weight `1 / (1 + distance)`, capped at 32 expansions per term. |
| `.filter(name, value)` | Exact field/value match; several filters combine with AND. Names and values compare case-insensitively for ASCII. |
| `.facet(name)` | Count values of `name` over the full matched set, before limit and offset. |

An empty query (or one made only of stopwords) browses: every
document passing the filters, score 0, in id order — the natural way
to drive facet-only navigation.

`idx.suggest(prefix, limit)` returns vocabulary terms with that
prefix, most frequent first, for search-as-you-type completion.
`idx.document_frequency(term)`, `doc_count()`, `term_count()`, and
`avg_doc_len()` expose the index statistics.

## Persistence

`idx.to_json()` / `Index.from_json(text)` and the file forms
`idx.save(path)` / `Index.load(path)` store the documents plus the
ranking parameters (`k1`, `b`, stopwords) under a format version.
Loading rebuilds the postings from the documents, so a stored file
can never disagree with the index built from it, and scores after a
round trip are identical. Malformed JSON, an unknown format version,
out-of-range parameters, empty ids, and duplicate ids are errors,
never silent defaults.

## Benchmark

`naive_search(docs, text, limit)` ships as the baseline: it scans and
re-tokenizes every document on each call, counts only the query
terms, and scores with the identical BM25 formula and weights. The
benchmark builds a deterministic corpus (fixed 41-word vocabulary,
seeded generator, 64 tokens per document) and runs the same 8
two-to-three-term queries through both paths, then checks that their
top-10 hits agree.

```bash
blood run --release -- bench
```

Measured on this development machine (shared, so timings move between
runs; two consecutive release runs):

| Run | Index build | Indexed, 200 queries | Naive scan, 200 queries | Ratio |
| --- | ---: | ---: | ---: | ---: |
| 1 | 96 ms | 89 ms | 13,905 ms | 156× |
| 2 | 107 ms | 210 ms | 15,805 ms | 75× |

Read the numbers with their context:

- The corpus has 1,000 documents and only 41 distinct terms, so
  almost every document matches every query. That is close to the
  worst case for an inverted index — postings are as long as they
  get — and the naive scan pays the same re-tokenization cost
  regardless of how many documents match. With rarer query terms the
  indexed side gets faster while the naive side does not.
- The naive baseline is deliberately a fair one: same tokenizer,
  same scoring, counting only query terms. It is not a strawman
  substring scan, and its top hits are verified equal to the
  index's on every benchmark query.
- Index build time is reported separately and is not included in
  the query timings; at roughly 100 ms for 1,000 documents it is
  recovered after the first few queries at these sizes.
- Absolute milliseconds will differ on other hardware; the shape —
  query cost following postings length instead of corpus size — is
  the point.

## Scope

The index is an in-memory structure for one process: documents are
held whole, removal rebuilds postings in time linear in the corpus,
and persistence is a single JSON document rather than an incremental
on-disk format. That fits catalogs, documentation sets, and embedded
search up to the size where holding the corpus in memory stops being
reasonable.

## License

MIT. See `LICENSE`.
