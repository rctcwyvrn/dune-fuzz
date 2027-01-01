# usage: check.sh SOURCE
# Runs a program with known branches. The record of each guard has to name the right line, and
# functions have to be described also in units without counters.
set -eu
cp "$1"/*.ml "$1"/guards.c .
chmod u+w -- *.ml
for unit in lib main; do OCAMLPARAM=_,afl-instrument=1 ocamlfind ocamlopt -g -c $unit.ml; done
# Gets a copy of a function that has counters in lib.ml.
ocamlfind ocamlopt -g -c plain.ml
ocamlfind ocamlopt -c guards.c
ocamlfind ocamlopt -g -o program guards.o lib.cmx plain.cmx main.cmx
./program
section() {
  objcopy -O binary --only-section=".caml_fuzz.$1" --set-section-flags ".caml_fuzz.$1=alloc" program "$1"
}
section guards
section functions
[ "$(wc -l < guards)" = "$(wc -l < hits)" ] || { echo "FAIL: not one record per guard"; exit 1; }
# Without the tests that a match needs, which depend on how it is compiled, and symbols.
paste hits guards | awk -F'\t' '$5 != "test" { print $2 ":" $3 ":" $4, $5, $6, $1 }' | sort -V > found
diff "$1/expected" found
for mention in 'camlPlain\.f_[0-9]*	plain\.ml	1	' \
  'camlMain\.never_[0-9]*	main\.ml	43	.*camlStdlib\.print_endline_' \
  'camlStdlib\.print_endline_[0-9]*	stdlib\.ml	'; do
  grep -q "^function	$mention" functions || { echo "FAIL: no function $mention"; exit 1; }
done
