"""Names for targets that stay the same when something above them is edited."""

import re

TEST = re.compile(r"let%(?:test_unit|expect_test|quick_test|test)\b[\s(]*(\"(?:[^\"\\]|\\.)*\"|\w+)?")


def test_name(source, line):
    """The name of the test that begins at the line or is the nearest above it, or None."""
    for text in reversed(source.splitlines()[:line]):
        if found := TEST.search(text):
            name = found.group(1)
            return None if name in (None, "_") else name.strip('"')
    return None


def names(targets):
    """One for each (location, test name). Equal ones are numbered in the order of their lines."""
    bases = [f"{location.rpartition(':')[0]}/{name or 'unnamed'}" for location, name in targets]

    def position(i):
        line, _, nth = targets[i][0].rpartition(":")[2].partition("#")
        return int(line), int(nth or 1)

    seen, result = {}, [""] * len(targets)
    for i in sorted(range(len(targets)), key=position):
        seen[bases[i]] = n = seen.get(bases[i], 0) + 1
        result[i] = bases[i] if n == 1 else f"{bases[i]}~{n}"
    return result
