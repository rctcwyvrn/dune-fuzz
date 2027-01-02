# dune-fuzz

Runs the quickcheck tests of a dune project under AFL++, without changing the project. A nix flake:
a patched OCaml compiler, patched Jane Street libraries and a driver, with one example of a harness in
`tests/jsonaf`. x86_64 Linux only.

`README.md` is short, for somebody who sees this for the first time. This file is the reference: options, what
becomes a target, how it works, and the rules for changing it. Keep both in step with the code. Details go here.

## Licence

Everything here is under the **Fuzz Around and Find Out License, version 2** (`LICENSE`), except the patches. It is the
Hippocratic License 3.0 with all of its modules, changed in the title, 1.9 to 1.11 and 8.1, and with two sections of
our own: 9, whoever distributes a build shares its source, and 10, no Evil, where the Author (lily) decides what that is.

- **It is not the GPL, not MIT, and not open source** by the usual definition. Do not call it any of these, in
  documentation, in metadata such as `meta.license`, or in a description of the repository.
- **Never copy in code under the GPL, LGPL or AGPL**, and never link with code under the GPL: these do not allow
  the extra rule. Code under MIT, BSD or Apache 2.0 may come in if its notice stays with it. Ask about anything
  else, and about code without a licence.
- **Patches in `nix/patches/` belong to the project that they change**, and keep its licence: LGPL 2.1 with OCaml's
  linking exception for the compiler, MIT for Jane Street's libraries. Keep code of our own out of them where it can
  live in `driver/` instead.
- **A fuzzer contains the driver.** Who gives one to somebody else has to follow this licence, and cannot if the
  library under test is under the GPL. Running it privately is fine.
- **Do not edit `LICENSE`** unless asked to. The same text is in github.com/rctcwyvrn/fuzz-around-and-find-out-license
  and in fuzz-warden; a change goes to all three, and a change of meaning is a new version.
- The notice to use: `Copyright (C) 2026 lily (Author). Licensed under the Fuzz Around and Find Out License, version 2.`

## Unreported bugs stay out of the repository

Fuzzing finds bugs in other people's libraries. Until they are fixed, keep findings, harnesses that skip
them and patches that fix them out of the files, the commit messages and the history.

## Commands

    nix run .#jsonaf                                        # list the targets
    nix run .#jsonaf -- --target=FILE:LINE -J -V 60         # fuzz for 60 s, into fuzz-out/<target>
    nix run .#jsonaf -- --target=FILE:LINE INPUT...         # replay
    nix run .#jsonaf -- --target=FILE:LINE --state INPUT... # why runs of one input differ
    nix run .#jsonaf -- --target=FILE:LINE --coverage OUT.info INPUT... # source lines reached, for genhtml
    nix run .#jsonaf -- --target=FILE:LINE --diff A B       # what only one of two campaigns reaches
    nix run .#jsonaf -- --target=FILE:LINE --search FILE:LINE INPUT... # inputs that reach a line
    nix run .#afl-whatsup -- -n -d DIR                      # status; DIR is what afl-fuzz got as -o
    nix flake check                                         # planted bugs, metadata, --pairs, choices; 5.4 and 5.5
    nix build .#checks.x86_64-linux.planted                 # one of them; also metadata, pairs, choices, *-5_5
    nix develop -c sh -c 'cd driver && dune build'          # only the driver, quickly

- The flake only sees files that git knows: `git add -N` new ones, or the build acts as if they were
  missing.
- Changing the compiler patches rebuilds everything, `driver/` or `inject.py` every fuzzer. Try driver
  changes with `nix develop` first.
- A target's name contains its line number. Editing a harness above its test renames the target, starts
  a new `fuzz-out/` directory, and outdates the names in the documentation.

## Options

Results go to `fuzz-out/<target>`. The input that a replay prints is already shrunk. If several executables have a
target, put the name of one before `--target`.

If `afl-fuzz` reports a stability below 100%, runs of the same input differ, usually because
one run leaves something behind for the next. `--state` runs each input 24 times, and lists
the lines whose coverage differs and the top-level state that changed:

    nix run .#base_test -- --target=test_enum.ml:608 --state fuzz-out/test_enum.ml_608/default/queue/id*

