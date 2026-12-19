#!/usr/bin/env python3
"""Enforce the owner's commit style; invoked by the lefthook commit-msg hook."""
import re
import sys

CONVENTIONAL = re.compile(
    r"^(feat|fix|chore|docs|style|refactor|perf|test|build|ci|revert)"
    r"(\([^)]*\))?!?: ", re.IGNORECASE)
TRAILER = re.compile(r"^(co-authored-by|claude-session):", re.IGNORECASE)
GENERATED = re.compile(r"^generated with\b", re.IGNORECASE)
MAX_SUBJECT = 100
SCISSORS = "# ------------------------ >8 ------------------------"


def clean_message(text):
    """Drop comment lines and the verbose-commit scissors tail."""
    lines = []
    for line in text.splitlines():
        if line.startswith(SCISSORS):
            break
        if line.startswith("#"):
            continue
        lines.append(line)
    return "\n".join(lines).strip("\n")


def check(message):
    errors = []
    lines = message.splitlines()
    subject = lines[0] if lines else ""
    if not subject.strip():
        return ["commit subject is empty"]
    if subject != subject.strip():
        errors.append("commit subject has leading or trailing whitespace")
    # git's own autosquash machinery rewrites these subjects later.
    if subject.startswith(("fixup!", "squash!", "amend!")):
        return errors
    if CONVENTIONAL.match(subject):
        errors.append("no conventional prefixes (feat:, fix(nvim):, ...); "
                      "start with a capitalized verb")
    if not subject[0].isupper():
        errors.append("commit subject must start with a capital letter")
    if subject.endswith("."):
        errors.append("commit subject must not end with a period")
    if len(subject) > MAX_SUBJECT:
        errors.append(f"commit subject longer than {MAX_SUBJECT} characters")
    for line in lines[1:]:
        if TRAILER.match(line) or GENERATED.match(line):
            errors.append("no co-author or AI-attribution trailers")
            break
    return errors


def main():
    if len(sys.argv) != 2:
        print("usage: check-commit-msg.py <commit-msg-file>", file=sys.stderr)
        return 2
    with open(sys.argv[1], encoding="utf-8") as handle:
        message = clean_message(handle.read())
    errors = check(message)
    for error in errors:
        print(f"commit-msg: {error}", file=sys.stderr)
    return 1 if errors else 0


if __name__ == "__main__":
    sys.exit(main())
