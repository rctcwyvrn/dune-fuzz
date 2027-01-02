{
  pkgs,
  # Source tree of the OCaml release to patch and build everything with.
  ocamlSrc,
  # Whether fuzzers can take --pairs. Needs a compiler of its own, and makes every run slower.
  pairs ? false,
  ocamlPackages ? pkgs.ocaml-ng.mkOcamlPackages (
    pkgs.callPackage ./ocaml.nix {
      src = ocamlSrc;
      inherit pairs;
    }
  ),
  # Jane Street packages that get coverage counters when they are dependencies.
  # The code being fuzzed always does.
  instrument ? [
    "base"
    "core"
  ],
}:

let
  aflplusplus = pkgs.callPackage ./aflplusplus.nix { };
  scope = (pkgs.callPackage ./janestreet.nix { inherit ocamlPackages instrument; }).overrideScope (
    self: _super: {
      dune_fuzz_driver = self.callPackage ./driver.nix { inherit aflplusplus; };
    }
  );
  fuzzWorkspace = scope.callPackage ./fuzz-workspace.nix {
    inherit (pkgs) python3;
    inherit aflplusplus;
    mutator = pkgs.callPackage ./mutator.nix { };
  };
in
{
  ocamlPackages = scope;

  inherit fuzzWorkspace;

  # Fuzzers for the tests in a package's own source.
  fuzzPackage =
    package: args:
    fuzzWorkspace (
      {
        name = package.pname;
        inherit (package) src;
        patches = package.patches or [ ];
        inputsFrom = [ package ];
      }
      // args
    );
}
