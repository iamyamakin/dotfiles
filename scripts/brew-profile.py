#!/usr/bin/env python3
"""Remove the exact shell initialization installed by this bootstrap."""
import argparse
import fcntl
import hashlib
import json
import os
from pathlib import Path
import shlex
import sys
import tempfile

PROFILES = (".bash_profile", ".bashrc", ".zprofile", ".zshrc")


def checksum(data):
    return hashlib.sha256(data).hexdigest()


def shellenv_command(brew):
    return 'eval "$(' + shlex.quote(brew) + ' shellenv)"'


def install(profile, record, brew):
    command = shellenv_command(brew)
    data = profile.read_bytes() if profile.exists() else b""
    if command.encode() in data.splitlines():
        return
    if record.exists():
        entry = json.loads(record.read_text())
        if checksum(data) != entry["before"]:
            print(f"Preserving modified Homebrew initialization in {profile}")
            return
    else:
        block = "# dotfiles Homebrew\nexport HOMEBREW_NO_ANALYTICS=1\n" + command + "\n"
        if data and not data.endswith(b"\n"):
            block = "\n" + block
        entry = {"before": checksum(data), "block": block, "created": not os.path.lexists(profile)}
        record.parent.mkdir(mode=0o700, exist_ok=True)
        with tempfile.NamedTemporaryFile(mode="w", dir=record.parent, delete=False) as out:
            json.dump(entry, out)
        os.replace(out.name, record)
    with profile.open("ab") as out:
        out.write(entry["block"].encode())


def uninstall(profile, record, brew):
    if not record.exists():
        if not profile.is_file():
            return
        command = shellenv_command(brew)
        try:
            with profile.open("rb") as lines:
                found = any(line.rstrip(b"\r\n") == command.encode() for line in lines)
        except OSError as exc:
            print(f"Check {profile} for Homebrew initialization: {exc}", file=sys.stderr)
            return
        if found:
            print(f"Untracked Homebrew initialization in {profile}. "
                  f"Remove this line if the installation is gone: {command}", file=sys.stderr)
        return
    entry = json.loads(record.read_text())
    if profile.exists():
        data = profile.read_bytes()
        block = entry["block"].encode()
        if data.count(block) == 1:
            before, after = data.split(block)
            if block.startswith(b"\n") and after:
                before += b"\n"
            if not before and not after and entry["created"] and not profile.is_symlink():
                profile.unlink()
            else:
                with profile.open("r+b") as out:
                    out.write(before + after)
                    out.truncate()
        elif checksum(data) != entry["before"]:
            print(f"Preserving modified Homebrew initialization in {profile}")
            return
    record.unlink()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("action", choices=("install", "uninstall"))
    parser.add_argument("profile", type=Path, nargs="?")
    parser.add_argument("brew")
    args = parser.parse_args()
    home = Path.home()
    state = home / ".dotfiles-ownership"
    if (args.action == "install" and args.profile not in [home / name for name in PROFILES]) or state.is_symlink():
        parser.error("expected a login profile under HOME and a private ownership directory")
    lock = os.open(home, os.O_RDONLY)
    try:
        fcntl.flock(lock, fcntl.LOCK_EX)
        for name in PROFILES:
            record = state / ("brew-profile-" + checksum(os.fsencode(args.brew)) + name)
            if record.is_symlink():
                raise ValueError(f"Invalid state file: {record}")
            if args.action == "uninstall":
                uninstall(home / name, record, args.brew)
            elif args.profile.name == name:
                install(args.profile, record, args.brew)
        if args.action == "uninstall" and state.is_dir() and not any(state.iterdir()):
            state.rmdir()
    finally:
        os.close(lock)


if __name__ == "__main__":
    main()
