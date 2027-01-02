# usage: check.sh FUZZERS SOURCE [pairs]
# Every planted bug must be listed, found, explained and reproduced. With "pairs", for fuzzers that
# were built for --pairs, only checks that these are counted.
set -u
fuzzers=$1 source=$2 only=${3-}
work=$(mktemp -d)
# Several run at once, in a sandbox that may not have as many cores.
export AFL_NO_UI=1 AFL_NO_AFFINITY=1 AFL_BENCH_UNTIL_CRASH=1

fail() {
  echo "FAIL: $*" | tee -a "$work/failures"
}

# hits REPORT FILE LINE: how many inputs reach the last branch that starts there
hits() {
  awk -F'[:,]' -v file="$2" -v line="$3" '
    $1 == "SF" { here = substr($0, length($0) - length(file)) == "/" file }
    here && $1 == "BRDA" && $2 == line { hits = $NF }
    END { print hits }' "$1"
}

# check FUZZER FILE TEST_NAME SUFFIX MESSAGE...
check() (
  local fuzzer=$1 file=$2 name=$3 suffix=$4
  shift 4
  local line target
  line=$(grep -nF "\"$name\" =" "$source/$file" | cut -d: -f1)
  target=$(grep -E "^$fuzzer (.*/)?$(basename "$file"):$line$suffix$" "$fuzzers/targets" | cut -d' ' -f2)
  if [ -z "$target" ]; then
    fail "$name: line $line$suffix of $file is not listed"
    return
  fi
  # These bugs are only found with value profiling.
  local flags=
  [ "$fuzzer" = fuzz_planted_compare ] && flags=-r0
  cd "$(mktemp -d -p "$work")" || exit
  "$fuzzers/bin/fuzz" "$fuzzer" --target="$target" -o out -J $flags -s 1 -V 120 > log 2>&1 || {
    fail "$name: afl-fuzz failed"
    tail -20 log
  }
  local stats=out/default/fuzzer_stats
  grep -qE '^state_mode +: dcbm' $stats || fail "$name: -J is not active"
  grep -qE '^contract_check +: pass' $stats || fail "$name: runs affect each other"
  grep -q 'Cost benchmark skipped' log && fail "$name: does not run without a fork server"
  # Every counter has an index of its own. AFL++ keeps the first 5 for itself, and the last 4096
  # are for states.
  local bytes=0x$(readelf -SW "$fuzzers/bin/$fuzzer" |
    sed -nE 's/.* caml_afl_guards +PROGBITS +[0-9a-f]+ [0-9a-f]+ ([0-9a-f]+) .*/\1/p')
  grep -qE "^total_edges +: $((bytes / 4 + 5 + 4096))$" $stats ||
    fail "$name: the map does not fit the $((bytes / 4)) counters"
  if [ "$fuzzer" = fuzz_planted_sequence ]; then
    grep -qE '^plugin_ops_max +: [1-9]' $stats || fail "$name: the sequence mutator is not active"
  else
    ! grep -q '^plugin_ops_max' $stats || fail "$name: is not a sequence"
  fi
  crash=$(find out/default/crashes -name 'id:*' | head -n 1)
  if [ -z "$crash" ]; then
    fail "$name: no crash"
    return
  fi
  # The parentheses keep bash from reporting the abort.
  ("$fuzzers/bin/fuzz" "$fuzzer" --target="$target" "$crash"; exit) > replay 2>&1 &&
    fail "$name: the saved input does not reproduce the crash"
  # Only the input that fails reaches the line of the bug.
  local bug
  bug=$(grep -nE 'failwith "planted bug"|\(\* planted bug \*\)' "$source/$file" | cut -d: -f1 |
    case $fuzzer,$name in
      *,handles) tail -n 1 ;;
      fuzz_planted_compare,* | fuzz_planted_allocation,*) awk -v test="$line" '$1 > test { print; exit }' ;;
      *) head -n 1 ;;
    esac)
  "$fuzzers/bin/fuzz" "$fuzzer" --target="$target" --coverage queue.info out > coverage 2>&1 &&
    "$fuzzers/bin/fuzz" "$fuzzer" --target="$target" --coverage crash.info "$crash" >> coverage 2>&1 || {
    fail "$name: no coverage report"
    tail -5 coverage
  }
  # As the report itself says.
  $(grep ^genhtml coverage | head -n 1 | sed "s/DIRECTORY/html/") > genhtml.log 2>&1 || {
    fail "$name: genhtml refuses the report"
    tail -5 genhtml.log
  }
  [ "$(hits queue.info "$file" "$bug")" = 0 ] || fail "$name: the queue reaches the bug in line $bug"
  [ "$(hits crash.info "$file" "$bug")" = 1 ] || fail "$name: the crash does not reach the bug in line $bug"
  # The same from --diff, which says where in the line, and --search, which finds the crash there.
  local place
  "$fuzzers/bin/fuzz" "$fuzzer" --target="$target" --diff out "$crash" > diff 2>&1
  place=$(sed -n '/ only .*crashes.* reaches$/,$p' diff | grep -oE "$file:$bug:[0-9]+" | tail -n 1)
  [ "$("$fuzzers/bin/fuzz" "$fuzzer" --target="$target" --search "$place" out "$crash" 2>&1 | tail -n +2)" = "$crash" ] || {
    fail "$name: the crash is not the one input that reaches the bug at '$place'"
    tail -5 diff
  }
  for message in "$@"; do
    grep -qF "$message" replay || fail "$name: the output does not say '$message'"
  done
  echo "checked $name: $(grep -E '^execs_done' $stats | tr -s ' ')"
)