`--coverage` tells which lines of the source the saved inputs reach. It prints a summary by file,
and writes the details to a file for `genhtml`, from the package `lcov`:

    nix run .#base_test -- --target=test_enum.ml:608 --coverage base.info fuzz-out/test_enum.ml_608

Counts are numbers of inputs. Only code with counters is there, a line is there if a function or
branch starts on it, and code made by a ppx is left out. What only runs before the first input,
such as the top level of modules, looks as if nothing reached it.

`--diff` prints what only one of two campaigns reaches, for example before and after a change to
a generator. `--search` prints the inputs that reach a line, the smallest first:

    nix run .#base_test -- --target=test_enum.ml:608 --diff before after
    nix run .#base_test -- --target=test_enum.ml:608 --search enum.ml:20 fuzz-out/test_enum.ml_608

### Comparisons that are hard to guess

Coverage does not tell the fuzzer that it is close to passing a test such as `x = 0x12345678` or
`String.equal s "magic"`. With AFL++'s value profiling, inputs that get closer count as progress:

    nix run .#base_test -- --target=test_enum.ml:608 -r0

`-r0` turns it on from the start, `-r600` once nothing new was found for 600 seconds. It covers
integers and strings, also in patterns, but no floats, and none that `compare` or `=` make on whole
structures. String comparisons are seen everywhere, integers only in code with counters.

It makes runs slower and the queue larger. With several fuzzers on a target, use it for one of them.

### Pairs of branches

An experiment for code whose branches have all been reached: which branch ran after which counts as new coverage
too. It needs fuzzers from `mkFuzz { pairs = true; }`, which has a compiler of its own, and then `--pairs`. Other
fuzzers refuse that option.

- **Do not expect it to help.** Three planted bugs in an RPC library, 8 seeds a side, up to 5 minutes: two took a
  median of 263 and 210 s with pairs, and 102 s each without. The queue was twice as long, at the same speed. The
  third was found within seconds either way. Parsers and longer campaigns are not measured.
- Such a build is slower even without the option: replaying saved inputs took 12 to 15% longer for `jsonaf` and
  `email_message`, and 3% for `async_rpc_kernel`.
- Only whether a pair was there counts, not how often. There is room for 65536, and two may share a place. The
  reports leave pairs out.

### Runs that take too much memory

A run also fails if it asks for far more memory than its input explains:

- **At once:** an allocation over 64 MiB is refused, and OCaml raises `Out_of_memory` ("Out of memory"). This
  finds lengths that are believed before they are checked. It fails the run even if the exception is caught.
  `DUNE_FUZZ_MAX_ALLOCATION` sets another limit, in MiB.
- **In total:** over 512 MiB, plus 4 KiB for each byte of the input, all that was allocated during the run,
  freed or not. `DUNE_FUZZ_MAX_ALLOCATED` sets another, in MiB.

0 turns either off. Only the property counts, not the generator, but that includes the harness's own model. With
`DUNE_FUZZ_PRINT_ALLOCATION=1` a replay prints what each input took. Healthy runs of fifteen targets took at most
1 MiB at once and 72 MB in total. If only the total is exceeded, the replay does not print the input's value.

**Not covered: time.** Code that is slow without allocating only shows as a hang, after about a second. A limit on the CPU time of a run, scaled with the input, is a future plan if
that turns out to be needed. It is left out because time varies with garbage collection and with what else the
machine does, so that some failures would not replay. It should then be off by default, and count a failure only
if it repeats.

## Use in other projects

The README has an example.

`mkFuzz` takes:

- `ocamlSrc`: the source tree of the OCaml release to use, by default the `ocaml-src` input.
- `instrument`: Jane Street packages that get counters when they are dependencies. The
  default is Base and Core. The project itself always gets them.
- `pairs`: whether fuzzers can take `--pairs`, see above. Off by default.
- `pkgs` and `ocamlPackages`: the package set to extend.

and returns:

- `fuzzWorkspace { name; src; ... }`. `buildInputs` has to include what the tests need.
  `inputsFrom` takes the dependencies of other packages, `libraries` limits which test
  libraries are fuzzed, and `profile` sets the dune profile. The rest goes to
  `mkDerivation`.
- `fuzzPackage package { ... }`: the same, for the source of a package from
  `ocamlPackages`.
- `ocamlPackages`: all 322 Jane Street packages at the supported version. Few of them have
  been built.

The build log warns about libraries it skipped. The usual reason is a test dependency
missing from `buildInputs`.

## The compiler

Everything is built with a patched OCaml, from the source in the `ocaml-src` input (5.4.1),
unless you pass another to `mkFuzz`. The input `ocaml-src-5_5` has 5.5.2.
`nix/ocaml.nix` applies the patches in `nix/patches/ocaml/` for its minor version, and
refuses a version that has none. To use another release:

    nix run .#base_test --override-input ocaml-src github:ocaml/ocaml/5.4.0

`ocamlopt -config` says `dune_fuzz: true` if it is the patched one.

## What becomes a target

Every call to `Quickcheck.test`, `Base_quickcheck.Test.run`, `quickcheck_m` or
`let%quick_test` that a test reaches. If one line leads to several, for example in a
functor, they are numbered: `test_foo.ml:12`, `test_foo.ml:12#2`.

`Quickcheck.iter`, `random_sequence`, `test_can_generate` and `test_distinct_values` run as
usual and are not fuzzed. Neither are tests that only replay a fixed sample.

`~examples`, `~trials` and `~seed` are ignored. Expect-test output is not compared.

## Changing a harness that has saved inputs

Derived generators choose a constructor by its name: each gets a score from a hash of its name and the bytes, scaled by
its weight, and the best wins. So saved inputs keep their meaning when constructors are added, removed or moved, except
where a new one wins. In an RPC harness, such changes cost the inputs of a minute 0 to 3% of their branches on average, 5 to
10% when the choice went by position. Planted bugs were found as fast. Longer campaigns are not measured.

- **Renaming** a constructor is removing one and adding another.
- **Not covered:** another field in a constructor or record, and lists written by hand, as in `weighted_union`, `of_list`
  or the words of `tests/fragment.ml`. These still go by position. Adding at the end loses less than in the middle.

## Sequences of operations

To fuzz something stateful, write a property that takes a list of operations and applies
them in order:

    let%test_unit "sequence" =
      Quickcheck.test [%quickcheck.generator: Op.t list] ~sexp_of:[%sexp_of: Op.t list] ~f:run

Each operation is generated from its own part of the input. The fuzzer can then add,
remove, copy and reorder operations, or change one, without affecting the others. This
applies to the first list that the generator makes, unless its length is fixed.

Let an operation refer to earlier results by index, modulo how many there are. It then
still means something when other operations are removed.

`fuzz` uses the mutator in `mutator/` for these targets. It adds operations only up to 64;
set `DUNE_FUZZ_MAX_OPERATIONS` to change that, or `DUNE_FUZZ_MUTATOR=` to turn it off.
AFL++'s own mutations can still make longer inputs, so if operations are slow, have the
property ignore those past a limit.

Branches do not show in which order things happened. A harness can also say which state it is in
after an operation, as a number, and each new one counts as coverage:

    external report_state : int -> unit = "dune_fuzz_report_state" [@@noalloc]

There is room for 4096, and larger numbers wrap around, so leave out counts and names. If there can
be several of something, report each by itself. In one harness, for an RPC library, this reached about
twice as many states in three minutes, but did not find planted bugs faster in five. Longer
campaigns are not measured. `DUNE_FUZZ_STATES=0` turns it off. The function is in the driver, so
such a harness only links as a fuzzer.

## How the parts fit together

1. `nix/ocaml.nix` patches the compiler (`nix/patches/ocaml/<minor>/`, applied in order of their
   number). Each branch counter gets an index of its own, and executables describe their branches.
