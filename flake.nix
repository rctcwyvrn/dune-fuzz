{
  description = "Fuzz the quickcheck tests of any dune workspace with AFL++";

  # Fixes dune 3.23.
  inputs.nixpkgs.url = "github:NixOS/nixpkgs/23bf3288d87fd6d46b0f2ef6e7050b770839f5d6";

  # The compilers to patch. For another release of a supported version:
  #   --override-input ocaml-src github:ocaml/ocaml/5.4.0
  inputs.ocaml-src = {
    url = "github:ocaml/ocaml/5.4.1";
    flake = false;
  };
  inputs.ocaml-src-5_5 = {
    url = "github:ocaml/ocaml/5.5.2";
    flake = false;
  };

  outputs =
    { nixpkgs, ocaml-src, ocaml-src-5_5, ... }:
    let
      system = "x86_64-linux";
      pkgs = nixpkgs.legacyPackages.${system};
      mkFuzz =
        args:
        import ./nix (
          {
            inherit pkgs;
            ocamlSrc = ocaml-src;
          }
          // args
        );
      fuzz = mkFuzz { };
      fuzz-5_5 = mkFuzz { ocamlSrc = ocaml-src-5_5; };
      pairs = mkFuzz { pairs = true; };
      pairs-5_5 = mkFuzz { ocamlSrc = ocaml-src-5_5; pairs = true; };

      # Fuzzes a small project with planted bugs.
      checkPlanted =
        fuzz: only:
        let
          fuzzers = fuzz.fuzzWorkspace {
            name = "planted";
            src = ./tests/planted;
            buildInputs = with fuzz.ocamlPackages; [
              core
              expect_test_helpers_core
              ppx_jane
              ppx_quick_test
            ];
          };
        in
        pkgs.runCommand "check-planted" { nativeBuildInputs = [ pkgs.binutils-unwrapped pkgs.lcov pkgs.python3 ]; } ''
          python3 -I ${./tests/names.py} ${./reports}
          bash ${./tests/check.sh} ${fuzzers} ${./tests/planted} ${only}
          touch $out
        '';

      # Runs a small program with known branches, and compares with what its metadata says.
      checkMetadata =
        fuzz:
        pkgs.runCommandCC "check-metadata"
          {
            nativeBuildInputs = with fuzz.ocamlPackages; [
              ocaml
              findlib
            ];
          }
          ''
            bash ${./tests/metadata/check.sh} ${./tests/metadata}
            touch $out
          '';

      # What a saved input chooses has to survive changes to the type of a harness's operations.
      checkChoices =
        fuzz:
        pkgs.runCommandCC "check-choices"
          {
            nativeBuildInputs = with fuzz.ocamlPackages; [
              ocaml
              findlib
              dune_3
            ];
            buildInputs = with fuzz.ocamlPackages; [
              base_quickcheck
              ppx_base
              stdio
            ];
          }
          ''
            cp -r ${./tests/choices} source
            chmod -R u+w source
            cd source
            dune exec --cache=disabled ./choices.exe
            touch $out
          '';
    in
    {
      lib = { inherit mkFuzz; };

      packages.${system} = {
        ocaml = fuzz.ocamlPackages.ocaml;
        # nix run .#afl-whatsup -- DIRECTORY reports on the fuzzer that has -o DIRECTORY.
        afl-whatsup = pkgs.callPackage ./nix/afl-whatsup.nix {
          aflplusplus = pkgs.callPackage ./nix/aflplusplus.nix { };
        };
        ocaml-5_5 = fuzz-5_5.ocamlPackages.ocaml;
        core = fuzz.fuzzPackage fuzz.ocamlPackages.core { };
        base_test = fuzz.fuzzPackage fuzz.ocamlPackages.base_test { };
        # A parser with a harness of its own, in tests/jsonaf. angstrom does most of its work.
        jsonaf =
          let
            packages = fuzz.ocamlPackages.overrideScope (
              _self: super: {
                angstrom = super.angstrom.overrideAttrs { OCAMLPARAM = "_,afl-instrument=1"; };
              }
            );
          in
          fuzz.fuzzPackage packages.jsonaf {
            postPatch = ''
              rm -rf test
              cp -r ${./tests/jsonaf} sequence
              chmod -R u+w sequence
              cp ${./tests/fragment.ml} sequence/fragment.ml
            '';
            libraries = [ "json_text" ];
            buildInputs = [ fuzz.ocamlPackages.core ];
          };
        bidirectional_map = fuzz.fuzzPackage fuzz.ocamlPackages.bidirectional_map {
          # Its tests need these, but its opam file does not say so.
          buildInputs = with fuzz.ocamlPackages; [
            expect_test_helpers_base
            expect_test_helpers_core
          ];
        };
      };

      checks.${system} = {
        planted = checkPlanted fuzz "";
        planted-5_5 = checkPlanted fuzz-5_5 "";
        pairs = checkPlanted pairs "pairs";
        pairs-5_5 = checkPlanted pairs-5_5 "pairs";
        metadata = checkMetadata fuzz;
        metadata-5_5 = checkMetadata fuzz-5_5;
        choices = checkChoices fuzz;
        choices-5_5 = checkChoices fuzz-5_5;
      };

      devShells.${system}.default = pkgs.mkShell {
        inputsFrom = [ fuzz.ocamlPackages.dune_fuzz_driver ];
        inherit (fuzz.ocamlPackages.dune_fuzz_driver) AFL_DIR;
      };
    };
}
