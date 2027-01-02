# Changelog

All notable changes to this package are documented in this file.
The format follows Keep a Changelog, and versions follow semantic versioning.

## [Unreleased]

### Added

- Segmented on-disk store (`DiskStore.create/open/commit/compact`):
  a manifest plus immutable, checksum-chained segment files;
  each commit appends one incremental segment and atomically swaps
  the manifest (the commit point), open verifies version, checksum,
  chain, sequence, bounds, and strict field shape fail-closed and
  replays, and a stale writer is refused instead of losing updates.
- Per-document authorization (`access`, `search_authorized`,
  `search_authorized_checked`, `suggest_authorized`,
  `doc_count_authorized`, `avg_doc_len_authorized`,
  `document_frequency_authorized`, `get_authorized`): `acl` allow,
  `acl_deny` deny-wins, no ACL means invisible, ACL values never
  indexed, ACL filter/facet oracles fail closed, statistics and
  expansion computed over visible documents only.
- Opt-in deterministic stemming (`Index.with_stemming`,
  `try_with_stemming`, `stem`, `naive_search_stemmed`): English
  Porter-inspired lite rule table, idempotent and bounded,
  non-ASCII/digit terms unchanged. Persistence format v3 records
  the stemming flag; checksummed v2 files still load unstemmed.
- `.github/CODEOWNERS` (`* @0xLulzSec`); SECURITY private contact
  is anonymous@rebirth666.com.
- Package version 0.2.0 (unreleased). Tested with Blood 0.0.29;
  the 0.1.0 honest-limits note below (in-memory-only persistence,
  caller-job authorization, no stemming) is superseded by this
  section. Remaining limits: search execution replays into memory
  (not a memory-mapped posting format), stemming is English-only,
  no CJK segmentation, checksums are not signatures, and
  authentication of principals is the caller's job.

## [0.1.2] - 2027-01-01

### Changed

- Workspace toolchain pin moved from Blood 0.0.28 to Blood 0.0.29; package patch version bumped for the 0.0.29 retest. SHA256SUMS regenerated (workflow file excluded; it is landed separately).

## [0.1.1] - 2027-01-01

### Added

- NOTICE file with copyright and license attribution, added after the v0.1.0 tag; patch release so the tagged tree carries it.


## [0.1.0] - 2027-01-01

- Tokenizer fail-closed (Gate3): the three token-flush sites no
  longer push an empty token when the token buffer fails UTF-8
  decoding (`to_str() ?? ""`); a malformed buffer is dropped
  instead, so no empty term can enter the vocabulary, postings,
  or query terms. Pinned by `negative: tokenize never yields
  an empty token`.

- Audit fixes: `suggest_scoped` no longer moves its borrowed
  scope parameter (`moved_read_param` failed `blood check` on
  the published tree; it now derives the scope key), and
  `search_scoped_checked` enforces `MAX_QUERY_TERMS` distinct
  terms exactly like `search_checked`. Tokenizer splitting/
  folding pinned by regression tests.

- Expansion overlap dedupe (scoring change): a vocabulary term
  reached from several query terms now scores once at the highest
  weight any query term gave it, instead of once per query term;
  `require_all` still credits every query term whose expansion
  set contains it. Queries with no overlap score identically.
- `edit_distance_bounded(a, b, cap)` added: `.Some(distance)` only
  within `MAX_EDIT_DISTANCE_INPUT_BYTES` (1024) per input and
  `cap`, `.None` otherwise, refusing oversized input before any
  quadratic table is built. `edit_distance` is unchanged (exact,
  unbounded — do not feed it untrusted strings).
- Signed persistence (opt-in): `to_json_signed` /
  `from_json_signed` and `save_signed` / `load_signed` wrap the
  v2 payload in an HMAC-SHA256 envelope (key at least
  `MIN_SIGNING_KEY_BYTES`, constant-time verify before parsing,
  strict inner load). A rewrite with a recomputed checksum, a
  wrong key, or a signed legacy v1 payload is refused.
