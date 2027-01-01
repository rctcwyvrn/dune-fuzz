# ppxlib 0.39: Jane Street's v0.18 preview ppxes need it, nixpkgs stops at 0.38.
{
  buildDunePackage,
  fetchurl,
  ocaml-compiler-libs,
  ppx_derivers,
  sexplib0,
}:

buildDunePackage (finalAttrs: {
  pname = "ppxlib";
  version = "0.39.0";
  src = fetchurl {
    url = "https://github.com/ocaml-ppx/ppxlib/releases/download/${finalAttrs.version}/ppxlib-${finalAttrs.version}.tbz";
    sha256 = "441a2814dbac3f5dc0c8dcefca263548e9b4d6dda1ef2990ce6a4999e108be3c";
  };
  propagatedBuildInputs = [
    ocaml-compiler-libs
    ppx_derivers
    sexplib0
  ];
})
