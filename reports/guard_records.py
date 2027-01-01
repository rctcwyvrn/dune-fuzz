"""What a fuzzer says about its own counters: one record per guard, in the order of the guards.

See nix/patches/ocaml/*/0003-branch-metadata.patch, which writes them."""

import collections
import struct
from typing import NamedTuple

FIRST_COUNTER = 5  # AFL++ numbers the guards from here: counter K belongs to record K - 5


class Record(NamedTuple):
    file: str  # as the compiler was given it, so relative to the root of its package
    line: int  # 0 if unknown
    column: int
    kind: str  # function, then, else, case, loop, module; test has the place around it
    generated: bool  # by a ppx
    symbol: str  # of the compiled function that has the counter, maybe inlined into it

    @property
    def unit(self):
        """The compilation unit that has the counter, like Base__List."""
        return self.symbol.removeprefix("caml").split(".")[0]

    @property
    def function(self):
        return self.symbol.removeprefix("caml")

    @property
    def place(self):
        return f"{self.file}:{self.line}" if self.line else self.file

    @property
    def is_source(self):
        """Whether it stands for a place in code that someone wrote."""
        return self.line > 0 and not self.generated and self.kind != "test"


def section(executable, name):
    """The contents of a section of a 64-bit little-endian ELF file."""
    with open(executable, "rb") as file:
        header = file.read(64)
        if header[:6] != b"\x7fELF\x02\x01":
            raise SystemExit(f"{executable}: not a 64-bit ELF file")
        table, = struct.unpack_from("<Q", header, 40)
        size, count, names = struct.unpack_from("<HHH", header, 58)
        file.seek(table)
        entries = [file.read(size) for _ in range(count)]

        def contents(entry):
            offset, length = struct.unpack_from("<QQ", entry, 24)
            file.seek(offset)
            return file.read(length)

        strings = contents(entries[names])
        for entry in entries:
            start, = struct.unpack_from("<I", entry, 0)
            if strings[start : strings.index(b"\0", start)].decode() == name:
                return contents(entry)
    raise SystemExit(f"{executable}: no section {name}; was it built with the patched compiler?")


def read(executable):
    records = []
    for text in section(executable, ".caml_fuzz.guards").decode(errors="replace").splitlines():
        file, line, column, kind, origin, symbol = text.split("\t")
        records.append(Record(file, int(line), int(column), kind, origin == "generated", symbol))
    return records


def owners(records):
    """For each record the unit whose source it is from. That is not the unit that has it if the
    function was inlined into another one; several packages may have a file of that name."""
    own_file = {r.unit: r.file for r in records if r.kind == "module"}
    units = collections.defaultdict(list)
    for unit, file in own_file.items():
        units[original(file)].append(unit)
    exact = collections.defaultdict(set)
    for r in records:
        if original(own_file.get(r.unit, "")) == r.file:
            exact[r[:4]].add(r.unit)

    def owner(r):
        if original(own_file.get(r.unit, "")) == r.file:
            return r.unit
        candidates = exact.get(r[:4]) or units.get(r.file) or [r.unit]
        return min(candidates)

    return [owner(r) for r in records]


def original(file):
    """dune compiles list.pp.ml, but locations are those of list.ml."""
    return file.removesuffix(".pp.ml") + ".ml" if file.endswith(".pp.ml") else file
