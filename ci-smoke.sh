#!/usr/bin/env bash
# CI smoke for bloodstack-search: package suite executed for real
# (verdict cache bypassed), plus a negative compile probe proving
# Index scope/tombstone state is not forgeable from a consumer namespace
# (bare fields were effectively public in Blood 0.0.28).
set -u
export PATH="$HOME/.blood/bin:$PATH"
BLOOD_BIN="${BLOOD_BIN:-blood}"
cd "$(dirname "$0")" || exit 1
TMP="$(mktemp -d /tmp/bloodstack-search-smoke.XXXXXX)"
trap 'rm -rf "$TMP"' EXIT
fails=0

BLOOD_NO_VERDICT_CACHE=1 BLOOD_JOBS=1 timeout 600 "$BLOOD_BIN" test > "$TMP/suite.txt" 2>&1
rc=$?
[ "$rc" -eq 0 ] || { echo "SMOKE FAIL: blood test exit $rc"; cat "$TMP/suite.txt"; fails=$((fails+1)); }
grep -Eq "executed=[1-9][0-9]* passed=[1-9][0-9]* failed=0 skipped=0 refused=0" "$TMP/suite.txt" \
  || { echo "SMOKE FAIL: blood test did not execute cleanly"; cat "$TMP/suite.txt"; fails=$((fails+1)); }

mkdir -p "$TMP/ws/consumer"
cp -r "$PWD" "$TMP/ws/bloodstack-search"
cat > "$TMP/ws/workspace.blood" <<'EOF'
Workspace {
    members: ["consumer", "bloodstack-search"]
    toolchain: "0.0.29"
}
EOF
cat > "$TMP/ws/consumer/package.blood" <<'EOF'
Package {
    name: "search_consumer"
    version: "0.1.0"
    entry: "app.main"
    caps: [.Stdio]
    deps: [
        Dep { name: "bloodstack_search", source: .Path { path: "../bloodstack-search" }, caps: [] }
    ]
}
EOF
# Positive consumer: getters and reads still work.
cat > "$TMP/ws/consumer/main.blood" <<'EOF'
namespace app

pub fn main() -> u8 needs { std.sys.Stdio } fails { std.sys.IoError } {
    let idx = bloodstack_search.Index.new()
    let _ = idx.add(bloodstack_search.doc("a", "delta", "one").with_field("tenant", "a"))
    if idx.doc_count() != 1 { return 1 }
    if idx.doc_count_scoped(bloodstack_search.field("tenant", "a")) != 1 { return 2 }
    if !idx.remove("a") { return 3 }
    if idx.doc_count() != 0 || idx.contains("a") { return 4 }
    0
}
EOF
(cd "$TMP/ws/consumer" && timeout 300 "$BLOOD_BIN" run) > "$TMP/consumer.txt" 2>&1
rc=$?
[ "$rc" -eq 0 ] || { echo "SMOKE FAIL: consumer exit $rc"; cat "$TMP/consumer.txt"; fails=$((fails+1)); }

# Negative probe: rewriting the cursor from a consumer namespace
# must not compile.
cat > "$TMP/ws/consumer/main.blood" <<'EOF'
namespace app

pub fn main() -> u8 needs { std.sys.Stdio } fails { std.sys.IoError } {
    let idx = bloodstack_search.Index.new()
    idx.live_docs = 999
    idx.doc_count().to_u8()
}
EOF
(cd "$TMP/ws/consumer" && timeout 300 "$BLOOD_BIN" run) > "$TMP/forge.txt" 2>&1
rc=$?
[ "$rc" -ne 0 ] || { echo "SMOKE FAIL: consumer could forge index scope membership"; cat "$TMP/forge.txt"; fails=$((fails+1)); }
grep -qi "live_docs" "$TMP/forge.txt" || { echo "SMOKE FAIL: forge probe failed for unrelated reason"; cat "$TMP/forge.txt"; fails=$((fails+1)); }

echo "search smoke: $fails failure(s)"
[ "$fails" -eq 0 ]
