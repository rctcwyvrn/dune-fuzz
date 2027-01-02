#!/usr/bin/env bash
# usage: fuzz                                              list the targets
#        fuzz [FUZZER] --target=FILE:LINE[#N] [afl-fuzz flags]
#                             --pairs also counts pairs of branches as coverage, if it was
#                             built for that
#        fuzz [FUZZER] --target=FILE:LINE[#N] INPUT...     replay saved inputs
#        fuzz [FUZZER] --target=FILE:LINE[#N] --state INPUT...
#                             find what differs between runs of the same input, and why
#        fuzz [FUZZER] --target=FILE:LINE[#N] --coverage OUTPUT INPUT...
#                             write the source lines that saved inputs reach, for genhtml;
#                             INPUT may be a directory that afl-fuzz wrote
#        fuzz [FUZZER] --target=FILE:LINE[#N] --diff INPUT INPUT
#                             print what only one of the two reaches
#        fuzz [FUZZER] --target=FILE:LINE[#N] --search FILE:LINE[:COLUMN] INPUT...
#                             print the inputs that reach a line, the smallest first
#        fuzz --error < OUTPUT                             what went wrong in a replay that
#                             printed OUTPUT, in one line that leaves out the input's data
# FUZZER is only needed if several have that target. Without -o, afl-fuzz writes to
# fuzz-out/TARGET, and continues what it finds there.
set -eu
here=$(dirname "$(readlink -f "$0")")
targets=$here/../targets

if [ $# = 0 ]; then
  cat "$targets"
  exit
fi

if [ "$1" = --error ]; then
  exec python3 -I "$here/../libexec/error.py"
fi

fuzzer=
case $1 in
  fuzz_*) fuzzer=$1; shift ;;
esac
target= input= output= timeout= flags=
rest=()
for arg; do
  case $arg in
    --target=*) target=${arg#--target=}; continue ;;
    --pairs) export DUNE_FUZZ_PAIRS=1; flags=1; continue ;;
    -i*) input=1 ;;
    -o*) output=1 ;;
    -t*) timeout=1 ;;
  esac
  case $arg in
    -*) flags=1 ;;
  esac
  rest+=("$arg")
done
if [ -z "$target" ]; then
  echo "fuzz: no --target=; run without arguments to list them" >&2
  exit 2
fi
if [ -z "$fuzzer" ]; then
  fuzzer=$(awk -v target="$target" '$2 == target { print $1 }' "$targets")
  case $(printf '%s' "$fuzzer" | grep -c .) in
    0) echo "fuzz: no target $target; run without arguments to list them" >&2; exit 2 ;;
    1) ;;
    *) printf 'fuzz: several fuzzers have %s, put one first:\n%s\n' "$target" "$fuzzer" >&2; exit 2 ;;
  esac
fi

if [ "${rest[0]-}" = --state ]; then
  exec python3 -I "$here/../libexec/explain-state.py" "$here/$fuzzer" "--target=$target" "${rest[@]}"
fi
case ${rest[0]-} in
  --coverage | --diff | --search)
    exec python3 -I "$here/../libexec/${rest[0]#--}.py" "$here/$fuzzer" "--target=$target" "${rest[@]:1}" ;;
esac
if [ -z "$flags" ] && [ ${#rest[@]} -gt 0 ]; then
  exec "$here/$fuzzer" "--target=$target" "${rest[@]}"
fi

if [ -n "${DUNE_FUZZ_PAIRS-}" ]; then
  # Says so if it was not built for that. afl-fuzz would only say that the target fails.
  "$here/$fuzzer" --help > /dev/null || exit 2
fi
defaults=()
if [ -z "$output" ]; then
  output=fuzz-out/${target//[\/#:]/_}
  mkdir -p "$output"
  defaults+=(-o "$output")
fi
if [ -z "$input" ]; then
  seeds=$(mktemp -d)
  # The generators read zeros once the input runs out.
  head -c 64 /dev/zero > "$seeds/zeros"
  defaults+=(-i "$seeds")
fi
# By itself afl-fuzz picks as little as 20 ms, which ordinary inputs pass on a busy machine, and
# it does not save most of those.
[ -n "$timeout" ] || defaults+=(-t 200)
# An empty DUNE_FUZZ_MUTATOR turns this off.
if [ -n "${DUNE_FUZZ_MUTATOR-}" ] &&
  "$here/$fuzzer" "--target=$target" --takes-sequence > /dev/null 2>&1; then
  export AFL_CUSTOM_MUTATOR_LIBRARY=$DUNE_FUZZ_MUTATOR${AFL_CUSTOM_MUTATOR_LIBRARY:+;$AFL_CUSTOM_MUTATOR_LIBRARY}
  # Three operations.
  [ -z "${seeds-}" ] || printf '\12\x5a\xa5\x5a\xa5\x5a\xa5' > "$seeds/sequence"
fi
# Neither affects what is found: crashes are seen without core dumps.
export AFL_SKIP_CPUFREQ=1 AFL_I_DONT_CARE_ABOUT_MISSING_CRASHES=1
export AFL_AUTORESUME=${AFL_AUTORESUME-1}
exec afl-fuzz ${defaults[@]+"${defaults[@]}"} ${rest[@]+"${rest[@]}"} -- "$here/$fuzzer" "--target=$target"
