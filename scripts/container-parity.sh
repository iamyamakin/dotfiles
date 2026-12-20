#!/usr/bin/env bash
# Install/uninstall parity check, run INSIDE the Ubuntu container (see `make ubuntu-check`).
#
# Takes a filesystem manifest, installs, uninstalls, takes the manifest again, and exits 0
# only when the two match after a fixed ignore list. The comparison is `type mode path`,
# sorted. User fixtures on managed role paths are also checked for byte and symlink preservation.
#
# Growing the ignore list to force a pass defeats the check. Every entry below carries the
# reason it is there; an entry without one is a leak being hidden.
set -euo pipefail

REPO="${REPO:-$HOME/dotfiles}"
ART="${ART:-$HOME/parity}"
# The single shell-side default, equal to the Ansible default (inventory/group_vars/linux.yaml).
MINIMAL="${MINIMAL:-false}"
BREW_PREFIX="${HOMEBREW_PREFIX:?HOMEBREW_PREFIX must name the Homebrew prefix (the Dockerfile sets it)}"
mkdir -p "$ART"

ROOTS=("$HOME" /etc/xdg /usr/share /usr/local/share "$(dirname "$BREW_PREFIX")")

# Each entry is a POSIX ERE matched against a manifest line (`<type> <mode> <path>`), one per
# line with its reason beside it. Directory patterns end in (/|$) so a sibling that merely
# shares a prefix (~/.cache/pip-LEAKED, ~/.ansibleLEAKED) is still reported.
P='^[dfl] [0-7]+ '
D='^d [0-7]+ '
IGNORE_PATTERNS=(
    "${P}[^ ]*/\.cache/Homebrew(/|$)"         # brew's download cache, written by brew itself
    "${P}[^ ]*/Homebrew/Logs(/|$)"            # brew's build logs
    "${P}[^ ]*/\.linuxbrew/var/homebrew(/|$)" # brew's own state under the prefix
    "${P}[^ ]*/INSTALL_RECEIPT\.json$"        # brew's per-keg receipts
    "${P}[^ ]*/\.bash_history$"               # written by this harness's own shell
    "${P}[^ ]*/\.zsh_history$"                # same
    "${P}/etc/passwd$"                        # roles/zsh changes the login shell
    "${P}${ART}(/|$)"                         # this harness's artifacts
    "${P}${REPO}(/|$)"                        # the repo copy the harness runs from
    "${P}${HOME}/\.ansible(/|$)"              # ansible's temp and state dirs
    "${P}${HOME}/\.homebrew(/|$)"             # left by Homebrew's uninstall script
    "${P}${HOME}/\.cache/pip(/|$)"            # pip's cache from brew's from-source builds; NOT ~/.cache wholesale
    # The XDG roots: roles/xdg creates them and never removes them because they are shared with
    # every other application. Bare directory entries only; their contents are still compared.
    "${D}${HOME}/\.cache$"
    "${D}${HOME}/\.config$"
    "${D}${HOME}/\.local$"                    # parent the XDG roots hang off
    "${D}${HOME}/\.local/bin$"
    "${D}${HOME}/\.local/lib$"
    "${D}${HOME}/\.local/share$"
    "${D}${HOME}/\.local/state$"
    "${D}$(dirname "$BREW_PREFIX")$"          # created with sudo by Homebrew's installer; survives on a real machine too
)
IGNORE=$(IFS='|'; printf '%s' "${IGNORE_PATTERNS[*]}")

manifest() {
    local out="$1"
    for r in "${ROOTS[@]}"; do
        [ -e "$r" ] || continue
        find "$r" -xdev -printf '%y %m %p\n' 2>/dev/null || true
    done | grep -Ev "$IGNORE" | LC_ALL=C sort > "$out"
}

step() { printf '\n=== %s ===\n' "$*"; }

step "build context hygiene"
# Real context-membership check on every run: the .dockerignore allowlist must keep local
# and sensitive state out of the image. Growing this list to force a pass hides a leak.
leaks=$(find "$REPO" \
    \( -name .qwen -o -name .map -o -name .ansible -o -name .git \
       -o -name 'SECURITY_*.md' -o -name __pycache__ -o -name '*.pyc' \
       -o -name .DS_Store -o -name '*.log' \
       -o -path "$REPO/inventory/group_vars/personal.yaml" \) -print)
if [ -n "$leaks" ]; then
    echo "Build context leaked local or sensitive paths into the image:" >&2
    printf '%s\n' "$leaks" >&2
    exit 1
fi
echo "  no local or sensitive paths in the repo copy"

config_home=${XDG_CONFIG_HOME:-"$HOME/.config"}
ripgrep_link="$config_home/ripgrep/ripgreprc"
link_target=parity-user.conf

step "seed existing user configurations before installation"
(
    set -o noclobber
    umask 077
    mkdir -p "$config_home/nvim" "$config_home/ripgrep"
    printf '# Original login environment\n' > "$HOME/.zshenv"
    printf '%s\n' '-- Original Neovim configuration' > "$config_home/nvim/init.lua"
    printf '%s\n' '--hidden' > "$config_home/ripgrep/$link_target"
    ln -s "$link_target" "$ripgrep_link"
)
sha256sum "$HOME/.zshenv" "$config_home/nvim/init.lua" "$config_home/ripgrep/$link_target" \
    > "$ART/user-configs.sha256"

