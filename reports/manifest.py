"""manifest.py PACKAGE --aflplusplus DIRECTORY --mutator FILE

Describes a built package for tools that run its fuzzers, as JSON. Read by fuzz-warden, whose
INTERFACE.md says what each entry means. Runs while the package is built."""

import argparse
import json
import pathlib
import subprocess
import sys
import tempfile

sys.path.insert(0, str(pathlib.Path(__file__).parent))
import guard_records
from target_names import names, test_name

STATES = 4096  # driver/feedback_stubs.c, at the end of the map
SEPARATOR = "5aa5"  # between operations, see mutator/sequence.c

# Generators and harnesses use these themselves, so reaching them says nothing about a harness.
GENERAL = ["base", "base_for_tests", "command", "core", "filename_base", "heap_block", "md5_lib", "validate"]


def map_size(program):
    """How large AFL++'s map is: without an option that adds to it, like --pairs."""
    return guard_records.FIRST_COUNTER + len(guard_records.section(program, "caml_afl_guards")) // 4 + STATES


def takes_sequence(program, location):
    # ppx_expect writes files into the current directory.
    with tempfile.TemporaryDirectory() as work:
        code = subprocess.run([program, f"--target={location}", "--takes-sequence"], check=False, cwd=work,
                              stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=60).returncode
    if code not in (0, 1):
        raise SystemExit(f"{program} --target={location} --takes-sequence exited with {code}")
    return code == 0


def describe(package, aflplusplus, mutator):
    listed = [line.split(" ", 1) for line in (package / "targets").read_text().splitlines()]
    tests = []
    for _, location in listed:
        file, _, line = location.partition("#")[0].rpartition(":")
        source = package / "share/coverage/source" / file
        tests.append((location, test_name(source.read_text(), int(line)) if source.is_file() else None))
    sizes = {program: map_size(package / "bin" / program) for program, _ in listed}
    return {
        "interface": 1,
        "language": "OCaml",
        "aflplusplus": aflplusplus,
        "abilities": ["state", "values"],
        # Tests at the top are the library's own.
        "harness": sorted({location.partition("/")[0] for _, location in listed if "/" in location}),
        "general": GENERAL,
        "operations": {"separator": SEPARATOR, "mutator": mutator},
        "targets": [
            {"name": name, "program": program, "location": location, "map_size": sizes[program],
             "operations": takes_sequence(package / "bin" / program, location)}
            for (program, location), name in zip(listed, names(tests))
        ],
    }


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("package", type=pathlib.Path)
    parser.add_argument("--aflplusplus", required=True)
    parser.add_argument("--mutator", required=True)
    given = parser.parse_args()
    print(json.dumps(describe(given.package.resolve(), given.aflplusplus, given.mutator), indent=2))
