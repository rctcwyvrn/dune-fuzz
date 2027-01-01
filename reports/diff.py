"""diff.py FUZZER --target=T INPUTS INPUTS

Prints what in the source only one of two sets of inputs reaches. Each is a file, or a directory
that afl-fuzz wrote, maybe with another build: both are replayed with this one."""

import pathlib
import sys

sys.path.insert(0, str(pathlib.Path(__file__).parent))
from campaign import Campaign

if len(sys.argv) != 5:
    raise SystemExit("usage: fuzz --target=T --diff INPUTS INPUTS")
fuzzer, target, *sides = sys.argv[1:]
campaign = Campaign(fuzzer, target)
reached = [set().union(*campaign.replay([side])[1]) for side in sides]
print(f"both reach {len(reached[0] & reached[1])} places")
for side, only in zip(sides, (reached[0] - reached[1], reached[1] - reached[0])):
    print(f"\n{len(only)} places that only {side} reaches")
    for place in sorted(only):
        print(f"  {place.file}:{place.line}:{place.column}  {place.kind}")
