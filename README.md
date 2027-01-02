# bloodstack-search

Full-text search in pure **Blood Lang**: an inverted index with BM25
ranking, prefix and fuzzy term expansion, exact-match filters, facet
counts, optional deterministic stemming, per-document authorization,
JSON persistence, and a segmented on-disk store with incremental
commits. No dependencies and no FFI.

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

The latest release is v0.1.2; this tree is the unreleased 0.2.0
development version. Clone the repository next to your project and
vendor it as a path dependency in `package.blood`:

```blood
Dep { name: "bloodstack_search", source: .Path { path: "../bloodstack-search" }, caps: [] }
```

Path dependencies must be workspace members: put a `workspace.blood`
at the common ancestor of your project and the clone, declaring both
(a bare `../bloodstack-search` path dependency without it is refused by the
toolchain):

```blood
Workspace {
    members: ["app", "bloodstack-search"]
    toolchain: "0.0.29"
}
```

That is, `app/` (your project; replace `app` with its directory name)
sits next to `bloodstack-search/` under that ancestor, and the `Dep` above goes in
`app/package.blood`. If your layout differs, adjust the member names
and the `Dep` path together so both still resolve to workspace members.

The package itself declares no capabilities; your root program grants what it uses (`.Fs` for `save`/`load`, `.Stdio` and `.Clock` only for the example entry point).

## Documents and fields

A `Document` has an `id`, a `title`, a `body`, and any number of
`Field` name/value pairs. Title tokens weigh 3, body and field-value
tokens weigh 1, and document length uses the same weights, so BM25
length normalization matches the frequencies it normalizes.

Field names may repeat to carry several values (tags, categories).
Field values are searchable text and also the values filters and
facets work on. Adding a document whose id already exists replaces
it; `remove(id)` is incremental — each document records where its
postings sit, so removal swap-removes exactly those postings, drops
terms whose document frequency reaches zero, and frees the document
slot for reuse. Its cost is proportional to the removed document,
not the corpus, and every statistic stays exact (an incrementally
maintained index is test-verified identical to a fresh build of the
same documents, scores included).

Documents are validated before any mutation, so a rejected add —
including a rejected replacement — leaves the index unchanged, and
`add_all` is atomic (a failing batch changes nothing; duplicate ids
in a batch keep last-wins replace semantics). Ids must be non-empty
with no leading/trailing whitespace or control characters (max 256
bytes); field names must be non-empty and field values non-blank,
and neither ids, names, nor values may carry leading/trailing
whitespace (a tenant value of `"a "` must not be a lookalike
tenant distinct from `"a"`). Ids and field names reject control
(including C1), invisible format characters (bidi controls,
zero-width, tags, variation selectors), and U+FFFD (what a lone
surrogate in crafted JSON decodes to), which would otherwise mint
visually identical or silently renamed duplicates.
Size caps (`MAX_DOCS` 100,000, `MAX_DOCUMENT_BYTES` 1 MiB,
`MAX_FIELDS_PER_DOCUMENT` 64, and per-part caps) are public constants;
`validate_document` exposes the same check.

## Tokenizer

