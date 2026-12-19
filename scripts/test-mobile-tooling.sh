#!/usr/bin/env bash
# Mobile bootstrap regression checks; Apple commands are mocked, no installers run.
set -euo pipefail

REPO=$(cd "$(dirname "$0")/.." && pwd -P)
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
mkdir -p "$T/bin"
export MOBILE_TEST_LOG="$T/calls"

cat > "$T/bin/uname" <<'SH'
#!/bin/sh
case "$1" in -s) echo Darwin ;; -m) echo arm64 ;; esac
SH
cat > "$T/bin/xcode-select" <<'SH'
#!/bin/sh
printf 'xcode-select %s\n' "$*" >> "$MOBILE_TEST_LOG"
case "$1" in
    -p) test "$MOBILE_TEST_STATE" != missing ;;
    --install) exit "${MOBILE_TEST_INSTALL_EXIT:-0}" ;;
    *) exit 99 ;;
esac
SH
cat > "$T/bin/xcrun" <<'SH'
#!/bin/sh
printf 'xcrun %s\n' "$*" >> "$MOBILE_TEST_LOG"
test "$MOBILE_TEST_STATE" = installed
SH
cat > "$T/bin/sudo" <<'SH'
#!/bin/sh
printf 'sudo %s\n' "$*" >> "$MOBILE_TEST_LOG"
exit 99
SH
chmod +x "$T/bin/"*

fail=0
run() {
    local label=$1 state=$2 install_exit=$3 want_rc=$4 rc=0
    : > "$MOBILE_TEST_LOG"
    PATH="$T/bin:$PATH" MOBILE_TEST_STATE="$state" MOBILE_TEST_INSTALL_EXIT="$install_exit" \
        make --no-print-directory -C "$REPO" -o xdg-dirs xcode-install \
        > "$T/output" 2>&1 || rc=$?
    if [ "$rc" = "$want_rc" ] && ! grep -q '^sudo ' "$MOBILE_TEST_LOG"; then
        printf 'ok: %s\n' "$label"
    else
        printf 'FAIL: %s (exit %s, expected %s)\n' "$label" "$rc" "$want_rc"
        cat "$T/output" "$MOBILE_TEST_LOG"
        fail=1
    fi
}

run 'existing toolchain needs no installation' installed 0 0
if grep -q -- '--install' "$MOBILE_TEST_LOG"; then fail=1; fi
run 'GUI installation request stops bootstrap until completed' missing 0 2
if ! grep -q 'xcode-select --install' "$MOBILE_TEST_LOG"; then fail=1; fi
run 'installer request failure stops bootstrap' missing 7 2
run 'unusable selected developer directory does not pass' invalid 7 2

cd "$REPO"
poetry run python - "$REPO" "$T" <<'PY'
from pathlib import Path
import os
import subprocess
import sys

from jinja2 import Environment, StrictUndefined
import yaml

repo, fixture = map(Path, sys.argv[1:])
personal = yaml.safe_load((repo / 'inventory/group_vars/personal.yaml').read_text())
linux = yaml.safe_load((repo / 'inventory/group_vars/linux.yaml').read_text())
defaults = yaml.safe_load((repo / 'roles/zsh/defaults/main.yaml').read_text())
assert personal['brew_packages']['casks'].count('android-studio') == 1
assert 'android-studio' not in linux['brew_packages']['casks']
template = Environment(undefined=StrictUndefined).from_string(
    (repo / 'roles/zsh/templates/zshenv.j2').read_text()
)
context = {f'xdg_{name}': str(fixture / name) for name in (
    'bin_home', 'cache_home', 'config_dirs', 'config_home',
    'data_dirs', 'data_home', 'lib_home', 'state_home',
)}
env = {k: v for k, v in os.environ.items() if k not in (
    'ANDROID_AVD_HOME', 'ANDROID_HOME',
)}
for name, inventory in [('macOS', personal), ('Linux', linux)]:
    rendered = fixture / f'{name}.zshenv'
    rendered.write_text(template.render(**context, zsh_exports=inventory.get(
        'zsh_exports', defaults['zsh_exports'],
    )))
    subprocess.run(['zsh', '-n', str(rendered)], check=True)
    result = subprocess.run([
        'zsh', '-f', '-c',
        'source "$1" >/dev/null; printf "%s\\n" "$ANDROID_AVD_HOME" "$ANDROID_HOME"',
        'test', str(rendered),
    ], env=env, capture_output=True, text=True, check=True)
    expected = [str(fixture / 'config_home/.android/avd'), str(Path.home() / 'Library/Android/sdk')]
    assert result.stdout.splitlines() == (expected if name == 'macOS' else ['', '']), result.stdout
    print(f'ok: {name} rendered Android environment')
PY
if [ "$fail" != 0 ]; then exit 1; fi
echo 'MOBILE TOOLING CHECKS PASS'