2. `nix/janestreet.nix` builds the packages in `janestreet-lock.json`. The patched `base_quickcheck`
   hands every test to `Fuzz_hook.loop`, and the patched `splittable_random` draws from the input.
3. `nix/fuzz-workspace.nix` copies a project and runs `inject.py`, which adds one executable per library
   with inline tests. `fuzzPackage` in `nix/default.nix` is the same for a packaged library.
4. `driver/` is linked in before the tests. It sets the hook, picks the target by location, starts AFL++'s
   fork server there, and runs up to 100,000 inputs per process. `compare_stubs.c` is behind
   `-r`, `allocation_stubs.c` limits memory, `feedback_stubs.c` counts the states that harnesses report,
   `pair_stubs.c` is behind `--pairs`, `state_stubs.c` and `nix/explain-state.py` are behind `--state`, and
   `reports/` behind `--coverage`, `--diff` and `--search`.
5. `nix/fuzz.sh` is the `fuzz` command. It adds seeds, and `mutator/sequence.c` for targets that take a
   list of operations.

Easy to break:

- The format of operation records is shared by `splittable_random.patch`, `mutator/sequence.c`,
  `driver/driver.ml` (`takes_sequence`) and the seed in `fuzz.sh`. Change them together.
- `share/fuzz/manifest.json` and `fuzz --error` are read by fuzz-warden (its `INTERFACE.md`). The names of targets and
  the lines of errors are keys to what it has found in months: changing how they are made loses that.
- `inject.py` lists the functions that `driver/compare_stubs.c` and `driver/allocation_stubs.c` wrap. Change them
  together.
- The size of the table of pairs is in `driver/pair_stubs.c`, `nix/patches/ocaml-pairs/` and
  `tests/check.sh`.
- How a name and two bytes lead to a constructor (`weighted_union_by_name`) is what all saved inputs rely on. Any
  change to it makes them mean something else. `tests/choices` only compares types, not versions of the patch.
- Compiler patches exist once per OCaml version. Change both and check both.
- Never instrument the patched quickcheck packages: that rewards exploring generators.
  `janestreet.nix` refuses it.
- Never use the `release` dune profile: it drops inline tests, and so all targets.
- `tests/check.sh` hardcodes the number of targets in `tests/planted`.

### In more detail

- `nix/janestreet.nix` builds the libraries, with patches from `nix/patches/`:
  `splittable_random` can draw from given bytes, and `base_quickcheck` hands its tests to
  a hook, gives each element of a list its own bytes, and has derived generators choose by name
  (`weighted_union_by_name`; `ppx_quickcheck` is in the same package). The patches for `ppx_quick_test` and
  `expect_test_helpers_base` only pass on error messages.
- `inject.py` adds an executable per test library to a copy of the project.
- `reports/` has the scripts behind `--coverage`, and reads the metadata for `--state`. `manifest.py` describes a
  package for other tools, and `error.py` is behind `--error`.
- `driver/` sets the hook and connects to AFL++, which runs many inputs per process.
- `nix/aflplusplus.nix` builds AFL++ 5.05c, the first release with `-J`.
- OCaml's `-afl-instrument` provides the counters, one per function and branch. The patch
  `0002-coverage-guards.patch` gives each its own index in the coverage map (stock OCaml uses the
  same few thousand in every module), and `driver/` has AFL++ number them before `main` and size
  the map to fit. C stubs have none.
- `0004-observe-comparisons.patch` has code with counters pass both sides of integer comparisons to
  a hook, if one is set. `driver/compare_stubs.c` sets it while a property runs with `-r`, and hands
  them to AFL++. It ignores what looks like a pointer. Strings need no patch: the linker redirects
  the runtime's functions that compare them.
- `nix/patches/ocaml-pairs/` is only applied with `pairs = true`. It has each counter also mark the pair of it and
  the one before, in a table that `driver/pair_stubs.c` provides with `--pairs`.