- Priv-sealing (breaking): `Index` internal state (`docs`, `alive`,
  `scope_members`, `postings`, counters, indexes) is now `priv`
  (bare fields were effectively public); `k1`/`b`/`stopwords`
  stay explicit `pub` for compatibility as documented. New
  `ci-smoke.sh` with a consumer forge probe.

### Security

- Scoped fallback amplification (API4): the scoped work budget
  reset per query term per mode and every abort re-enumerated
  the scope's term entries, so a 32-term prefix+fuzzy query over
  another tenant's flooded neighbourhood paid up to 64 budgets
  plus 64 fallback recomputes (~3.0s/query measured against
  ~14ms/query tenant-only on an 8k-distinct-term scope). The
  fallback snapshot is now built once per search and shared by
  all terms/modes, later expansions skip the flooded walk after
  the first abort, fuzzy fallback walks a trie over the
  snapshot, and prefix fallback binary-searches it. Results
  remain bit-identical to a tenant-only index (negative test).

- **Breaking:** more than `MAX_FILTERS` filters now fails closed
  (empty result) in plain `search` / `search_scoped` instead of
  examining only the first `MAX_FILTERS` — clamping silently
  dropped restrictive filters and broadened the query, including
  a scope-conflicting filter placed past the cap. The `.filter`
  builder records overflow with one invalid marker filter
  (`filters.len()` becomes `MAX_FILTERS + 1`) instead of dropping
  the filter; checked forms already rejected over-cap input.
- **Breaking:** `Index.from_json` / `Index.load` now require the
  current checksummed v2 format by default; legacy v1 files (no
  checksum) load only through the new explicit opt-in
  `Index.from_json_legacy` / `Index.load_legacy` (migration path:
  read legacy, re-save as v2), so stripping the checksum cannot
  downgrade a default caller. `from_json_strict` / `load_strict`
  remain as explicit aliases. Unknown top-level fields (and
  escaped top-level keys) are now rejected in every load form,
  including the signed envelope: they sat outside the checksum.
- Unknown/duplicate fields at any level are now rejected in
  every load form, including document- and field-object extras
  and escaped nested keys inside a signed payload: they rode
  outside the checksum exactly like top-level extras (the
  decoder ignores them, canonical re-encoding drops them).
  Files the encoder wrote are unaffected.
- Scoped trie-walk cost isolation: scoped suggest/prefix/fuzzy
  walks carry a work budget of the scope's own term entries
  plus slack and recompute exactly from the scope's own terms
  past it, so another tenant flooding the prefix/edit
  neighbourhood with high-df terms can no longer set a scoped
  query's cost (previously the walk passed every flooded term).
  Results are bit-identical to a tenant-only index either way.
- Scoped cost isolation: scoped document-frequency counting and
  scoped scoring now walk the smaller of the term's posting list
  and the scope itself, instead of scanning the full posting list
  and skipping other tenants' postings. A term in 100k of another
  tenant's documents no longer sets this tenant's suggest /
  prefix / exact-search cost; scores and ranking are unchanged
  (bit-identical, test-verified against a tenant-only index).
  The remaining trie-walk exposure is closed by the scoped
  work budget above.
- **Breaking:** a query filter on the scope field naming any
  value other than the scope's now fails closed in
  `search_scoped` (and is an error in `search_scoped_checked`).
  Faceting on the scope field was already suppressed; filtering
  on it was a co-membership oracle revealing a multi-valued
  document's other tenants. Repeating the scope value itself
  stays harmless.
- **Breaking:** field values reject leading/trailing whitespace
  (a tenant value `"a "` no longer mints a lookalike tenant
  distinct from `"a"`), and document ids / field names reject
  U+FFFD, so a lone surrogate in crafted JSON cannot silently
  rename an identifier on load. Persisted files containing
  either now fail to load.

