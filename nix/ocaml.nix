# The OCaml compiler from a source tree, with the patches for its version.
{ lib, pkgs, src }:

let
  version = lib.head (lib.splitString "\n" (lib.readFile "${src}/VERSION"));
  branch = lib.versions.majorMinor version;
  patchDir = ./patches/ocaml + "/${branch}";
  supported = lib.attrNames (lib.filterAttrs (_: type: type == "directory") (lib.readDir ./patches/ocaml));
  base = pkgs.ocaml-ng."ocamlPackages_${lib.replaceStrings [ "." ] [ "_" ] branch}".ocaml;
in
assert lib.assertMsg (lib.elem branch supported)
  "dune-fuzz: no patches for OCaml ${version}; supported: ${toString supported}";
base.overrideAttrs {
  pname = "ocaml-fuzz";
  inherit version src;
  # In order of their number.
  patches = lib.filter (file: lib.hasSuffix ".patch" (toString file)) (lib.filesystem.listFilesRecursive patchDir);
  # The compiler's own test suite takes longer than building everything else.
  doCheck = false;
}
