# The parts of AFL++ that OCaml targets need: afl-fuzz, its corpus tools and the runtime
# that connects a target to them. nixpkgs has 5.00c; the state fuzzing mode -J is new in
# 5.05c.
{
  lib,
  clangStdenv,
  fetchFromGitHub,
  python3,
}:

clangStdenv.mkDerivation (finalAttrs: {
  pname = "aflplusplus-ocaml";
  version = "5.05c";
  src = fetchFromGitHub {
    owner = "AFLplusplus";
    repo = "AFLplusplus";
    tag = "v${finalAttrs.version}";
    hash = "sha256-R20eqxg5y3xoXaRjv169UI76JUlC53kpbYriZsDsLxc=";
  };

  nativeBuildInputs = [ python3 ];
  # The Makefile sets _FORTIFY_SOURCE itself.
  hardeningDisable = [ "fortify" ];
  enableParallelBuilding = true;

  tools = [
    "afl-fuzz"
    "afl-showmap"
    "afl-tmin"
  ];

  buildPhase = ''
    runHook preBuild
    make -j $NIX_BUILD_CORES PREFIX=$out NO_PYTHON=1 $tools
    $CC -O3 -fPIC -Iinclude -Iinstrumentation -Wno-unused-result \
      -c instrumentation/afl-compiler-rt.o.c -o afl-compiler-rt.o
    runHook postBuild
  '';

  installPhase = ''
    runHook preInstall
    install -Dt $out/bin $tools
    install -Dm644 -t $out/lib/afl afl-compiler-rt.o
    runHook postInstall
  '';

  meta.mainProgram = "afl-fuzz";
})
