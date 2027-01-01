# The AFL++ plugin that mutates sequences of operations.
{ stdenv }:

stdenv.mkDerivation {
  name = "dune-fuzz-mutator";
  src = ../mutator;
  buildPhase = "$CC -O2 -Wall -Wextra -Werror -shared -fPIC -o sequence.so sequence.c";
  installPhase = "install -Dt $out/lib sequence.so";
}
