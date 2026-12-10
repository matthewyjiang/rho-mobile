#!/usr/bin/env python3
"""Fail on raw numeric layout lengths in the app's SwiftUI sources.

Layout lengths belong in apple/Rho/Sources/Design.swift. A raw exception is
allowed only with `// layout: <why>` on the same line or the line before it.
"""

from __future__ import annotations

import re
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SOURCES = ROOT / "apple" / "Rho" / "Sources"
DESIGN = SOURCES / "Design.swift"
# Fixture pictures draw the pixels of fixture images; their coordinates are
# the fixture's content, not app layout.
FIXTURE_GEOMETRY = {SOURCES / "Mockups" / "FixturePictures.swift"}

NUMBER = re.compile(r"(?<![A-Za-z_])\d+(?:\.\d+)?(?![A-Za-z_])")
CALLS = (
    "padding",
    "frame",
    "offset",
    "lineSpacing",
    "inset",
    "listRowInsets",
    "aspectRatio",
    "font",
    "CGRect",
    "CGSize",
    "CGPoint",
    "EdgeInsets",
    "UIEdgeInsets",
    "fontScaled",
    "LayoutLength",
)
ARGUMENTS = ("spacing", "cornerRadius", "lineWidth", "minLength")


def stripped(text: str) -> str:
    """Blank comments and string contents, preserving offsets and newlines."""
    out = list(text)
    i = 0
    state = "code"
    block_depth = 0
    while i < len(text):
        c = text[i]
        n = text[i + 1] if i + 1 < len(text) else ""
        if state == "code":
            if c == "/" and n == "/":
                out[i] = out[i + 1] = " "
                i += 2
                state = "line"
                continue
            if c == "/" and n == "*":
                out[i] = out[i + 1] = " "
                i += 2
                state = "block"
                block_depth = 1
                continue
            if c == '"':
                out[i] = " "
                i += 1
                state = "string"
                continue
        elif state == "line":
            if c == "\n":
                state = "code"
            else:
                out[i] = " "
        elif state == "block":
            if c == "/" and n == "*":
                out[i] = out[i + 1] = " "
                block_depth += 1
                i += 2
                continue
            if c == "*" and n == "/":
                out[i] = out[i + 1] = " "
                block_depth -= 1
                i += 2
                if block_depth == 0:
                    state = "code"
                continue
            if c != "\n":
                out[i] = " "
        elif state == "string":
            if c == "\\":
                out[i] = " "
                if i + 1 < len(text) and text[i + 1] != "\n":
                    out[i + 1] = " "
                i += 2
                continue
            if c == '"':
                out[i] = " "
                state = "code"
            elif c != "\n":
                out[i] = " "
        i += 1
    return "".join(out)


def line_number(text: str, index: int) -> int:
    return text.count("\n", 0, index) + 1


def allowed(lines: list[str], line: int) -> bool:
    here = lines[line - 1]
    before = lines[line - 2] if line > 1 else ""
    return any(re.search(r"// layout:\s*\S", source) for source in (here, before))


def balanced_call(text: str, open_paren: int) -> int:
    depth = 0
    for i in range(open_paren, len(text)):
        if text[i] in "([{":
            depth += 1
        elif text[i] in ")]}":
            depth -= 1
            if depth == 0:
                return i
    return len(text) - 1


def argument_end(text: str, start: int) -> int:
    depth = 0
    for i in range(start, len(text)):
        c = text[i]
        if c in "([{":
            depth += 1
        elif c in ")]}":
            if depth == 0:
                return i
            depth -= 1
        elif c == "," and depth == 0:
            return i
        elif c == "\n" and depth == 0:
            return i
    return len(text)


def hits_in(path: Path) -> list[str]:
    original = path.read_text()
    lines = original.splitlines()
    text = stripped(original)
    hits: list[tuple[int, int, str]] = []

    def add_numbers(start: int, end: int) -> None:
        for match in NUMBER.finditer(text, start, end):
            line = line_number(text, match.start())
            if not allowed(lines, line):
                hits.append((match.start(), line, lines[line - 1].strip()))

    for name in CALLS:
        pattern = rf"(?<![A-Za-z0-9_])\.{name}\s*\(" if name[0].islower() else rf"(?<![A-Za-z0-9_]){name}\s*\("
        for match in re.finditer(pattern, text):
            open_paren = text.find("(", match.start())
            close = balanced_call(text, open_paren)
            add_numbers(open_paren + 1, close)

    for name in ARGUMENTS:
        for match in re.finditer(rf"(?<![A-Za-z0-9_]){name}\s*:", text):
            start = match.end()
            while start < len(text) and text[start].isspace():
                start += 1
            add_numbers(start, argument_end(text, start))

    for match in re.finditer(r"@ScaledMetric(?:\([^=\n]*\))?\s+(?:private\s+)?var\s+[A-Za-z_][A-Za-z0-9_]*\s*=\s*", text):
        add_numbers(match.end(), argument_end(text, match.end()))

    for match in re.finditer(r"PictureMetrics\.scaled\s*\(", text):
        open_paren = text.find("(", match.start())
        close = balanced_call(text, open_paren)
        add_numbers(open_paren + 1, close)

    try:
        shown = path.relative_to(ROOT)
    except ValueError:
        shown = path
    return [f"{shown}:{line}: raw layout number: {source}" for _, line, source in sorted(hits)]


def check(sources: Path) -> list[str]:
    failures: list[str] = []
    for path in sorted(sources.rglob("*.swift")):
        if path != DESIGN and path not in FIXTURE_GEOMETRY:
            failures.extend(hits_in(path))
    return failures


def self_test() -> int:
    literal = "import SwiftUI\nstruct Bad: View { var body: some View { Text(\"x\").padding(12) } }\n"
    marked = "import SwiftUI\nstruct Ok: View { var body: some View { Text(\"x\").padding(12) } } // layout: test fixture\n"
    unreasoned = "import SwiftUI\nstruct Bad: View { var body: some View { Text(\"x\").padding(12) } } // layout:\n"
    with tempfile.TemporaryDirectory() as directory:
        root = Path(directory)
        bad = root / "Bad.swift"
        good = root / "Good.swift"
        empty = root / "Empty.swift"
        bad.write_text(literal)
        good.write_text(marked)
        empty.write_text(unreasoned)
        if not hits_in(bad):
            print("self-test failed: a literal did not fail", file=sys.stderr)
            return 1
        if hits_in(good):
            print("self-test failed: a marked literal failed", file=sys.stderr)
            return 1
        if not hits_in(empty):
            print("self-test failed: a marker without a reason did not fail", file=sys.stderr)
            return 1
    return 0


def main() -> int:
    if "--self-test" in sys.argv:
        return self_test()
    failures = check(SOURCES)
    if failures:
        print("raw layout numbers outside Design.swift:", file=sys.stderr)
        for failure in failures:
            print(failure, file=sys.stderr)
        print("use a Design.swift token, the native default, or `// layout: <why>`", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
