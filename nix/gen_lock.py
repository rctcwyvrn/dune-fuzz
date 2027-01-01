"""Generate janestreet-lock.json from a checkout of janestreet/opam-repository.

usage: gen_lock.py OPAM_REPO_DIR VERSION > janestreet-lock.json
"""

import json
import re
import sys
from pathlib import Path


def parse_opam(text):
    depends = re.search(r"^depends:\s*\[(.*?)^\]", text, re.S | re.M)
    body = re.sub(r"\{[^}]*\}", "", depends.group(1)) if depends else ""
    url_section = text[text.index("url {") :]
    return {
        "url": re.search(r'"(https://[^"]+)"', url_section).group(1),
        "sha256": re.search(r"sha256=([0-9a-f]{64})", url_section).group(1),
        "deps": sorted(re.findall(r'"([^"]+)"', body)),
    }


if __name__ == "__main__":
    repo, version = sys.argv[1:]
    packages = {
        opam.parent.parent.name: parse_opam(opam.read_text())
        for opam in Path(repo).glob(f"packages/*/*.{version}/opam")
    }
    lock = {"version": version, "packages": dict(sorted(packages.items()))}
    json.dump(lock, sys.stdout, indent=1)
    print()
