# dune-fuzz

Fuzzes the quickcheck tests that a dune project already has. AFL++ mutates the bytes that the generators draw
their randomness from, guided by coverage of the project and its libraries. The project needs no changes.

It works with Jane Street's inline and expect tests and `base_quickcheck`, on OCaml 5.4 or 5.5 and x86_64 Linux.
You need nix with flakes. The first build takes long: it compiles OCaml and the libraries.

## Try it

    nix run .#base_test                                          # list the targets
    nix run .#base_test -- --target=test_enum.ml:608 -J -V 60    # fuzz one for 60 seconds

What fails, or asks for far too much memory, is in `fuzz-out/<target>/default/crashes`. Run it again to see why:

    nix run .#base_test -- --target=test_enum.ml:608 fuzz-out/test_enum.ml_608/default/crashes/id*

The next run continues where the last one ended. `--state`, `--coverage`, `--diff` and `--search` explain what a
campaign does, and everything else goes to `afl-fuzz`. [CLAUDE.md](CLAUDE.md) has the details.

## Use it on a project

    inputs.dune-fuzz.url = "github:rctcwyvrn/dune-fuzz";

    outputs = { nixpkgs, dune-fuzz, ... }:
      let
        fuzz = dune-fuzz.lib.mkFuzz { };
      in
      {
        packages.x86_64-linux.fuzz = fuzz.fuzzWorkspace {
          name = "my-project";
          src = ./.;
          buildInputs = with fuzz.ocamlPackages; [ core ppx_jane ];
        };
      };

Then `nix run .#fuzz` lists its targets: every quickcheck property that a test runs. The build log says which
libraries were skipped, usually because something is missing from `buildInputs`.

Properties that take a list of operations work best, as the fuzzer can add, remove and reorder them. `tests/jsonaf`
is an example of tests written for fuzzing.

## Licence

Copyright (C) 2026 lily (Author). [Fuzz Around and Find Out License](LICENSE), version 2: the Hippocratic License 3.0
with all of its modules, plus sharing of source code, plus the rule to do no evil, where the Author decides what is
evil. It rules out many uses and users, so read it first. It is copyleft, but not open source by the usual definition,
and not compatible with the GPL. The patches in `nix/patches/` are under the licences of the projects
that they change. Earlier versions of this repository keep the licence they had.
