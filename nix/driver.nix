{
  buildDunePackage,
  base,
  base_quickcheck,
  ppx_inline_test,
  stdio,
  aflplusplus,
}:

buildDunePackage {
  pname = "dune_fuzz_driver";
  version = "0.1";
  src = ../driver;
  propagatedBuildInputs = [
    base
    base_quickcheck
    ppx_inline_test
    stdio
  ];
  # Holds afl-compiler-rt.o.
  AFL_DIR = "${aflplusplus}/lib/afl";
}
