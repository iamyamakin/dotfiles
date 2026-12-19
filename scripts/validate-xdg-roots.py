#!/usr/bin/env python3
"""Check every user XDG root before a role creates, chmods or removes files."""

from os.path import samestat
from pathlib import Path
import sys


def validate(home, roots):
    if not home.is_absolute() or not home.is_dir() or home.resolve() == Path("/"):
        raise ValueError(f"HOME must name the user's home directory: {home}")
    home = home.resolve()
    protected = [directory.stat() for directory in (home, *home.parents)]
    for root in roots:
        if not root.is_absolute():
            raise ValueError(f"XDG root must be an absolute path: {root}")
        resolved = root.resolve()
        if resolved.is_dir():
            identity = resolved.stat()
            if any(samestat(identity, entry) for entry in protected):
                raise ValueError(f"XDG root must not be HOME or an ancestor of HOME: {root}")
        for parent in (root, *root.parents):
            if (parent.is_symlink() or parent.exists()) and not parent.is_dir():
                raise ValueError(f"XDG root has an unusable directory component: {parent}")


if __name__ == "__main__":
    try:
        validate(Path(sys.argv[1]), map(Path, sys.argv[2:]))
    except (OSError, RuntimeError, ValueError) as error:
        sys.exit(str(error))
