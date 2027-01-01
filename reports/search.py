"""search.py FUZZER --target=T FILE:LINE[:COLUMN] INPUT...

Prints the inputs that reach a line, the smallest first."""

import pathlib
import sys

sys.path.insert(0, str(pathlib.Path(__file__).parent))
from campaign import Campaign

if len(sys.argv) < 5:
    raise SystemExit("usage: fuzz --target=T --search FILE:LINE[:COLUMN] INPUT...")
fuzzer, target, wanted, *paths = sys.argv[1:]
name, *numbers = wanted.split(":")
if len(numbers) not in (1, 2) or not all(n.isdigit() for n in numbers):
    raise SystemExit(f"{wanted}: not FILE:LINE or FILE:LINE:COLUMN")
line, *column = map(int, numbers)

campaign = Campaign(fuzzer, target)
files = [path for path in campaign.code.files if f"/{path}".endswith(f"/{name}")]
if not files:
    raise SystemExit(f"{name}: no counters in a file of that name")
if len(files) > 1:
    raise SystemExit(f"{name}: several files, say which:\n" + "\n".join(files))
places = {p for p in campaign.code.files[files[0]] if p.line == line and column in ([], [p.column])}
if not places:
    near = sorted({p.line for p in campaign.code.files[files[0]]}, key=lambda n: abs(n - line))[:5]
    raise SystemExit(f"{wanted}: nothing with a counter starts there; the nearest lines are {sorted(near)}")

inputs, reached = campaign.replay(paths)
found = [path for path, by_input in zip(inputs, reached) if places & by_input]
print(f"{len(found)} of {len(inputs)} inputs reach {files[0]}:{':'.join(numbers)}", file=sys.stderr)
for path in sorted(found, key=lambda path: path.stat().st_size):
    print(path)
sys.exit(not found)
