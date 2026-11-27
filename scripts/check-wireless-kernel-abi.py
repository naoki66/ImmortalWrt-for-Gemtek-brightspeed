#!/usr/bin/env python3
"""Compare sk_buff layouts from independent kernel/module DWARF, not split BTF."""
import argparse
from pathlib import Path
import re
import subprocess
import sys


def layout(pahole, path):
    result = subprocess.run([pahole, "-F", "dwarf", "-C", "sk_buff", str(path)],
                            capture_output=True, text=True)
    if result.returncode:
        raise RuntimeError(f"{path}: {result.stderr.strip()}")
    fields = {}
    for name in ("len", "tail", "end", "head", "data"):
        match = re.search(r"\b" + name + r";\s*/\*\s*(\d+)\s+(\d+)\s*\*/", result.stdout)
        if not match:
            raise RuntimeError(f"{path}: missing DWARF offset for sk_buff.{name}")
        fields[name] = tuple(map(int, match.groups()))
    match = re.search(r"/\* size:\s*(\d+)", result.stdout)
    if not match:
        raise RuntimeError(f"{path}: missing DWARF size for sk_buff")
    fields["sizeof"] = int(match.group(1))
    return fields


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--pahole", default="pahole")
    parser.add_argument("--kernel", type=Path, required=True)
    parser.add_argument("modules", type=Path, nargs="+")
    args = parser.parse_args()
    reference = layout(args.pahole, args.kernel)
    print(f"kernel: {reference}", flush=True)
    failed = False
    for module in args.modules:
        actual = layout(args.pahole, module)
        if actual != reference:
            print(f"FAIL {module}: {actual}", file=sys.stderr, flush=True)
            failed = True
        else:
            print(f"PASS {module}", flush=True)
    return int(failed)


if __name__ == "__main__":
    try:
        sys.exit(main())
    except (OSError, RuntimeError) as error:
        print(error, file=sys.stderr)
        sys.exit(1)
