#!/usr/bin/env bash
# Regression test for scripts/remove-prefix.sh: every documented refusal branch, with sudo
# shimmed to a logger so nothing is ever deleted. Run from anywhere; needs only bash and stat.
# Exit 0 when every case behaves; non-zero and a table of failures otherwise.
set -euo pipefail

HERE=$(cd "$(dirname "$0")" && pwd -P)
SCRIPT="$HERE/remove-prefix.sh"
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT

# The allowed fixture is the dedicated per-user prefix $HOME/.linuxbrew (HOME=$T/home).
# It is a safe temporary directory; sudo is shimmed so nothing is ever deleted.
mkdir -p "$T/shim" "$T/home/.linuxbrew" "$T/home/sub" "$T/emptyhome" "$T/elsewhere" "$T/symhome"
mkdir -p "$T/physical-parent/home"
printf '#!/bin/sh\necho "SUDO $*" >> "$RM_LOG"\n' > "$T/shim/sudo"
chmod +x "$T/shim/sudo"
ln -s "$T/home" "$T/home_link"
ln -s / "$T/root_link"
ln -s "$T/physical-parent/home" "$T/aliased_home"
# A symlink component that redirects the dedicated prefix elsewhere must be refused.
ln -s "$T/elsewhere" "$T/symhome/.linuxbrew"

fail=0
# run <expected-exit> <expected-sudo-calls> <label> <prefix> [assume_yes]
run() {
    local want_rc=$1 want_sudo=$2 label=$3 prefix=$4 yes=${5:-} home=${6:-$T/home}
    export RM_LOG="$T/rm.log"; : > "$RM_LOG"
    local rc=0
    HOME="$home" PATH="$T/shim:$PATH" DOTFILES_ASSUME_YES="$yes" \
        bash "$SCRIPT" "$prefix" </dev/null >/dev/null 2>&1 || rc=$?
    local got_sudo; got_sudo=$(wc -l < "$RM_LOG" | tr -d ' ')
    if [ "$rc" = "$want_rc" ] && [ "$got_sudo" = "$want_sudo" ]; then
        printf '  ok   %-34s exit=%s sudo=%s\n' "$label" "$rc" "$got_sudo"
    else
        printf '  FAIL %-34s exit=%s (want %s) sudo=%s (want %s)\n' "$label" "$rc" "$want_rc" "$got_sudo" "$want_sudo"
        fail=1
    fi
}

# Run the complete matrix against native stat and both stat command interfaces. The
# GNU shim reproduces the failed BSD probe's polluted stdout, then returns a valid
# GNU identity; no sudo/rm command can reach the host.
NATIVE_STAT=$(command -v stat)
NATIVE_STYLE=bsd
if "$NATIVE_STAT" -L -c '%d:%i' "$T" >/dev/null 2>&1; then NATIVE_STYLE=gnu; fi
export NATIVE_STAT NATIVE_STYLE
cat > "$T/shim/stat" <<'SH'
#!/usr/bin/env bash
if [ "${STAT_MODE:-native}" = fail ]; then
    echo 'partial identity'; exit 1
fi
if [ "${STAT_MODE:-native}" = malformed ]; then
    echo 'not-an-identity'; exit 0
fi
if [ "${STAT_MODE:-native}" = ancestor_fail ] && [ "$4" = "$STAT_FAIL_PATH" ]; then
    echo 'partial identity'; exit 1
fi
case "${STAT_MODE:-native}" in
    gnu)
        if [ "$2" = -f ]; then echo "File: $4"; exit 1; fi ;;
    bsd)
        if [ "$2" != -f ]; then exit 1; fi ;;
    *) exec "$NATIVE_STAT" "$@" ;;
esac
if [ "$NATIVE_STYLE" = gnu ]; then
    exec "$NATIVE_STAT" -L -c '%d:%i' "$4"
fi
exec "$NATIVE_STAT" -L -f '%d:%i' "$4"
SH
chmod +x "$T/shim/stat"

H="$T/home"
L="$T/home/.linuxbrew"
for STAT_MODE in native gnu bsd; do
export STAT_MODE
echo "stat interface: $STAT_MODE"
echo "refusals (exit 1, sudo never reached):"
run 1 0 "empty"                    ""                 1
run 1 0 "relative '.'"             "."                1
run 1 0 "relative 'foo'"           "foo"              1
run 1 0 "root /"                   "/"                1
run 1 0 "root //"                  "//"               1
run 1 0 "root ///"                 "///"              1
run 1 0 "\$HOME"                   "$H"               1
run 1 0 "\$HOME/"                  "$H/"              1
run 1 0 "\$HOME//"                 "$H//"             1
run 1 0 "\$HOME/."                 "$H/."             1
run 1 0 "\$HOME/../home"           "$H/../home"       1
run 1 0 "symlink to \$HOME"        "$T/home_link"     1
if [ -d /usr/local ]; then run 1 0 "shared /usr/local" /usr/local 1; fi
run 1 0 "shared /usr" /usr 1
run 1 0 "symlink to root"          "$T/root_link"     1
run 1 0 "ancestor of \$HOME"       "$T"               1
run 1 0 "ancestor: /"              "/"                1
run 1 0 "physical ancestor of HOME alias" "$T/physical-parent" 1 "$T/aliased_home"
# Allowlist: system trees and non-dedicated paths are refused even when absent.
run 1 0 "system /usr/bin"          /usr/bin           1
run 1 0 "system /etc"              /etc               1
run 1 0 "system /System"           /System            1
run 1 0 "system /var"              /var               1
run 1 0 "system /opt/homebrew"     /opt/homebrew      1
run 1 0 "not dedicated \$HOME/.homebrew" "$H/.homebrew" 1
run 1 0 "arbitrary temp dir"       "$T/elsewhere"     1
run 1 0 "symlink redirect of dedicated prefix" "$T/symhome/.linuxbrew" 1 "$T/symhome"
# case-insensitive filesystems only: a different spelling of the same directory
if [ -d "$(echo "$H" | tr '[:lower:]' '[:upper:]')" ] 2>/dev/null; then
    run 1 0 "\$HOME in other case"     "$(echo "$H" | tr '[:lower:]' '[:upper:]')" 1
fi
echo "confirmation gate:"
run 1 0 "dedicated, non-tty, no bypass"  "$L"
run 1 0 "dedicated, ASSUME_YES=0"        "$L"         0
run 1 0 "dedicated, ASSUME_YES=yes"      "$L"         yes
echo "happy path (exit 0, exactly one sudo rm):"
run 0 1 "dedicated + ASSUME_YES=1"       "$L"         1
grep -q "SUDO rm -rf $L" "$RM_LOG" || { echo "  FAIL sudo received wrong args: $(cat "$RM_LOG")"; fail=1; }
run 0 0 "absent dedicated prefix (no-op)" "$T/emptyhome/.linuxbrew" 1 "$T/emptyhome"
run 1 0 "absent non-dedicated prefix"  "$T/nope"        1

done
export STAT_MODE=ancestor_fail
STAT_FAIL_PATH=$(cd "$T/home" && pwd -P)
export STAT_FAIL_PATH
run 1 0 "HOME identity fails closed" "$L" 1
for STAT_MODE in fail malformed; do
    export STAT_MODE
    run 1 0 "stat $STAT_MODE fails closed" "$L" 1
done

[ "$fail" = 0 ] && echo "ALL GUARD CASES PASS" || { echo "GUARD TEST FAILED"; exit 1; }