- `0003-branch-metadata.patch` marks branches while the source is still known, and has each
  executable describe itself in two sections that are not loaded. `.caml_fuzz.guards` has a line
  per counter, in the same order: file, line, column, kind, whether a ppx made the code, and
  function. Counter N in AFL++'s map is line N - 4. Kind `test` is a test within a condition or a
  match, with the location of the code around it. `.caml_fuzz.functions` lists every function and
  constant of all OCaml code, with the symbols that each mentions; `OCAMLPARAM=_,fuzz-metadata=0`
  leaves it out.

`nix flake check` compares the metadata of a small program (`tests/metadata`) with its known
branches, fuzzes a small project with planted bugs, in `tests/planted`, and compares what two
versions of a type make of every choice (`tests/choices`), on both OCaml versions.

To move to another release, regenerate the lock and see whether the patches still apply:

    git clone --depth 1 https://github.com/janestreet/opam-repository /tmp/js-opam
    python3 nix/gen_lock.py /tmp/js-opam 'v0.18~preview.133.03+642' > nix/janestreet-lock.json

## Writing a harness

A harness is a dune library with `(inline_tests)` and `ppx_jane`, copied into the source of the library
under test by its package in `flake.nix`. `tests/jsonaf` is an example, for a parser.

- **Input:** a list of operations that refer to earlier results by index, modulo their number. Ignore
  those past a limit. If the input also chooses settings, make half of the choices the default.
- **Property:** compare with a small independent model, not only "does not raise". Where the library is
  lenient on purpose, so is the model.
- **Environment variables:** `<NAME>_TRACE=1` prints the steps in a replay. `<NAME>_KNOWN=1` lets through
  known bugs, which are skipped otherwise so that fuzzing gets past them.
- **State:** runs share a process, so leave nothing behind. The first run has an empty input and comes
  before the fork; Async must not start in it.
- **Async:** use `mkFuzz { instrument = [ ]; }`, which leaves `base` and `core` without counters, as the
  scheduler's state makes them unstable. With sockets, call `Gc.full_major` every 512 runs or so.
- **Counters in dependencies:** override them with `OCAMLPARAM = "_,afl-instrument=1"`, as `jsonaf` does.
- **Here:** say what fails, what is not covered, and the variables.

No crashes does not mean that it works. Plant bugs in the library, see that they are found and that the
crashes replay with the right error, then remove them. Check `stability` as well.

### The example

`tests/jsonaf` has two targets.

- "parse" reads text put together from pieces of JSON (`tests/fragment.ml`). An input fails if parsing
  raises, if the result depends on how the text is split, or if what was read is written differently.
- "valid" generates JSON together with what it means. An input fails if jsonaf understands something else.

It does not check that invalid JSON is refused.

## Judging a result

- A replay that passes prints only `running FILE`, and so does one that was killed. Record the exit status
  and the time.
- Replay hangs one at a time under a memory limit (`ulimit -v`): some allocate many gigabytes.
- A saved hang only means slower than about a second. Time it with a long limit and suspect the harness
  first. `fuzz` passes `-t 200` unless you give another `-t`: AFL++'s own choice can be 20 ms, and it does not
  save most of the inputs that take longer.
- `-m` limits address space, not memory use. Async harnesses need `-m 2048`; below that they die in ways
  that do not replay. `AFL_DEBUG_CHILD=1` shows the message.
- For faster Async harnesses: `OCAMLRUNPARAM=M=200,o=400`. For stabler RPC ones: `b=0`.
- Unstable coverage can be a real bug, such as reading uninitialised memory. Look with `--state`.
- Reproduce a bug without the harness, on an unpatched library, before writing down its cause or reach.

## Conventions

- Dependencies come from the flake; there is no `shell.nix`. nixpkgs and sources are pinned by revision
  and hash. The Jane Street lock is generated by `nix/gen_lock.py`: do not edit it by hand.
- Patches to a library under test must not change its logic, unless they fix a known bug that blocks
  fuzzing. Say so here.
- Apply patches with enough context: with too little, `patch` can put them in the wrong place silently.
- Comments are short and say why. OCaml follows Jane Street's style (`open! Core`, `;;` after definitions).
- Several sessions may work in this tree at once. Check `git status` first, and leave changes that are not
  yours alone.
