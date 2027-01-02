#!/usr/bin/env bash
# CI smoke for bloodstack-search: package suite executed for real
# (verdict cache bypassed), plus a negative compile probe proving
# Index scope/tombstone state is not forgeable from a consumer namespace
# (bare fields were effectively public in Blood 0.0.28).
#
# Perf-flake tuning: there is deliberately no absolute wall-clock
# perf assert. Algorithmic regressions are caught deterministically
# by the work-budget unit asserts in tests.blood (same units on a
# loaded or idle machine). The one wall-clock guard below is a
# ratio: suite time over a fixed Blood calibration loop run on the
# same machine in the same smoke, so swarm/CI load scales both
# sides and cannot flake it, while uncharged busy-work that the
# unit counter cannot see still trips it. The timeout(1) caps are
# hang guards only, orders of magnitude above observed times.
set -u
export PATH="$HOME/.blood/bin:$PATH"
BLOOD_BIN="${BLOOD_BIN:-blood}"
cd "$(dirname "$0")" || exit 1
TMP="$(mktemp -d /tmp/bloodstack-search-smoke.XXXXXX)"
trap 'rm -rf "$TMP"' EXIT
fails=0

now_ms() { date +%s%3N; }

# Bounded parallelism: work-budget units are deterministic per test,
# so parallel workers change wall time only, never verdicts. Serial
# execution was a leftover from the wall-clock-assert era and made
# the suite ~2x slower (hence ~2x closer to every timeout) for no
# determinism gain. BLOOD_JOBS overrides.
jobs="${BLOOD_JOBS:-}"
if [ -z "$jobs" ]; then
  jobs="$(nproc 2>/dev/null || echo 2)"
  [ "$jobs" -gt 4 ] && jobs=4
  [ "$jobs" -lt 1 ] && jobs=1
fi

# Calibration: fixed arithmetic loop in Blood itself (same binary,
# same machine, bracketing the suite; the slower of the two runs is
# the denominator, so a load burst overlapping either calibration
# cannot shrink it). ~0.75 s idle on the pinned 0.0.29 toolchain
# including compile. Observed suite/calibration ratios: ~1.1 idle
# on 4 cores, ~2.3 single-core, <=2.7 under 12-way CPU oversubscribe;
# the guard at 5 therefore keeps >=1.8x headroom over the worst
# observed load ratio yet trips on a >~4.7x suite slowdown that no
# work-budget assert charged for.
mkdir -p "$TMP/cal/cal"
cat > "$TMP/cal/workspace.blood" <<'EOF'
Workspace {
    members: ["cal"]
    toolchain: "0.0.29"
}
EOF
cat > "$TMP/cal/cal/package.blood" <<'EOF'
Package {
    name: "cal"
    version: "0.1.0"
    entry: "app.main"
    caps: [.Stdio]
    deps: []
}
EOF
cat > "$TMP/cal/cal/main.blood" <<'EOF'
namespace app

pub fn main() -> u8 needs { std.sys.Stdio } fails { std.sys.IoError } {
    let x: u64 = 0
    let i: u64 = 0
    loop {
        if i >= 300000000 { break }
        x = x + i % 97
        i = i + 1
    }
    if x == 0 { return 1 }
    0
}
EOF
run_cal() {
  local start
  start="$(now_ms)"
  (cd "$TMP/cal/cal" && timeout 300 "$BLOOD_BIN" run) > "$TMP/cal.txt" 2>&1
  cal_rc=$?
  cal_last_ms=$(( $(now_ms) - start ))
}
run_cal
cal_before_ms="$cal_last_ms"
[ "$cal_rc" -eq 0 ] || { echo "SMOKE FAIL: calibration exit $cal_rc"; cat "$TMP/cal.txt"; fails=$((fails+1)); }

suite_start="$(now_ms)"
BLOOD_NO_VERDICT_CACHE=1 BLOOD_JOBS="$jobs" timeout 600 "$BLOOD_BIN" test > "$TMP/suite.txt" 2>&1
rc=$?
suite_ms=$(( $(now_ms) - suite_start ))
[ "$rc" -eq 0 ] || { echo "SMOKE FAIL: blood test exit $rc"; cat "$TMP/suite.txt"; fails=$((fails+1)); }
grep -Eq "executed=[1-9][0-9]* passed=[1-9][0-9]* failed=0 skipped=0 refused=0" "$TMP/suite.txt" \
  || { echo "SMOKE FAIL: blood test did not execute cleanly"; cat "$TMP/suite.txt"; fails=$((fails+1)); }

run_cal
cal_after_ms="$cal_last_ms"
[ "$cal_rc" -eq 0 ] || { echo "SMOKE FAIL: calibration exit $cal_rc"; cat "$TMP/cal.txt"; fails=$((fails+1)); }
cal_ms="$cal_before_ms"
[ "$cal_after_ms" -gt "$cal_ms" ] && cal_ms="$cal_after_ms"
if [ "$cal_ms" -lt 100 ]; then
  echo "SMOKE FAIL: calibration implausibly fast (${cal_ms} ms); ratio guard invalid"
  fails=$((fails+1))
elif [ "$suite_ms" -gt $(( cal_ms * 5 )) ]; then
  echo "SMOKE FAIL: suite ${suite_ms} ms is >5x calibration ${cal_ms} ms (perf regression?)"
  fails=$((fails+1))
fi
echo "search smoke timing: suite=${suite_ms}ms jobs=${jobs} calibration=${cal_ms}ms (before=${cal_before_ms}ms after=${cal_after_ms}ms)"

mkdir -p "$TMP/ws/consumer"
cp -r "$PWD" "$TMP/ws/bloodstack-search"
# The consumer probe needs the package tree, not its history; a
# growing .git must not slow or destabilise the copy.
rm -rf "$TMP/ws/bloodstack-search/.git"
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
    if idx.search_authorized(bloodstack_search.access(["alice"]),
        bloodstack_search.query("delta")).total != 0 { return 5 }
    if bloodstack_search.stem("rankings") != "rank" { return 6 }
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
