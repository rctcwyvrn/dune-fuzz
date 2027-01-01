# Jane Street's v0.18 preview packages, which nixpkgs does not carry (it has
# v0.17), with quickcheck patched so that a fuzzer can drive it.
{
  lib,
  ocamlPackages,
  fetchurl,
  # Names of packages to compile with coverage counters.
  instrument,
}:

let
  lock = lib.importJSON ./janestreet-lock.json;

  patches = lib.genAttrs [
    "base_quickcheck"
    "expect_test_helpers_base"
    "ppx_quick_test"
    "splittable_random"
  ] (pname: [ (./patches + "/${pname}.patch") ]);

  # Fixes for compilers newer than the ones the packages were released for.
  compatibility = lib.optionalAttrs (lib.versionAtLeast ocamlPackages.ocaml.version "5.5") {
    core = [ ./patches/core-ocaml-5.5.patch ];
  };

  # Counters in the quickcheck machinery would reward exploring the generators
  # instead of the code under test.
  wrong = lib.intersectLists instrument (lib.attrNames patches);
  unknown = lib.subtractLists (lib.attrNames lock.packages) instrument;

  # Dependencies that are not OCaml packages, or that buildDunePackage provides.
  notPackages =
    dep:
    lib.elem dep [
      "ocaml"
      "dune"
      "base-threads"
    ]
    || lib.hasPrefix "conf-" dep;
in
assert lib.assertMsg (wrong == [ ]) "dune-fuzz: cannot instrument ${toString wrong}";
assert lib.assertMsg (unknown == [ ]) "dune-fuzz: cannot instrument unknown ${toString unknown}";
ocamlPackages.overrideScope (
  self: _super:
  {
    ocamlfind = self.findlib;
    ppxlib = self.callPackage ./ppxlib.nix { };
  }
  // lib.mapAttrs (
    pname: pkg:
    self.buildDunePackage (
      {
        inherit pname;
        # "~" is not allowed in store paths.
        version = lib.replaceStrings [ "~" ] [ "-" ] (lib.removePrefix "v" lock.version);
        src = fetchurl {
          inherit (pkg) url sha256;
          name = "${pname}.tar.gz";
        };
        patches = patches.${pname} or [ ] ++ compatibility.${pname} or [ ];
        postPatch = "patchShebangs .";
        propagatedBuildInputs = map (dep: self.${dep}) (lib.filter (dep: !notPackages dep) pkg.deps);
      }
      // lib.optionalAttrs (lib.elem pname instrument) {
        OCAMLPARAM = "_,afl-instrument=1";
      }
    )
  ) lock.packages
)
