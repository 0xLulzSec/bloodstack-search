# Example

`main.blood` in the package root is the runnable example. It indexes
a five-document catalog in English and Indonesian, then runs an exact
search with facets, a require-all search, prefix and fuzzy searches,
a filtered search, prefix suggestions, paging, a JSON round trip,
per-document authorized search (public vs unauthorized principal),
a stemming search,
and saving then loading the index file (`bloodstack-search-index.json`
in the working directory).

Run it from the package root:

```bash
cd examples && blood run
```

Expected output:

```text
documents=5 terms=47
blood: total=2
  d1 score=1.4871579726431332 Blood language guide
  d3 score=1.4595953248799782 Panduan bahasa Blood
  facet kind=guide count=2
  facet lang=en count=1
  facet lang=id count=1
inverted index: total=2
  d5 score=2.477570380466223 Index persistence
  d2 score=1.6552533623580508 Search ranking notes
prefix rank: total=1
  d2 score=1.7175228240603908 Search ranking notes
fuzzy serch: total=1
  d2 score=1.0572192113438803 Search ranking notes
guide + blood: total=2
  d1 score=1.4871579726431332 Blood language guide
  d3 score=1.4595953248799782 Panduan bahasa Blood
suggest rank: ranking
blood page 2: total=2
  d3 score=1.4595953248799782 Panduan bahasa Blood
after json round trip: total=2
  d1 score=1.4871579726431332 Blood language guide
  d3 score=1.4595953248799782 Panduan bahasa Blood
authorized public blood: total=1
  d1 score=0.48684658414916765 Blood language guide
authorized mallory blood: total=0
stemming rank: total=1
  s1 score=0.48684658414916765 Ranking notes
loaded from file: documents=5 d1=Blood language guide
```

The same entry point runs the benchmark against the naive scan
baseline when passed `bench`:

```bash
blood run --release -- bench
```

And `bench-vocab` runs the vocabulary-scale benchmark (~80k distinct
terms): rare-neighborhood suggest/prefix/fuzzy rounds and
remove/re-add cycles of one 400-term document, the two costs that
must follow the trie neighborhood / the document rather than the
vocabulary / corpus:

```bash
blood run --release -- bench-vocab
```
