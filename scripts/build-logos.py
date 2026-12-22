#!/usr/bin/env python3
"""Writes the app's provider logos from rho-ui's.

    scripts/build-logos.py

Reads assets/logos of the rho-ui that Cargo.lock builds, lobe-icons' SVGs
filed by rho-ui-core's `Mark::name`, and writes each as an image set of
apple/Rho/Resources/Logos.xcassets, with their license beside it. Run it
when rho-ui-core gains a mark.

iOS's SVG renderer draws some of the originals wrong or not at all, so each
is respelled, its shape the same: an arc's flags are separated from the
numbers after them ("0 01-4" is "0 0 1 -4"), and an alpha mask becomes the
luminance mask it equals, white in place of the text's color.
"""

import json
import re
import shutil
import subprocess
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
RESOURCES = ROOT / "apple/Rho/Resources"
LICENSE = "LICENSE-lobe-icons"
INFO = {"author": "xcode", "version": 1}

NUMBER = r"[-+]?(?:\d+\.?\d*|\.\d+)(?:[eE][-+]?\d+)?"
SEP = r"[\s,]*"
ARC = re.compile(
    rf"{SEP}({NUMBER}){SEP}({NUMBER}){SEP}({NUMBER}){SEP}([01]){SEP}([01]){SEP}({NUMBER}){SEP}({NUMBER})"
)


def arcs(match: re.Match) -> str:
    """The arcs of one command, each number and flag apart."""
    command, body = match[1], match[2]
    out, at = [], 0
    while body[at:].strip(" ,\n"):
        arc = ARC.match(body, at)
        if not arc:
            raise ValueError(f"not an arc: {body[at:]!r}")
        out.append(" ".join(arc.groups()))
        at = arc.end()
    return command + " ".join(out)


def respelled(svg: str) -> str:
    svg = re.sub(
        r'(?<= d=")[^"]*',
        lambda path: re.sub(r"([aA])([^a-zA-Z]*)", arcs, path[0]),
        svg,
    )
    if "mask-type:alpha" in svg:
        svg = svg.replace(' style="mask-type:alpha"', "")
        svg = svg.replace('stop-color="currentColor"', 'stop-color="white"')
    return svg


def rho_ui() -> Path:
    metadata = subprocess.run(
        ["cargo", "metadata", "--locked", "--format-version", "1"],
        cwd=ROOT, check=True, stdout=subprocess.PIPE,
    ).stdout
    core = next(p for p in json.loads(metadata)["packages"] if p["name"] == "rho-ui-core")
    return Path(core["manifest_path"]).parents[2]


def write_contents(folder: Path, contents: dict) -> None:
    text = json.dumps({**contents, "info": INFO}, indent=2)
    (folder / "Contents.json").write_text(text + "\n")


def main() -> None:
    originals = rho_ui() / "assets/logos"
    catalog = RESOURCES / "Logos.xcassets"
    shutil.rmtree(catalog, ignore_errors=True)
    logos = catalog / "Logos"
    logos.mkdir(parents=True)
    write_contents(catalog, {})
    write_contents(logos, {"properties": {"provides-namespace": True}})
    for original in sorted(originals.glob("*.svg")):
        image = logos / f"{original.stem}.imageset"
        image.mkdir()
        (image / original.name).write_text(respelled(original.read_text()))
        write_contents(image, {
            "images": [{"filename": original.name, "idiom": "universal"}],
            "properties": {
                "preserves-vector-representation": True,
                "template-rendering-intent": "template",
            },
        })
    shutil.copyfile(originals / LICENSE, RESOURCES / LICENSE)


if __name__ == "__main__":
    main()