### Changed

- **Breaking:** fuzzy expansion and `edit_distance` count
  codepoints, not bytes: one substituted or missing Greek /
  Cyrillic letter is one edit, so non-ASCII fuzzy matches that
  byte distance priced at two now match at distance 1.
- **Breaking:** tokenizer/fold extended again — Latin
  Extended-A and Additional letters fold to their ASCII base in
  tokens (`Łódź` → `lodz`, `tiếng` → `tieng`, `ḍ` → `d`), `œ`/`ĳ`
  expand like other ligatures, Vietnamese uppercase folds
  (`Ạ` → `ạ`), and `fold_case` composes multi-mark decomposed
  sequences (e + circumflex + acute = `ế`, dot-below forms).
  Terms and field groupings change accordingly; persisted files
  rebuild from documents and re-index under the new folding.
- Token truncation at `MAX_TOKEN_BYTES` is now a true prefix:
  bytes after a codepoint that does not fit no longer splice
  into the remaining space and collide with a different term.
- `naive_search` skips documents the index would reject and
  keeps the last of duplicate ids, matching index semantics
  instead of returning hits the index could not contain.
- **Breaking:** scoped search now scores with scoped BM25
  statistics (document count, df, average length inside the scope
  only, maintained per field value), exactly as a per-tenant index
  would; scoped scores/ranking change whenever other tenants share
  the index, and can no longer be moved or probed through another
  tenant's corpus. `doc_count_scoped` / `avg_doc_len_scoped` added.
  Scoped browsing, suggest, and expansion use O(1) membership
  checks instead of re-folding candidate documents' fields; exact
  scoped expansion/suggestion may still walk past other tenants'
  terms in the neighborhood (hard cost isolation still needs one
  index per tenant).
- **Breaking:** prefix expansion cap is spent on the highest-df
  terms (ties lexicographic) and fuzzy cap on coverage
  `df/(1+distance)`, instead of lexicographically-first /
  nearest-first terms; a flood of one-document terms can no
  longer crowd a frequent term out. Matched-term order follows
  the new ranking.
- **Breaking:** facet output is truncated to `MAX_FACET_VALUES`
  (1000) after sorting; high-cardinality fields previously
  returned unbounded facet lists.
- **Breaking:** tokenizer/fold table extended (Latin Extended-B/
  Additional, Greek Extended, Cyrillic supplements, Georgian,
  Cherokee small, mathematical alphanumeric, letterlike symbols);
  combining vowel points (Hebrew/Arabic/Syriac/…), tag characters,
  and all format characters are dropped inside tokens; more
  symbol/emoji ranges separate tokens. `fold_case` composes
  decomposed sequences (Latin/Greek/Hangul), so composed and
  decomposed field values now match and group together. Ids and
  field names reject C1 controls and invisible format characters.
  Terms, field groupings, and some previously-accepted ids change
  accordingly; persisted files rebuild from documents and re-index
  under the new folding, but a file containing a now-rejected id
  or field name will fail to load.

- Candidate-sparse query path: scoring allocates and scans in
  proportion to the posting lists a query touches, never the
  document-slot count (tombstones included); matched terms are
  rebuilt for the returned page only instead of maintained per
  candidate. Scores, order, matched terms, and facets are unchanged
  (test-verified against a fresh build after churn).
- Tokenizer case-folds Latin Extended-A, Greek, Cyrillic, Armenian,
  and fullwidth forms plus specials (ß/ẞ to ss, İ, final sigma,
  ligatures, Kelvin/Angstrom/Ohm); drops the full format-character
  set (bidi controls, word joiner, soft hyphen, variation
  selectors) inside tokens; and treats non-ASCII punctuation and
  emoji as separators. Field names/values (filters, facets, scope,
  `field_values`) compare with the new public `fold_case` instead
  of ASCII-only lowering: accents must match, case may differ.
  Terms and field groupings for previously unfolded scripts change
  accordingly; persisted files rebuild from documents, so they load
  unchanged and re-index under the new folding.

