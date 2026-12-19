#!/usr/bin/env bash
# Remove only the exact bootstrap lines for this Homebrew installation.
# Keep file permissions and never overwrite/delete an operator's backup file.
set -euo pipefail
profile=${1:?profile required}
brew=${2:?brew binary required}
[ -f "$profile" ] || exit 0
line='eval "$('"$brew"' shellenv)"'
grep -Fxq -- "$line" "$profile" || exit 0
scratch=$(mktemp "${profile}.dotfiles.XXXXXX")
trap 'rm -f "$scratch"' EXIT
status=0
grep -Fvx -- "$line" "$profile" > "$scratch" || status=$?
[ "$status" -le 1 ] || exit "$status"
# The analytics line is shared by all brew installations; preserve it when another
# shellenv remains, and match complete lines so comments/other exports survive.
if ! grep -Eq '^eval "\$\(.+ shellenv\)"$' "$scratch"; then
    cp "$scratch" "$scratch.filtered"
    trap 'rm -f "$scratch" "$scratch.filtered"' EXIT
    status=0
    grep -Fvx 'export HOMEBREW_NO_ANALYTICS=1' "$scratch.filtered" > "$scratch" || status=$?
    [ "$status" -le 1 ] || exit "$status"
fi
cat "$scratch" > "$profile"
