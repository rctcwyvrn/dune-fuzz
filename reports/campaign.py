"""What the reports share: a fuzzer, and what its saved inputs reach in the source."""

import pathlib

import guard_records
import replay
import source_coverage

# Written by nix/fuzz-workspace.nix.
SHARED = pathlib.Path(__file__).resolve().parent.parent / "share/coverage"


class Campaign:
    def __init__(self, fuzzer, target):
        self.fuzzer, self.target = fuzzer, target
        records = guard_records.read(fuzzer)
        project = set((SHARED / "units").read_text().split())
        self.code = source_coverage.Code(records, guard_records.owners(records), project)

    def replay(self, paths):
        """The inputs in [paths], and for each the places that it reaches."""
        inputs = replay.inputs_in(paths)
        guards = replay.counters(self.fuzzer, self.target, inputs)
        return inputs, [self.code.places(reached) for reached in guards]