- Vocabulary trie: prefix expansion, fuzzy expansion (Levenshtein
  row over the trie with row-minimum pruning), and suggestions
  (subtree max-df pruning, bounded top-k) walk only the relevant
  trie neighborhood instead of scanning the whole vocabulary.
  Scoped suggestions count from candidate postings, not all
  documents.
- Incremental `remove`/replace: documents record their posting
  positions, so removal swap-removes exactly its own postings,
  prunes dead trie nodes, clears the stored document, and reuses
  the slot — cost proportional to the document, not the corpus.
  `add_all` applies directly after its atomic pre-check instead of
  rebuilding the existing corpus. Posting lists are appended and
  read in place, never cloned per add/search.


### Security

- Compute quotas for untrusted input (public `MAX_*` constants):
  query bytes/terms, filters, facet fields, limit, fuzzy distance
  (max 2), suggestion limit, document/index sizes. `search` clamps
  deterministically and fails closed on invalid or over-cap
  filter lists;
  `search_checked` rejects over-limit queries. Prefix/fuzzy/suggest
  keep only bounded top-k candidates and fuzzy distance is capped.
- `search_scoped` / `suggest_scoped` force a tenant/ACL filter the
  query cannot remove, covering empty-query browsing, facets, and
  the suggestion vocabulary oracle.
- Ranking parameters are validated finite/in-range (`try_with_params`
  strict, `with_params` defaults); mutating public `k1`/`b`/
  `stopwords` after construction cannot poison scores or desync
  stopwords from postings.
- `add_all` is atomic; document validation (id whitespace/control/
  length, field name/value, size caps) runs before any mutation, so
  rejected replacements keep the previous version.
- Facets count documents (not occurrences), deduplicate facet
  fields, and group values case-insensitively like filters.
- Persistence format v2 adds a BLAKE3 payload checksum; `save` is
  atomic and `load`/`from_json` are byte-bounded. Legacy v1 files
  load only through the explicit legacy opt-in, under full
  validation (see Security above).
- Tokenizer folds Latin-1 letters to ASCII base and drops combining
  diacritics/zero-width characters, so composed, decomposed, and
  disguised spellings share a term; tokens truncate at 128 bytes.
- `search_scoped_checked` now rejects over-limit distinct-term
  counts like `search_checked` (it previously clamped silently).
  `Index.from_json_strict` / `load_strict` refuse legacy v1 files,
  closing the checksum-stripping downgrade for callers who require
  integrity; payload validation (duplicates, spoof ids, aggregate
  size) runs before any indexing.
- Scoped prefix/fuzzy expansion spends its cap on in-scope terms
  only (another tenant's vocabulary could previously crowd a scoped
  search out of its own documents), faceting on the scope field is
  suppressed scoped, and `document_frequency_scoped` closes the
  global-frequency oracle for tenant-facing code. Plain `search`
  examines only the first `MAX_FACET_FIELDS` facet fields, so a
  directly-mutated query cannot drive unbounded facet work.


- Library shape for registry listing (bloodbank): removed `entry` from the
  library manifest, declared `caps: []` (smallest true set; see manifest),
  moved the example program to the `examples/` workspace member, and pinned
  the toolchain in `workspace.blood`.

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

### Honest limits

- An in-memory, single-process index: documents are held whole
  and persistence is a single JSON document, not an incremental
  on-disk format, so it fits only up to the corpus size where
  holding it in memory stays reasonable. The index has no
  authorization of its own — tenant filtering is the caller's
  job and must be applied before results, facets, or counts are
  shown. No stemming and no CJK segmentation; `edit_distance`
  is exact and quadratic with no input bound (use the bounded
  form for untrusted strings). Nothing here is audited or
  certified.

Tested with Blood toolchain 0.0.28.
