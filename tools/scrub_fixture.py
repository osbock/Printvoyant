#!/usr/bin/env python3
"""Scrub private values out of a JSON response captured from a real printer
before it is committed as a test fixture.

Always replaced: IPv4 addresses, UUIDs and MAC addresses.
Also replaced: every OLD=NEW pair given with --replace (file names, serials,
host names...). Matching is case-sensitive and applies to keys and values.

Usage:
  tools/scrub_fixture.py IN.json OUT.json --replace earrings10=example_part
"""
import argparse
import json
import re
import sys

PATTERNS = [
    (re.compile(r"\b(?:\d{1,3}\.){3}\d{1,3}\b"), "192.0.2.10"),  # TEST-NET-1
    (re.compile(r"\b[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-"
                r"[0-9a-fA-F]{4}-[0-9a-fA-F]{12}\b"),
     "00000000-0000-4000-8000-000000000000"),
    (re.compile(r"\b(?:[0-9a-fA-F]{2}:){5}[0-9a-fA-F]{2}\b"), "02:00:00:00:00:00"),
]


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__,
                                 formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("src")
    ap.add_argument("dst")
    ap.add_argument("--replace", action="append", default=[], metavar="OLD=NEW")
    args = ap.parse_args()

    text = open(args.src, encoding="utf-8").read()
    for pair in args.replace:
        old, sep, new = pair.partition("=")
        if not sep or not old:
            ap.error(f"--replace needs OLD=NEW, got {pair!r}")
        text = text.replace(old, new)
    for rx, repl in PATTERNS:
        text = rx.sub(repl, text)

    data = json.loads(text)  # fails loudly if a replacement broke the JSON
    with open(args.dst, "w", encoding="utf-8") as f:
        json.dump(data, f, indent=1, ensure_ascii=False)
        f.write("\n")
    return 0


if __name__ == "__main__":
    sys.exit(main())
