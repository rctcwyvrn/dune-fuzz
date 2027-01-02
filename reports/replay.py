"""Which counters saved inputs reach, from afl-showmap."""

import os
import pathlib
import shutil
import subprocess
import sys
import tempfile

import guard_records


def inputs_in(paths):
    """Files stand for themselves, and directories for the queues below them."""
    found = []
    for path in map(pathlib.Path, paths):
        if path.is_file():
            found.append(path)
        elif path.name == "queue":
            found += sorted(path.glob("id*"))
        else:
            found += sorted(path.glob("**/queue/id*"))
    if not found:
        raise SystemExit(f"no inputs in {' '.join(map(str, paths))}")
    return found


def counters(fuzzer, target, inputs):
    """For each input, the indices of the guard records that it reaches."""
    with tempfile.TemporaryDirectory(prefix="fuzz-coverage-") as work:
        # The names of inputs say too much for file names of afl-showmap's output.
        copies, maps = pathlib.Path(work, "inputs"), pathlib.Path(work, "maps")
        copies.mkdir()
        for number, path in enumerate(inputs):
            shutil.copyfile(path, copies / f"{number:08}")
        # A crash is not a problem here. Files in the current directory would be in the way.
        run = subprocess.run(
            ["afl-showmap", "-q", "-t", "10000", "-i", copies, "-o", maps]
            + ["--", os.path.abspath(fuzzer), target],
            # States and pairs have no place in the source.
            env=os.environ | {"DUNE_FUZZ_STATES": "0", "DUNE_FUZZ_PAIRS": "0"},
            cwd=work, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, errors="replace",
        )
        reached = []
        for number, path in enumerate(inputs):
            result = maps / f"{number:08}"
            if not result.exists():
                print(run.stdout[-2000:], file=sys.stderr)
                raise SystemExit(f"afl-showmap says nothing about {path}")
            lines = result.read_text().split()
            reached.append([int(line.split(":")[0]) - guard_records.FIRST_COUNTER for line in lines])
        return reached