`tokenize` case-folds a bounded set of scripts (ASCII, Latin-1,
Latin Extended-A/B and Additional, Greek and Greek Extended,
Cyrillic and supplements, Armenian, Georgian, Cherokee small
letters, fullwidth forms, mathematical alphanumeric styles
(`𝐬𝐞𝐚𝐫𝐜𝐡` → `search`), letterlike symbols, and specials such as
`ß` → `ss`, `İ` → `i`, final sigma, and ligatures; `fold_case`
exposes that folding and also composes decomposed sequences, so
composed and decomposed field values compare equal, including
multi-mark Vietnamese sequences), folds Latin-1, Latin
Extended-A/Additional, and Greek tonos letters to their base
(`café` → `cafe`, `Łódź` → `lodz`, `tiếng` → `tieng`,
`άλφα` → `αλφα`), drops combining diacritics, Hebrew/Arabic-style
vowel points, and every format character (zero-width, bidi
controls including RTL override, word joiner, soft hyphen,
variation selectors, tag characters) inside tokens — so composed,
decomposed, and invisibly disguised spellings are one term — and
splits on anything that is not a letter or digit, including
non-ASCII punctuation, symbols, and emoji/ZWJ sequences
(`hello—world` and `hello👩‍💻world` are two terms). Combining marks
that carry vowels in Indic/Thai/Tibetan/Myanmar/Khmer scripts are
kept, not dropped. Scripts outside the fold table stay in tokens byte for
byte, identically in documents and queries, so matching there is
exact rather than approximate; there is no CJK segmentation.
Tokens truncate at `MAX_TOKEN_BYTES` (128) output bytes,
identically for documents and queries; truncation is a true
prefix of the folded form — bytes after a codepoint that does
not fit never splice into the remaining space. Fuzzy expansion
and `edit_distance` count codepoints, not bytes, so one
substituted Greek or Cyrillic letter is one edit. `edit_distance`
itself is exact and quadratic with no input bound; for untrusted
strings use `edit_distance_bounded(a, b, cap)`, which returns
`.Some(distance)` only when both inputs fit
`MAX_EDIT_DISTANCE_INPUT_BYTES` (1024) and the distance is at most
`cap`, and `.None` otherwise, refusing oversized input before any
table is built. A small English
stopword list (`the`, `and`, `of`, …) is dropped from documents and
queries by default; `Index.with_params(k1, b, false)` keeps every
token. Stemming is opt-in per index:
`Index.with_stemming(k1, b, stopwords, true)` stems documents and
queries on both sides with `stem()`, a deterministic English
Porter-inspired lite stemmer (pure function, no dictionary or
locale; `ranking`/`rankings`/`ranked` conflate to `rank`,
`studies`/`study` to `studi`, protected `class`/`status`/`analysis`
stay whole, and terms with digits or non-ASCII letters are returned
unchanged rather than mangled). The default index does not stem:
`rank` and `ranking` are different terms until prefix expansion
connects them. The stemming choice is recorded in persistence
format v3 and in the disk-store manifest, so a reopened index stems
exactly as it was built; toggling the public field after
construction cannot desync queries from postings.

## Ranking

Scoring is BM25 with the non-negative idf variant:

```text
idf   = ln(1 + (N - df + 0.5) / (df + 0.5))
score = Σ weight · idf · tf · (k1 + 1) / (tf + k1 · (1 - b + b · dl / avgdl))
```

Defaults are `k1 = 1.2` and `b = 0.75`; both are settable per index
through `Index.with_params` (invalid values — NaN, infinite, `k1`
outside (0, 10], `b` outside [0, 1] — fall back to defaults;
`Index.try_with_params` rejects them instead). Search always uses
the validated effective parameters (`k1_value()` / `b_value()` /
`stopwords_enabled()`), so mutating the public fields afterwards
cannot poison scores or desync stopwords from the postings. Hits
order by score descending, then id ascending, so equal scores page
deterministically. Each hit reports the index terms that matched it.

## Queries

`query(text)` builds a query; builder calls chain:

| Call | Effect |
| --- | --- |
| `.limit(n)` / `.offset(n)` | Page through hits (default limit 10, clamped to `MAX_LIMIT` 1000; limit 0 returns counts and facets only). `total` always reports the full match count. |
| `.require_all(true)` | Every query term must match; otherwise any term ranks a document. |
| `.prefix(true)` | Terms of 2+ characters also match vocabulary terms they prefix, at weight 0.75, capped at the 32 highest-df expansions per term (ties lexicographic), so one-document terms cannot crowd out a frequent term. |
| `.fuzzy(n)` | Terms also match vocabulary within edit distance `n` (clamped to `MAX_FUZZY` 2), at weight `1 / (1 + distance)`, capped at 32 expansions per term ranked by coverage `df/(1+distance)`. |
| `.filter(name, value)` | Exact field/value match; several filters combine with AND. Names and values compare case-folded (`fold_case`): accents and format characters must match exactly, only case and composed/decomposed spelling may differ (`CAFÉ` = `café` = `cafe` + combining acute, `STRASSE` = `straße`, but `cafe` ≠ `café`). |
| `.facet(name)` | Count documents per value of `name` over the full matched set, before limit and offset. Fields deduplicate and values group case-folded (first-seen casing is shown); a value repeated in one document counts once. The returned list is truncated to `MAX_FACET_VALUES` (1000) after sorting by count descending, then field/value ascending. |

