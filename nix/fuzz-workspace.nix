{
  lib,
  stdenv,
  ocaml,
  findlib,
  dune_3,
  python3,
  dune_fuzz_driver,
  aflplusplus,
  mutator,
  makeWrapper,
  binutils-unwrapped,
}:

{
  name,
  src,
  # OCaml libraries the workspace needs, and packages whose dependencies it shares.
  buildInputs ? [ ],
  inputsFrom ? [ ],
  # Local libraries to fuzz. By default all that can contain inline tests.
  libraries ? [ ],
  # Not "release": dune drops inline tests there.
  profile ? "fuzz",
  ...
}@args:

stdenv.mkDerivation (
  removeAttrs args [
    "libraries"
    "inputsFrom"
  ]
  // {
    name = "fuzz-${name}";
    nativeBuildInputs = [
      ocaml
      findlib
      dune_3
      python3
      makeWrapper
    ]
    ++ args.nativeBuildInputs or [ ];
    buildInputs = [
      dune_fuzz_driver
    ]
    ++ buildInputs
    ++ lib.concatMap (p: p.buildInputs or [ ] ++ p.propagatedBuildInputs or [ ]) inputsFrom;

    postPatch = (args.postPatch or "") + "\npatchShebangs .";
    dontConfigure = true;
    dontStrip = true; # symbols make crash reports readable

    buildPhase = ''
      runHook preBuild
      export HOME=$TMPDIR DUNE_PROFILE=${profile}
      dune describe workspace --lang 0.1 > workspace.sexp
      python3 -I ${../inject.py} workspace.sexp ${lib.escapeShellArgs libraries} > fuzzers
      # Reaches every library in the workspace, whatever flags its dune file sets.
      OCAMLPARAM=_,afl-instrument=1 dune build -j $NIX_BUILD_CORES $(cat fuzzers)
      runHook postBuild
    '';

    installPhase = ''
      runHook preInstall
      mkdir -p $out/bin
      for exe in $(cat fuzzers); do
        fuzzer=$(basename $exe .exe)
        if (cd $(mktemp -d) && $OLDPWD/_build/default/$exe --list) > targets.new; then
          if [ -s targets.new ]; then
            cp _build/default/$exe $out/bin/$fuzzer
            sed "s/^/$fuzzer /" targets.new >> $out/targets
          fi
        else
          echo "warning: $fuzzer --list failed; leaving it out"
        fi
      done
      if [ ! -e $out/targets ]; then
        echo "no quickcheck tests found in: $(cat fuzzers)" >&2
        exit 1
      fi
      cp ${./fuzz.sh} $out/bin/fuzz
      chmod +x $out/bin/fuzz
      install -D ${./explain-state.py} $out/libexec/explain-state.py
      cp ${../reports}/*.py $out/libexec/

      # For --coverage: the modules that are the project's own, and their source.
      mkdir -p $out/share/coverage/source
      (
        cd _build/default
        find . -path '*/native/*.cmx' ! -path './dune_fuzz_targets/*' -printf '%f\n' |
          sed 's/\.cmx$//; s/^./\u&/' | sort > $out/share/coverage/units
        find . -name '.?*' -prune -o -type f ! -name '*.pp.ml*' -name '*.ml*' -print0 |
          xargs -0 cp --parents -t $out/share/coverage/source
      )
      patchShebangs $out/bin/fuzz
      mkdir -p $out/share/fuzz
      python3 -I $out/libexec/manifest.py $out --aflplusplus ${aflplusplus}/bin \
        --mutator ${mutator}/lib/sequence.so > $out/share/fuzz/manifest.json
      wrapProgram $out/bin/fuzz --prefix PATH : ${lib.makeBinPath [ aflplusplus python3 binutils-unwrapped ]} \
        --set-default DUNE_FUZZ_MUTATOR ${mutator}/lib/sequence.so
      runHook postInstall
    '';

    meta = args.meta or { } // {
      mainProgram = "fuzz";
    };
  }
)
