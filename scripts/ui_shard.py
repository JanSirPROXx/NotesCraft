#!/usr/bin/env python3
"""Splits the iPad UI tests over several CI machines.

  python3 scripts/ui_shard.py 1 3    the xcodebuild arguments for the first of three machines

One simulator needs longer for all of them than a CI step may take. The tests are read from the
sources, so a new one is always in exactly one part and none can be forgotten."""
import glob, os, re, sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))


def ui_tests():
    found = []
    for path in sorted(glob.glob(os.path.join(ROOT, "Tests/NoteCraftUITests/*.swift"))):
        name = None
        for line in open(path, encoding="utf-8"):
            if match := re.search(r"\bclass (\w+)\s*:\s*XCTestCase\b", line):
                name = match.group(1)
            elif (match := re.search(r"\bfunc (test\w+)\s*\(", line)) and name:
                found.append(f"NoteCraftUITests/{name}/{match.group(1)}")
    return found


def main():
    part, parts = int(sys.argv[1]), int(sys.argv[2])
    if not 1 <= part <= parts:
        sys.exit("usage: ui_shard.py <part> <parts>, counted from 1")
    tests = ui_tests()
    if not tests:
        sys.exit("no UI tests found: did the folder move?")
    # Dealt out like cards: neighbours in a file take about as long as each other.
    chosen = tests[part - 1 :: parts]
    if part == 1:
        chosen = ["NoteCraftInputTests"] + chosen
    print(" ".join(f"-only-testing:{test}" for test in chosen))


if __name__ == "__main__":
    main()
