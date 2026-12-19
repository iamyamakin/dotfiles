#!/usr/bin/env python3
"""Check the repository's inline links, simple ATX headings and shell examples offline."""
from pathlib import Path
import re
import subprocess
import sys
from urllib.parse import unquote, urlsplit

ROOT = Path(__file__).resolve().parents[1]
DOCS = ("README.md", "AGENTS.md", "roles/nvim/AGENTS.md")


def anchors(path):
    # Match GitHub fragments for the simple headings used in these guides.
    result = set()
    for title in re.findall(r"^#{1,6} +(.+)$", path.read_text(), re.M):
        base = re.sub(r"[^\w -]", "", title.lower().strip()).replace(" ", "-")
        slug = base
        index = 0
        while slug in result:
            index += 1
            slug = f"{base}-{index}"
        result.add(slug)
    return result


def check_document(path, targets):
    text = path.read_text()
    for link in re.findall(r"\]\(([^)\s]+)\)", text):
        url = urlsplit(link)
        if url.scheme or url.netloc:
            continue
        dest = (path.parent / unquote(url.path)).resolve() if url.path else path
        if ROOT not in (dest, *dest.parents) or not dest.exists():
            yield f"missing or non-repository destination {link}"
        elif url.fragment and (not dest.is_file() or unquote(url.fragment) not in anchors(dest)):
            yield f"unknown heading {link}"

    for target in set(re.findall(r"(?:^|`)make +([\w-]+)", text, re.M)):
        if target not in targets:
            yield f"unknown Make target {target}"
    for name in set(re.findall(r"\btest-[\w-]+\.(?:py|sh|lua|swift)\b", text)):
        if not (ROOT / "scripts" / name).is_file():
            yield f"missing scripts/{name}"

    for block in re.finditer(r"^```(sh|bash)\n(.*?)^```$", text, re.M | re.S):
        shell, source = block.groups()
        # Never run examples or source interactive shell configuration.
        result = subprocess.run([shell, "-n"], input=source, text=True, capture_output=True,
                                env={"PATH": "/usr/bin:/bin"})
        if result.returncode:
            line = text.count("\n", 0, block.start()) + 1
            yield f"invalid shell example at line {line}: {result.stderr.strip()}"


def main():
    targets = set(re.findall(r"^([\w-]+):", (ROOT / "Makefile").read_text(), re.M))
    errors = []
    for name in DOCS:
        path = ROOT / name
        if not path.is_file():
            errors.append(f"Missing required document {name}")
            continue
        errors.extend(f"{name}: {error}" for error in check_document(path, targets))
    if errors:
        sys.exit("\n".join(errors))
    print(f"PASS: local links, anchors, Make targets, test paths and shell syntax in {len(DOCS)} documents")


if __name__ == "__main__":
    main()
