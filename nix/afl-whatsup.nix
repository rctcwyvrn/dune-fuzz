# AFL++'s status report. On its own, so that adding it does not rebuild every fuzzer.
{
  lib,
  stdenvNoCC,
  makeWrapper,
  aflplusplus,
  bc,
  coreutils,
  findutils,
  gawk,
  gnugrep,
  gnused,
  ncurses,
  procps,
  psmisc,
  which,
}:

stdenvNoCC.mkDerivation {
  pname = "afl-whatsup";
  inherit (aflplusplus) version src;
  nativeBuildInputs = [ makeWrapper ];
  dontConfigure = true;
  dontBuild = true;
  installPhase = ''
    runHook preInstall
    install -Dt $out/bin afl-whatsup
    wrapProgram $out/bin/afl-whatsup --prefix PATH : ${
      lib.makeBinPath [
        bc
        coreutils
        findutils
        gawk
        gnugrep
        gnused
        ncurses
        procps
        psmisc
        which
      ]
    }
    runHook postInstall
  '';
  meta.mainProgram = "afl-whatsup";
}
