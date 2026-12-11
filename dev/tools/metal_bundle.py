"""Writes a kernel source with its quoted includes inlined, for the system's
Metal compiler, which builds kernels from source at startup with no include
path (runtime/metal/SourceLibrary.hpp).

    metal_bundle.py SOURCE OUTPUT [--include-dir DIR]... [--depfile FILE]

Each quoted header is inlined once, where it is first included: every header
of runtime/metal is #pragma once. #line directives keep the compiler's
messages on the original files. Angle-bracket includes stay as written.
Runs on the Command Line Tools' Python 3.9.
"""

import argparse
import re
import sys
from pathlib import Path

INCLUDE = re.compile(r'^\s*#\s*include\s+"([^"]+)"')
PRAGMA_ONCE = re.compile(r"^\s*#\s*pragma\s+once\b")


def resolve(name, including, include_dirs):
    for directory in [including.parent, *include_dirs]:
        candidate = directory / name
        if candidate.is_file():
            return candidate.resolve()
    raise FileNotFoundError(f'{including}: cannot find "{name}"')


def bundle(path, include_dirs, seen, out, root):
    seen.add(path)
    shown = path.relative_to(root) if path.is_relative_to(root) else path
    out.append(f'#line 1 "{shown}"\n')
    for number, line in enumerate(path.read_text().splitlines(keepends=True), 1):
        if PRAGMA_ONCE.match(line):
            out.append("\n")
            continue
        match = INCLUDE.match(line)
        if not match:
            out.append(line if line.endswith("\n") else line + "\n")
            continue
        header = resolve(match.group(1), path, include_dirs)
        if header not in seen:
            bundle(header, include_dirs, seen, out, root)
            out.append(f'#line {number + 1} "{shown}"\n')
        else:
            out.append("\n")


def main():
    parser = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    parser.add_argument("source", type=Path)
    parser.add_argument("output", type=Path)
    parser.add_argument("--include-dir", type=Path, action="append", default=[])
    parser.add_argument("--depfile", type=Path)
    args = parser.parse_args()
    root = Path.cwd().resolve()
    seen = set()
    out = []
    bundle(args.source.resolve(), [d.resolve() for d in args.include_dir], seen, out, root)
    args.output.parent.mkdir(parents=True, exist_ok=True)
    temporary = args.output.with_suffix(".tmp")
    temporary.write_text("".join(out))
    temporary.replace(args.output)
    if args.depfile:
        inputs = sorted(str(p.relative_to(root)) for p in seen if p.is_relative_to(root))
        args.depfile.write_text(f"{args.output}: " + " ".join(inputs) + "\n")
    return 0


if __name__ == "__main__":
    sys.exit(main())