An empty query (or one made only of stopwords) browses: every
document passing the filters, score 0, in id order — the natural way
to drive facet-only navigation.

Compute is quota-bounded for untrusted input: query bytes/terms,
filters, facet fields, limit, and fuzzy distance are capped by the
public `MAX_*` constants. Plain `search` clamps deterministically —
only the first `MAX_FACET_FIELDS` facet fields are examined,
however the `Query` was built — with one fail-closed exception:
more than `MAX_FILTERS` filters returns an empty result, because
examining only the first `MAX_FILTERS` would silently drop a
restrictive filter and broaden the query (an ACL filter appended
after attacker-supplied ones must never vanish; the `.filter`
builder records overflow with an invalid marker filter instead of
dropping it). An invalid filter likewise fails closed rather than
being ignored. `search_checked`, `search_scoped_checked`, and
`validate_query` reject over-limit input (including distinct-term
count) with an error instead. There is no query language:
text is tokenized (`tenant:b`, `OR`, `secr*`, `-secret` are literal
terms, never operators) and filters are structured exact matches,
so there is nothing to inject into. Expansion work is bounded by
construction: at most `MAX_QUERY_TERMS` × (1 + 32 prefix + 32
fuzzy) expansion terms per query, each scanning its own posting
list; a vocabulary term reached from several query terms (exact
for one, prefix/fuzzy for another) scores once, at the highest
weight any query term gave it, so overlapping expansions cannot
multiply one term's contribution — while `require_all` still
credits every query term whose expansion set contains it.
Scoring arrays are candidate-sparse —
a query allocates and scans in proportion to the posting lists it
touches, never the document-slot count (tombstones included) — and
matched terms are rebuilt for the returned page only, so
expansion-heavy queries are not quadratic in matched terms.

The vocabulary lives in a byte trie (children sorted, each node
carrying the largest document frequency in its subtree), so no
expansion ever scans the vocabulary: prefix expansion and
suggestions walk the prefix subtree retaining a bounded df-ranked
top-k and prune subtrees whose maximum df cannot displace the
worst retained entry; fuzzy expansion runs the Levenshtein row
down the trie and prunes branches whose row minimum exceeds the
edit cap or whose best reachable coverage score cannot enter the
top-32. Work is therefore proportional to the matches under the
prefix / in the edit neighborhood in the worst case — exact df
ranking cannot promise less without a per-node top-k cache — and
typically far less once frequent terms fill the cap. Scoped
counts and scoped scoring walk the smaller of the candidate
term's posting list and the scope itself (binary-searching each
member's terms when the scope is smaller), so another tenant's
share of a posting list never sets this tenant's query cost;
other tenants' documents are never scanned or re-folded. A scoped
trie walk also carries a work budget of the scope's own term
entries plus slack: past it, expansion recomputes exactly from
the scope's own terms instead of walking further through other
tenants' prefix/edit neighbourhood, so a flooded neighbourhood
cannot set a scoped query's cost beyond roughly the scope's own
corpus size. That bound holds for the whole query, not per term:
the fallback snapshot of the scope's distinct terms is built at
most once per search and shared by all `MAX_QUERY_TERMS` terms in
both prefix and fuzzy modes (fuzzy fallback walks a trie over the
snapshot), and after the first budget abort later expansions skip
the shared-trie walk entirely instead of each paying a fresh
flooded walk plus a fresh fallback recompute.

