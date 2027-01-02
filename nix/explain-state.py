"""explain-state.py FUZZER --target=T --state INPUT...

Runs the driver's --state, and names what it prints: the places in the source of the coverage
counters that vary between runs of the same input, and the modules of the state that changes."""

import bisect, collections, os, pathlib, re, subprocess, sys

sys.path.insert(0, str(pathlib.Path(__file__).parent))
import guard_records

SHOWN = 40
fuzzer, args = sys.argv[1], sys.argv[2:]

symbols = []
for line in subprocess.run(["nm", "-n", fuzzer], check=True, capture_output=True, text=True).stdout.splitlines():
    parts = line.split()
    if len(parts) == 3:
        symbols.append((int(parts[0], 16), parts[2]))
address = {name: a for a, name in symbols}


def last_at_most(table, a):
    return table[bisect.bisect_right(table, a, key=lambda entry: entry[0]) - 1]


# Reported states have no place in the source.
run = subprocess.run(
    [fuzzer, *args], stderr=subprocess.PIPE, text=True, errors="replace",
    env=os.environ | {"DUNE_FUZZ_STATES": "0", "DUNE_FUZZ_PAIRS": "0"},
)
inputs, varying = [], set()
guards, state, example = collections.Counter(), collections.Counter(), {}
for line in run.stderr.splitlines():
    if line.startswith("running "):
        inputs.append(line.removeprefix("running "))
    elif m := re.fullmatch(r"VARIES (\d+)", line):
        guards[int(m[1])] += 1
        varying.add(inputs[-1])
    elif m := re.match(r"CHANGED @([0-9a-f]+)\.(\S+)(.*)", line):
        offset = int(m[1], 16)
        offset -= (offset >> 63) << 64
        place = last_at_most(symbols, address["caml_globals"] + offset)[1].removeprefix("caml") + "." + m[2]
        state[place] += 1
        example[place] = m[3]

print(f"{len(varying)} of {len(inputs)} inputs vary, in {len(guards)} counters")
if guards:
    records = guard_records.read(fuzzer)
    places = collections.Counter()
    for guard, count in guards.items():
        r = records[guard]
        # A test within a condition or match only has the place of the code around it.
        name = f"{r.place}  {'in ' if r.kind in ('test', 'module') else ''}{r.function}"
        places[name] = max(places[name], count)
    print("\ninputs  line  function")
    for name, count in places.most_common(SHOWN):
        print(f"{count:6}  {name}")
    print("\nfor example:")
    for path in sorted(varying)[:5]:
        print(" ", path)
print(f"\nstate that changes between runs, in {len(state)} places (module.path of fields)\ninputs  place")
for place, count in state.most_common(SHOWN):
    print(f"{count:6}  {place}{example[place][:120]}")
if run.returncode != 0:
    print("\nthe last input failed:\n" + run.stderr[-2000:])
    sys.exit(1)
