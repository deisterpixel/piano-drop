"""Collects the licenses of everything build.sh puts into the app. Usage: licenses.py SITE_PACKAGES PYTHON_LICENSE TRANSKUN_LICENSE"""
import sys
from importlib.metadata import distributions
from pathlib import Path

packages, python, transkun = map(Path, sys.argv[1:])
print("Piano Drop is built with the following software.\n")
parts = [("Transkun, piano transcription model and code", [transkun]), ("Python", [python])]
missing = []
for package in sorted(distributions(path=[str(packages)]), key=lambda d: d.metadata["Name"].lower()):
    name = f'{package.metadata["Name"]} {package.version}'
    files = [Path(package.locate_file(f)) for f in package.files or []
             if ".dist-info" in str(f) and any(w in Path(f).name.upper() for w in ("LICEN", "NOTICE", "COPYING"))]
    files = [f for f in files if f.is_file()]
    parts.append((name, files))
    if not files:
        missing.append(name)
for name, files in parts:
    print("=" * 72 + f"\n{name}\n" + "=" * 72 + "\n")
    for text in dict.fromkeys(f.read_text(errors="replace").strip() for f in files):
        print(text + "\n")
if missing:
    sys.exit("No license file found for " + ", ".join(missing))