Per-document authorization is built in. A document names its
readers in `acl` fields and explicit denials in `acl_deny` fields;
`idx.search_authorized(access(["alice", "team-eng"]), query)`,
`suggest_authorized`, `doc_count_authorized`,
`avg_doc_len_authorized`, `document_frequency_authorized`, and
`get_authorized` enforce it fail-closed: a document is visible only
when an `acl` value names one of the context principals and no
`acl_deny` value does (deny wins), a document with no `acl` field is
visible to nobody through the authorized forms, and public documents
must say `acl = "public"` and be served only to a context that
deliberately includes `PUBLIC_PRINCIPAL`. Hits, totals, facets,
suggestions, prefix/fuzzy expansion, and BM25 statistics are computed
over visible documents only — exactly as in an index of those
documents alone — ACL values are never indexed as terms, query
filters or facets on ACL fields fail closed (co-membership oracle),
an empty/invalid/oversized principal set authorizes nothing, and a
denied document is indistinguishable from a missing one in
`get_authorized`. Authentication (proving the caller is those
principals) remains the caller's job; never serve plain `search`
output to a principal without this gate or an equivalent scope.
For single-tenant-field data, scoped search remains available: use
`idx.search_scoped(field("tenant", id), query)`,
`idx.suggest_scoped(field("tenant", id), prefix, limit)`,
`idx.document_frequency_scoped(field("tenant", id), term)`,
`idx.doc_count_scoped(...)`, and `idx.avg_doc_len_scoped(...)`: the
scope filter is forced ahead of the query's own filters and cannot
be removed by it, so browsing, facets, hits, suggestions, and
prefix/fuzzy expansion stay inside the tenant — expansion caps are
spent on in-scope terms only, so another tenant's vocabulary cannot
crowd a scoped search out of its own documents or be probed by that
crowding, faceting on the scope field itself is suppressed, and
a query filter on the scope field naming any other value fails
closed, so multi-valued documents cannot reveal their other
scope values through either path (an invalid scope returns
nothing). BM25 statistics are scoped too:
document count, document frequencies, and average length are
computed inside the scope only (maintained incrementally per
field value), so scoped scores, ranking, totals, facets, and
suggestions are exactly what an index of that tenant alone would
produce — another tenant's corpus cannot move them or be probed
through them. Authorized expansion/suggestion builds its
vocabulary snapshot from visible documents only, so its cost
follows the authorized corpus; scoped trie walks carry the work
budget described above and fall back to the scope's own terms.
`document_frequency`, `doc_count`, `term_count`, and
`avg_doc_len` are global statistics — never expose them to a
tenant or principal; use the `_scoped` or `_authorized` forms.
Do not index secret fields — field values (other than the reserved
`acl`/`acl_deny`, which are never indexed) are searchable and
facetable.

`idx.suggest(prefix, limit)` returns vocabulary terms with that
prefix, most frequent first (limit clamped to `MAX_SUGGEST_LIMIT`),
for search-as-you-type completion. `idx.document_frequency(term)`,
`doc_count()`, `term_count()`, and `avg_doc_len()` expose the index
statistics.

## Persistence

`idx.to_json()` / `Index.from_json(text)` and the file forms
`idx.save(path)` / `Index.load(path)` store the documents plus the
ranking parameters (`k1`, `b`, stopwords, stemming) under format
version 3, with a BLAKE3 checksum over the canonical payload.
Checksummed version 2 files still load (stemming off); flipping
the stemming flag or renumbering the version breaks the checksum,
so a stemming index cannot be silently downgraded. Loading rebuilds
the postings from the documents, so a stored file can never disagree
with the index built from it, and scores after a round trip are
identical. Malformed JSON, an unknown format version, a checksum
mismatch, out-of-range parameters, invalid/duplicate ids, and input
over `MAX_INDEX_JSON_BYTES` (64 MiB) are errors, never silent
defaults. `save` writes atomically (a crash cannot truncate a good
index) and `load` reads with the same byte bound. Unknown or
duplicate fields at any level (top, document, or field object)
and escaped keys are rejected in every load form — the checksum
covers the canonical payload, so a field outside it must not ride
along unexamined. Legacy version 1 files without a checksum are
refused by `from_json`/`load` (and the `from_json_strict` /
`load_strict` aliases), so stripping the checksum and renumbering
the version cannot downgrade a default caller; they load only
through the explicit migration opt-in `Index.from_json_legacy` /
`Index.load_legacy`, under the same validation (duplicate/
spoof-format ids, oversized documents, and aggregate size are
rejected before anything is indexed) — never use the legacy forms
on untrusted files. The document-count bound is checked after
JSON decoding, so the 64 MiB input bound is what limits decode
expansion of a crafted file. The
checksum detects corruption and casual tampering, not a determined
rewrite: anyone who can edit the file can recompute it. When the
file crosses a trust boundary, opt in to signed persistence —
`idx.to_json_signed(key)` / `Index.from_json_signed(text, key)`
(and `save_signed` / `load_signed`) wrap the exact payload in
an HMAC-SHA256 envelope under a caller-supplied key of at least
`MIN_SIGNING_KEY_BYTES` (32) bytes of CSPRNG material.
Verification pins the envelope version and algorithm, compares
the MAC in constant time before parsing, and then loads through
the strict path, so a payload rewritten with a fresh checksum,
a wrong key, or a legacy v1 payload inside the envelope is
refused. HMAC is symmetric — every verifier can also sign — so
keep the key in a secret store and do not reuse it elsewhere.
Either way the file contains every document in full, so treat it
as sensitive data.