step "manifest BEFORE"
manifest "$ART/before.txt"
wc -l < "$ART/before.txt" | xargs echo "  entries:"

brew_healthy() {
    [ -x "$BREW_PREFIX/bin/brew" ] \
      && git -C "$BREW_PREFIX/Homebrew" rev-parse --verify HEAD >/dev/null 2>&1
}

step "install Homebrew for Linux"
# The installer clones Homebrew/brew and ends with `brew update --force`. Both are git
# fetches from github.com; the Dockerfile pins git to HTTP/1.1 because git's protocol-v2
# handshake over HTTP/2 mostly fails through colima's network (see the Dockerfile). The retry
# below is for ordinary transient failures. brew itself landing is what we check, not the
# exit code.
if ! [ -x "$BREW_PREFIX/bin/brew" ]; then
    # Back off between attempts rather than hammer a host that just failed. GIT_TERMINAL_PROMPT=0
    # makes git fail fast instead of trying to prompt for credentials that a non-tty run can
    # never supply. If every attempt prints "could not read Username for 'https://github.com'"
    # on a public repo, that is the HTTP/2 failure above, not an auth or rate-limit problem.
    # homebrew-installer.sh downloads to a file, verifies the pinned commit's SHA-256 and
    # only then executes. With `bash -c "$(curl ...)"` a curl failure yields an empty script
    # that exits 0, so the retry loop would break on attempt 1 without ever retrying —
    # exactly the failure it exists to handle. Host and container share this one path.
    for backoff in 5 30 90; do
        echo "  attempt (next wait ${backoff}s on failure)"
        if GIT_TERMINAL_PROMPT=0 NONINTERACTIVE=1 bash "$REPO/scripts/homebrew-installer.sh" install; then
            break
        fi
        # A non-zero exit can still leave a working brew (its final `brew update` can fail on its
        # own) — but only if the Homebrew git checkout underneath it is complete. A fetch failure
        # mid-clone leaves the binary in place with no usable repo, and every later
        # `brew install` fails; that must count as a failed attempt, not a success.
        if brew_healthy; then echo "  brew is present and its repo is complete despite a non-zero exit"; break; fi
        sleep "$backoff"
    done
fi
if ! brew_healthy; then
    echo "Homebrew did not install cleanly after 3 attempts (binary or its git checkout missing)" >&2
    exit 1
fi
eval "$("$BREW_PREFIX/bin/brew" shellenv)"
brew --version | head -1

step "install pinned collections (proves requirements.yml is load-bearing)"
cd "$REPO"
ansible-galaxy collection install -r requirements.yml

step "ansible-playbook desired_state=present -l linux (brew_minimal=$MINIMAL)"
ansible-playbook playbooks/personal.yaml \
    -i inventory/ -l linux \
    -e desired_state=present -e "brew_minimal=$MINIMAL" \
    -e ansible_python_interpreter="$HOME/.venv/bin/python" \
    -e ansible_become_password=

step "ansible-playbook desired_state=absent -l linux"
ansible-playbook playbooks/personal.yaml \
    -i inventory/ -l linux \
    -e desired_state=absent -e "brew_minimal=$MINIMAL" \
    -e ansible_python_interpreter="$HOME/.venv/bin/python" \
    -e ansible_become_password=

step "verify restored user configurations"
sha256sum --check "$ART/user-configs.sha256"
if [[ ! -L "$ripgrep_link" || "$(readlink "$ripgrep_link")" != "$link_target" ]]; then
    echo "Expected $ripgrep_link to point to $link_target after uninstall" >&2
    exit 1
fi

step "uninstall Homebrew"
if [[ -x "$BREW_PREFIX/bin/brew" ]]; then
    NONINTERACTIVE=1 /bin/bash "$REPO/scripts/homebrew-installer.sh" uninstall --force --path "$BREW_PREFIX"
fi

# The disposable container starts with no Homebrew prefix. Remove any residual upstream
# package configuration before comparing the shared filesystem roots.
step "remove the container's disposable Homebrew prefix"
bash "$REPO/scripts/remove-prefix.sh" "$BREW_PREFIX"

step "manifest AFTER"
manifest "$ART/after.txt"
wc -l < "$ART/after.txt" | xargs echo "  entries:"

step "parity"
if diff -u "$ART/before.txt" "$ART/after.txt" > "$ART/diff.txt"; then
    echo "PARITY OK - the filesystem returned to its pre-install state"
    exit 0
fi
echo "PARITY FAILED - these paths differ (every one; the container is --rm, so this log is the record):"
grep -E '^[+-][^+-]' "$ART/diff.txt"
echo
echo "  leaked (present after, absent before): $(grep -cE '^\+[^+]' "$ART/diff.txt" || true)"
echo "  destroyed (present before, absent after): $(grep -cE '^-[^-]' "$ART/diff.txt" || true)"
echo "  full diff at $ART/diff.txt"
exit 1
