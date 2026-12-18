"""Read the public version and prepare one version change per release batch."""
from pathlib import Path
import argparse
import re

ROOT = Path(__file__).resolve().parents[1]
VERSION = ROOT / "VERSION"


def release_version():
    value = VERSION.read_text().strip()
    match = re.fullmatch(r"(\d+\.\d+\.\d+)\+([1-9]\d*)", value)
    if not match:
        raise ValueError("VERSION must contain major.minor.patch+build")
    return match.groups()


def next_beta():
    # Retain the existing Beta sequence even in a fresh checkout.
    counter = ROOT / "build" / "last-beta"
    previous = int(counter.read_text()) if counter.exists() else 45
    for app in (ROOT / "dist").glob("Contexts Beta *.app"):
        suffix = app.stem.removeprefix("Contexts Beta ")
        if suffix.isdecimal():
            previous = max(previous, int(suffix))
    return str(previous + 1)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--bump", choices=("patch", "minor", "major"), help="write the next public version to VERSION")
    args = parser.parse_args()
    version, build = release_version()
    if args.bump:
        parts = list(map(int, version.split(".")))
        index = ("major", "minor", "patch").index(args.bump)
        parts[index] += 1
        parts[index + 1:] = [0] * (2 - index)
        version = ".".join(map(str, parts))
        build = str(int(build) + 1)
        VERSION.write_text(f"{version}+{build}\n")
    print(f"v{version} (Build {build})")


if __name__ == "__main__":
    main()
