#!/usr/bin/env python3
"""Run the inventory's macOS cask changes in the foreground, with the user's tty."""
import argparse
import json
import os
import platform
import subprocess


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("state", choices=("present", "absent"))
    parser.add_argument("brew")
    args = parser.parse_args()
    if platform.system() != "Darwin":
        raise SystemExit("The personal cask inventory requires macOS")
    # Uninstall must still restore configs after Homebrew is already gone.
    if args.state == "absent" and not os.access(args.brew, os.X_OK):
        return

    host = json.loads(subprocess.check_output(["ansible-inventory", "--host", "localhost"]))
    if not host["brew_has_casks"]:
        return
    casks = host["brew_packages"]["casks"]
    installed = set(subprocess.check_output(
        [args.brew, "list", "--cask", "-1"], text=True
    ).splitlines())
    present = args.state == "present"
    changes = [cask for cask in casks if (cask.split("/")[-1] in installed) != present]
    if changes:
        operation = ["install", "--cask", "--adopt"] if present else ["uninstall", "--cask"]
        subprocess.run([args.brew, *operation, *changes], check=True)


if __name__ == "__main__":
    main()
