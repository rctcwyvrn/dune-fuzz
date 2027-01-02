"""Add a fuzzer executable to a dune workspace for each library that may contain tests.

usage: inject.py DESCRIPTION [LIBRARY...]

DESCRIPTION is the output of `dune describe workspace --lang 0.1`. Prints the paths of the
executables, relative to the workspace. Modifies the source tree in place.
"""

import re
import sys
from collections import defaultdict
from pathlib import Path

DIRECTORY = "dune_fuzz_targets"
TESTS = "ppx_inline_test.runtime-lib"

DUNE = """\
(executable
 (name {exe})
 (modules {exe})
 (foreign_stubs
  (language c)
  (names {exe}_library))
 ; Order matters: the driver must be initialised before any test.
 (libraries dune_fuzz_driver ppx_inline_test.runner.lib {library})
 ; -linkall: tests register themselves when their module is linked.
 (link_flags
  (-linkall -ccopt {wrap})))
"""

# What the driver replaces: see driver_stubs.c, allocation_stubs.c and compare_stubs.c.
WRAPPED = ["main", "malloc", "calloc", "realloc"] + [
    f"caml_{kind}_{function}"
    for kind in ("string", "bytes")
    for function in ("equal", "notequal", "compare")
]
WRAP = "-Wl," + ",".join(f"--wrap={name}" for name in WRAPPED)


def parse(text):
    """Parse s-expressions, as nested lists of strings."""
    stack = [[]]
    for token in re.findall(r';[^\n]*|"(?:\\.|[^"\\])*"|[()]|[^\s()";]+', text):
        if token == "(":
            stack.append([])
        elif token == ")":
            done = stack.pop()
            stack[-1].append(done)
        elif not token.startswith(";"):
            stack[-1].append(token.strip('"'))
    return stack[0]


def fields(stanza):
    return {f[0]: f[1:] for f in stanza if isinstance(f, list) and f}


def local_name(described_name, directory):
    """The library's (name ...). dune describes public libraries by their public name, but
    ppx_inline_test knows them by this one."""
    for stanza in parse((directory / "dune").read_text()):
        if stanza[0] == "library":
            library = fields(stanza[1:])
            public = library.get("public_name", [None])[0]
            name = library.get("name", [public])[0]
            if described_name in (public, name):
                return name
    return described_name


def project_root(directory):
    """Private libraries are only visible within their own project."""
    for parent in [directory, *directory.parents]:
        if (parent / "dune-project").exists():
            return parent
    return Path(".")


def skipped_libraries(libraries):
    """Libraries that dune leaves out of its description, because it cannot find one of
    their dependencies or because they are disabled."""
    described = {library["name"][0] for library in libraries}
    for dune in Path(".").glob("**/dune"):
        if dune.is_file() and "_build" not in dune.parts:
            for stanza in parse(dune.read_text()):
                if stanza and stanza[0] == "library":
                    library = fields(stanza[1:])
                    names = library.get("public_name", []) + library.get("name", [])
                    if names and not described & set(names):
                        yield names[-1], dune.parent


def testable_libraries(libraries):
    names = {library["uid"][0]: library["name"][0] for library in libraries}
    for library in libraries:
        requires = {names.get(uid) for uid in library["requires"][0]}
        if library["local"] == ["true"] and TESTS in requires:
            directory = Path(library["source_dir"][0]).relative_to("_build/default")
            yield library["name"][0], directory


def main(description, wanted):
    stanzas = defaultdict(list)
    found = set()
    [entries] = parse(Path(description).read_text())
    libraries = [fields(entry[1]) for entry in entries if entry[0] == "library"]
    for name, directory in skipped_libraries(libraries):
        print(
            f"warning: skipping {name} in {directory}: disabled, or a dependency is missing",
            file=sys.stderr,
        )
    for described_name, directory in testable_libraries(libraries):
        name = local_name(described_name, directory)
        if wanted and not {name, described_name} & set(wanted):
            continue
        found |= {name, described_name}
        exe = f"fuzz_{name}"
        target = project_root(directory) / DIRECTORY
        target.mkdir(exist_ok=True)
        (target / f"{exe}.ml").write_text("let () = Dune_fuzz_driver.Driver.finish ()\n")
        (target / f"{exe}_library.c").write_text(
            f'const char dune_fuzz_library[] = "{name}";\n'
        )
        stanzas[target].append(DUNE.format(exe=exe, library=described_name, wrap=WRAP))
        print(target / f"{exe}.exe")
    for target, text in stanzas.items():
        (target / "dune").write_text("\n".join(text))
    if missing := set(wanted) - found:
        sys.exit(f"inject.py: no such library with inline tests: {sorted(missing)}")
    if not found:
        sys.exit("inject.py: no library in this workspace uses inline tests")


if __name__ == "__main__":
    main(sys.argv[1], sys.argv[2:])