# With --pairs the map has room for 65536 pairs of branches as well, and some are found.
check_pairs() (
  cd "$(mktemp -d -p "$work")" || exit
  unset AFL_BENCH_UNTIL_CRASH
  local target flags
  target=$(grep '^fuzz_planted_sequence ' "$fuzzers/targets" | head -n 1 | cut -d' ' -f2)
  for flags in "" --pairs; do
    "$fuzzers/bin/fuzz" fuzz_planted_sequence --target="$target" $flags -o "out$flags" -s 1 -V 5 > log 2>&1 || {
      fail "pairs: afl-fuzz failed with '$flags'"
      tail -20 log
    }
  done
  stat() { sed -nE "s/^$1 +: ([0-9]+).*/\1/p" "$2/default/fuzzer_stats"; }
  [ $(($(stat total_edges out--pairs) - $(stat total_edges out))) = 65536 ] || fail "pairs: the map has no room for them"
  [ "$(stat edges_found out--pairs)" -gt "$(($(stat edges_found out) + 20))" ] || fail "pairs: none are counted"
  echo "checked pairs: $(stat edges_found out) and $(stat edges_found out--pairs) found"
)

if [ "$only" = pairs ]; then
  check_pairs
  [ ! -e "$work/failures" ]
  exit
fi

"$fuzzers/bin/fuzz" fuzz_planted_sequence --target="$(grep '^fuzz_planted_sequence ' "$fuzzers/targets" | head -n 1 | cut -d' ' -f2)" \
  --pairs -o "$work/refused" -V 5 > "$work/refusal" 2>&1 && fail "--pairs works without being built for it"
grep -q 'built with pairs = true' "$work/refusal" || fail "--pairs does not say what it needs"
check fuzz_planted src/planted.ml "Quickcheck.test" "" "planted bug" "(input" &
check fuzz_planted src/planted.ml "Quickcheck.test in a unit test" "" "planted bug" "(input" &
check fuzz_planted src/planted.ml "quickcheck_m" "" "planted bug" "(input" "noise" &
check fuzz_planted src/planted.ml "quick_test" "" "planted bug" "(input" &
check fuzz_planted src/planted.ml "functor" "#2" "planted bug" &
check fuzz_planted_private private/planted_private.ml "private" "" "planted bug" "(input" &
check fuzz_planted_sequence sequence/planted_sequence.ml "sequence" "" "planted bug" "(Login k)" &
check fuzz_planted_sequence sequence/planted_sequence.ml "handles" "" "planted bug" "(Close" &
for name in integer string "string pattern"; do
  check fuzz_planted_compare compare/planted_compare.ml "$name" "" "planted bug" "(input" &
done
check fuzz_planted_allocation allocation/planted_allocation.ml "at once" "" "Out of memory" "(input" &
check fuzz_planted_allocation allocation/planted_allocation.ml "at once, caught" "" "too much memory at once" &
check fuzz_planted_allocation allocation/planted_allocation.ml "in total" "" "too much memory in total" &
wait

# The manifest describes every target, and its names have no line numbers.
check_manifest() (
  local manifest=$fuzzers/share/fuzz/manifest.json
  [ "$(grep -c '"name":' "$manifest")" = "$(wc -l < "$fuzzers/targets")" ] || fail "manifest: targets are missing"
  grep -q '"name": "sequence/planted_sequence.ml/handles"' "$manifest" || fail "manifest: a name is wrong"
  [ "$(grep -c '"operations": true' "$manifest")" = "$(grep -c '^fuzz_planted_sequence ' "$fuzzers/targets")" ] ||
    fail "manifest: other targets than the sequences take operations"
  ! grep -qE '"name": ".*:[0-9]+' "$manifest" || fail "manifest: a name has a line number"
  # As a replay prints it.
  local said
  said=$(printf 'running F\n("x: test failed"\n (input (1 2))\n (error\n  (("lost 12 items" (at 7)) ("Raised at z"))))' |
    "$fuzzers/bin/fuzz" --error)
  [ "$said" = "lost N items: at" ] || fail "--error says '$said'"
)
check_manifest

[ "$(wc -l < "$fuzzers/targets")" = 15 ] || {
  fail "expected 15 targets:"
  cat "$fuzzers/targets"
}
[ -z "$(ls "$TMPDIR" | grep expect-test)" ] || fail "left files in $TMPDIR"
[ ! -e "$work/failures" ]
