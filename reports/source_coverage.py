"""Turns counters into places in the source, and writes them for genhtml."""

import collections
import pathlib
from typing import NamedTuple


class Place(NamedTuple):
    file: str
    line: int
    column: int
    kind: str


class Code:
    """All places that have a counter. Copies of inlined functions are one place. Files of
    dependencies are below the name of their library: several packages have a src/list.ml."""

    def __init__(self, records, owners, project):
        self.files = collections.defaultdict(set)
        self.functions = {}  # names by place
        self._places = [None] * len(records)
        for number, (record, owner) in enumerate(zip(records, owners)):
            if not record.is_source:
                continue
            library = owner.split("__")[0].lower()
            path = record.file if owner in project else f"dependencies/{library}/{record.file}"
            place = Place(path, record.line, record.column, record.kind)
            self._places[number] = place
            self.files[path].add(place)
            if record.kind == "function" and (record.unit == owner or place not in self.functions):
                self.functions[place] = record.function

    def places(self, guards):
        """Those of some counters. AFL++'s own counters have negative numbers."""
        return {self._places[guard] for guard in guards if guard >= 0} - {None}


def by_line(places, hits):
    """Hits of the lines of a file: one was reached if anything that starts there was."""
    lines = collections.Counter()
    for place in places:
        lines[place.line] = max(lines[place.line], hits[place])
    return dict(sorted(lines.items()))


def write_lcov(code, hits, source, output):
    """https://ltp.sourceforge.net/coverage/lcov/geninfo.1.php"""
    with open(output, "w") as out:
        for path, places in sorted(code.files.items()):
            local = pathlib.Path(source, path)
            print(f"SF:{local if local.exists() else path}", file=out)
            names = set()
            for place in sorted(places & code.functions.keys()):
                # One that was inlined within its file has the name of the function around it.
                name = code.functions[place]
                if name in names:
                    name = f"{name}:{place.line}:{place.column}"
                names.add(name)
                print(f"FN:{place.line},{name}\nFNDA:{hits[place]},{name}", file=out)
            # The entry of a function counts as a branch if others start on its line: genhtml
            # refuses a line that was reached without any of its branches.
            branching = {place.line for place in places if place.kind != "function"}
            for number, place in enumerate(sorted(places)):
                if place.line in branching:
                    print(f"BRDA:{place.line},0,{number},{hits[place]}", file=out)
            lines = by_line(places, hits)
            for line, count in lines.items():
                print(f"DA:{line},{count}", file=out)
            print(f"LF:{len(lines)}\nLH:{sum(map(bool, lines.values()))}\nend_of_record", file=out)
