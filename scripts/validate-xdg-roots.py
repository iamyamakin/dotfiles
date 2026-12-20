#!/usr/bin/env python3
"""Check every user XDG root before a role creates, chmods or removes files."""

import os
from os.path import samestat
from pathlib import Path
import sys


def validate(home, roots):
    # As root the uid check below would match system directories, so refuse outright.
    if os.geteuid() == 0:
        raise ValueError("Refusing to manage XDG roots as root; run as the owning user")
    if not home.is_absolute() or not home.is_dir() or home.resolve() == Path("/"):
        raise ValueError(f"HOME must name the user's home directory: {home}")
    home = home.resolve()
    protected = [directory.stat() for directory in (home, *home.parents)]
    resolved_roots = []
    for root in roots:
        if not root.is_absolute():
            raise ValueError(f"XDG root must be an absolute path: {root}")
        for parent in (root, *root.parents):
            if (parent.is_symlink() or parent.exists()) and not parent.is_dir():
                raise ValueError(f"XDG root has an unusable directory component: {parent}")
        resolved = root.resolve()
        if resolved.exists():
            identity = resolved.stat()
            if any(samestat(identity, entry) for entry in protected):
                raise ValueError(f"XDG root must not be HOME or an ancestor of HOME: {root}")
            if identity.st_uid != os.getuid():
                raise ValueError(f"XDG root must be owned by the current user: {root}")
        else:
            parent = resolved.parent
            while not parent.exists():
                parent = parent.parent
            if not parent.is_dir() or parent.stat().st_uid != os.getuid():
                raise ValueError(f"XDG root must be created under a directory owned by the current user: {root}")
        resolved_roots.append(resolved)
    # Coinciding or nested roots would overlap managed trees and runtime removals.
    for index, first in enumerate(resolved_roots):
        for second in resolved_roots[index + 1:]:
            if first == second or first in second.parents or second in first.parents:
                raise ValueError(f"XDG roots must not coincide or nest: {first} and {second}")


if __name__ == "__main__":
    try:
        validate(Path(sys.argv[1]), map(Path, sys.argv[2:]))
    except (OSError, RuntimeError, ValueError) as error:
        sys.exit(str(error))
