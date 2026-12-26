"""Print and enforce line coverage for SwiftPM production sources only."""
import argparse
import json
from pathlib import Path

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("report", type=Path)
parser.add_argument("--minimum", type=float, default=0)
args = parser.parse_args()
source = Path(__file__).resolve().parents[1] / "Sources"
report = json.loads(args.report.read_text())
files = {}
for item in report["data"]:
    for entry in item["files"]:
        path = Path(entry["filename"]).resolve()
        if path.is_relative_to(source):
            files[path] = entry["summary"]["lines"]
expected = set(source.rglob("*.swift")) - {source / n for n in ("PersonalRadioApp.swift", "PrototypeView.swift")}
if missing := expected - files.keys():
    parser.exit(1, f"Coverage missing SwiftPM sources: {', '.join(str(p.name) for p in sorted(missing))}\n")
print("| SwiftPM source | Covered | Executable | Line coverage |")
print("| --- | ---: | ---: | ---: |")
for path, lines in sorted(files.items()):
    print(f"| {path.relative_to(source)} | {lines['covered']} | {lines['count']} | {lines['percent']:.2f}% |")
covered = sum(lines["covered"] for lines in files.values())
total = sum(lines["count"] for lines in files.values())
if not total:
    parser.exit(1, "The Swift coverage report contains no executable production lines.\n")
percent = covered * 100 / total
print(f"| **Total** | **{covered}** | **{total}** | **{percent:.2f}%** |")
if percent < args.minimum:
    parser.exit(1, f"Swift production line coverage is below {args.minimum:g}%.\n")
