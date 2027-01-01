"""coverage.py FUZZER --target=T OUTPUT INPUT...

Writes which source lines the inputs reach to OUTPUT, for genhtml, and a summary to stdout.
INPUT is a file, or a directory that afl-fuzz wrote."""

import collections
import pathlib
import sys

sys.path.insert(0, str(pathlib.Path(__file__).parent))
import source_coverage
from campaign import SHARED, Campaign

if len(sys.argv) < 5:
    raise SystemExit("usage: fuzz --target=T --coverage OUTPUT INPUT...")
fuzzer, target, output, *paths = sys.argv[1:]
if pathlib.Path(output).is_dir() or output in paths:
    raise SystemExit(f"{output}: the first argument is the file to write")
campaign = Campaign(fuzzer, target)
inputs, reached = campaign.replay(paths)
hits = collections.Counter(place for places in reached for place in places)
source_coverage.write_lcov(campaign.code, hits, SHARED / "source", output)

rows = collections.defaultdict(lambda: [0, 0, 0, 0])
for path, places in campaign.code.files.items():
    parts = path.split("/")
    row = rows["/".join(parts[:2]) if parts[0] == "dependencies" else path]
    lines = source_coverage.by_line(places, hits).values()
    for column, count in enumerate(
        [sum(map(bool, lines)), len(lines), sum(hits[place] > 0 for place in places), len(places)]
    ):
        row[column] += count
print(f"{len(inputs)} inputs\n{'lines':>14} {'branches':>19}  file")
for name, (lines, all_lines, branches, all_branches) in sorted(
    rows.items(), key=lambda row: (row[0].startswith("dependencies/"), row[0])
):
    print(
        f"{lines:5}/{all_lines:<5} {100 * lines // all_lines:3}%"
        f" {branches:5}/{all_branches:<5} {100 * branches // all_branches:3}%  {name}"
    )
# Only the project's own source is there.
print(f"\nwrote {output}; for pages with the source:\ngenhtml --branch-coverage --synthesize-missing"
      f" --ignore-errors source,source -o DIRECTORY {output}")