### Segmented on-disk store

`DiskStore` is the durable, incremental form: a directory holding a
`MANIFEST` plus immutable segment files (`seg-<seq>.json`).

```blood
let store = DiskStore.create("index-store", 1.2, 0.75, true, true)?
let _ = store.add(doc("a", "Ranking", "ranked results")
    .with_field("acl", "alice"))
let _ = store.commit()?          // one new segment, manifest swap
let back = DiskStore.open("index-store")?   // verify + replay
let _ = back.search_authorized(access(["alice"]), query("rank"))
let _ = back.compact()?         // one snapshot segment
```

Each commit appends exactly one segment carrying only the
operations since the last commit (add/remove/clear, in order) and
then atomically replaces the manifest; the manifest replacement is
the commit point, so a crash before it leaves an unreferenced
orphan segment that open ignores and the next commit overwrites.
`compact()` rewrites the live documents as one snapshot segment.
Open verifies fail-closed: manifest and segment format versions
and BLAKE3 checksums, the segment checksum chain, exact
`seg-<seq>.json` names with strictly increasing sequence, bounded
segment count/operations/bytes, no unknown or duplicate JSON
fields at any level, and every operation replaying cleanly — a
missing, truncated, reordered, or rewritten segment is an error,
never a partial index. Commit and compact re-read the manifest
under a directory lock and refuse when the store moved since open
(no lost update between writers). `create` refuses a non-empty
directory and `open` refuses a missing manifest, so the two
intents never blur. Checksums detect corruption and casual
tampering, not a determined rewrite with recomputed checksums;
segment files contain every document in full, so treat the
directory as sensitive data.

## Benchmark

`naive_search(docs, text, limit)` ships as the baseline: it scans and
re-tokenizes every document on each call, counts only the query
terms, and scores with the identical BM25 formula and weights.
Documents the index would reject are skipped and duplicate ids
keep the last version, so the baseline never returns hits the
index could not contain. The
benchmark builds a deterministic corpus (fixed 41-word vocabulary,
seeded generator, 64 tokens per document) and runs the same 8
two-to-three-term queries through both paths, then checks that their
top-10 hits agree.

```bash
blood run --release -- bench
```

Preliminary, single shared development machine (timings move between
runs; two consecutive release runs, no median or second-machine
reproduction — do not quote as a headline figure):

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

A second benchmark covers the vocabulary-scale costs:

```bash
blood run --release -- bench-vocab
```

It builds 201 documents with 80,004 distinct terms (200 documents of
400 unique terms each sharing one common term, plus a rare
`zzrare…` neighborhood), then runs 200 rounds of
suggest + prefix search + fuzzy search against that rare
neighborhood and 200 remove/re-add cycles of one 400-term document.
Preliminary, same shared development machine (two runs;
timings move with machine load; not a headline figure): build 0.77–1.16 s including
corpus string generation, the 800 expansion operations 14–32 ms
total, and the 200 remove/re-add cycles 0.89–1.41 s. The shape is the point: expansion cost
follows the trie neighborhood and removal cost follows the
document, where the pre-trie design scanned all 80k vocabulary
terms per expansion and rebuilt all 201 documents per removal.
The test suite carries the same scenario as a perf test with
generous absolute bounds, so a regression to vocabulary/corpus
scans fails tests rather than merely slowing a benchmark.

## Scope

Search execution is in-memory for one process: documents are held
whole (bounded by `MAX_DOCS`), removal and replacement are
incremental (proportional to the document, with slot and trie-node
reuse under churn), and `DiskStore` provides durable incremental
persistence whose segments are verified and replayed into memory at
open — it is not a memory-mapped posting format, so the corpus
still has to fit in memory while serving. Stemming is English-only
and there is no CJK segmentation; scripts outside the fold table
match exactly. The `MAX_*` quotas bound untrusted documents and
queries within that model.

## License

MIT. See `LICENSE`.
