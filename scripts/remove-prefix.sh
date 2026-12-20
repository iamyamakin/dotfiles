#!/usr/bin/env bash
# Clean a dedicated Homebrew prefix in the disposable Linux parity container.
#
# Allowlist (checked first, before existence): only dedicated Homebrew prefixes may be
# removed — the parity container's /home/linuxbrew/.linuxbrew and the per-user
# $HOME/.linuxbrew. System trees (/usr, /etc, /System, /var, /opt/homebrew, ...) and any
# other path are refused even when absent. Physical resolution must match the expected
# entry, so a symlink component that redirects the prefix elsewhere is refused.
#
# Removal is a separate phase below: identity guards (defense in depth), confirmation,
# then sudo rm. Confirmation is required; DOTFILES_ASSUME_YES=1 skips it (the container
# harness sets that). A non-tty run without it refuses rather than hanging on a prompt.
# scripts/test-remove-prefix.sh exercises every refusal branch with sudo shimmed.
set -euo pipefail

prefix="${1:-}"

if [ -z "$prefix" ]; then
    echo "Refusing: prefix is empty. Nothing was deleted." >&2
    exit 1
fi
case "$prefix" in
    /*) ;;
    *)  echo "Refusing: prefix '$prefix' is not an absolute path." >&2
        echo "  A relative path would resolve against whatever directory the caller ran in." >&2
        exit 1;;
esac
if [ ! -d "${HOME:-}" ]; then
    echo "Refusing: \$HOME ('${HOME:-}') is not a directory, so the guard cannot run." >&2
    exit 1
fi

# --- Allowlist phase: recognize only dedicated Homebrew prefixes. ---
system_prefix="/home/linuxbrew/.linuxbrew"
user_prefix_physical="$(cd "$HOME" && pwd -P)/.linuxbrew"
user_prefix_lexical="$HOME/.linuxbrew"
refuse_not_dedicated() {
    echo "Refusing: '$prefix' is not a dedicated Homebrew prefix ($system_prefix or \$HOME/.linuxbrew)." >&2
    exit 1
}
if [ -d "$prefix" ]; then
    # An existing prefix must physically resolve to an allowed entry. A symlink that
    # redirects it elsewhere resolves to a different path and is refused.
    prefix_physical="$(cd "$prefix" && pwd -P)"
    if [ "$prefix_physical" != "$system_prefix" ] && [ "$prefix_physical" != "$user_prefix_physical" ]; then
        refuse_not_dedicated
    fi
else
    # An absent allowed prefix is a no-op; any other absent path is still refused.
    trimmed=$prefix
    while [ "$trimmed" != "/" ] && [ "${trimmed%/}" != "$trimmed" ]; do trimmed=${trimmed%/}; done
    case "$trimmed" in
        "$system_prefix"|"$user_prefix_lexical"|"$user_prefix_physical")
            echo "No prefix at $prefix; nothing to remove"
            exit 0 ;;
        *) refuse_not_dedicated ;;
    esac
fi

# --- Removal phase: identity guards, confirmation, then sudo rm. ---

# -L follows a symlink so a link to $HOME is refused, not merely unlinked.
id_of() {
    local identity
    # Keep a failed probe's stdout out of the fallback result (GNU stat -f can print
    # filesystem information before failing on the BSD format argument).
    if identity=$(stat -L -f '%d:%i' "$1" 2>/dev/null); then
        :
    elif identity=$(stat -L -c '%d:%i' "$1" 2>/dev/null); then
        :
    else
        echo "Refusing: cannot determine directory identity for '$1'." >&2
        return 1
    fi
    if [[ ! "$identity" =~ ^[0-9]+:[0-9]+$ ]]; then
        echo "Refusing: invalid directory identity for '$1'." >&2
        return 1
    fi
    printf '%s\n' "$identity"
}

# Preserve shared system paths and their ancestors, including alternate spellings.
prefix_id=$(id_of "$prefix")
for protected in "$HOME" /usr/local /usr; do
    [ -d "$protected" ] || continue
    dir=$(cd "$protected" && pwd -P)
    while :; do
        dir_id=$(id_of "$dir")
        if [ "$dir_id" = "$prefix_id" ]; then
            echo "Refusing to delete '$prefix': it contains or is '$protected'." >&2
            exit 1
        fi
        parent=$(dirname "$dir")
        [ "$parent" = "$dir" ] && break
        dir="$parent"
    done
done

if [ "${DOTFILES_ASSUME_YES:-}" = "1" ]; then
    echo "DOTFILES_ASSUME_YES=1; removing $prefix without asking"
elif [ -t 0 ]; then
    printf '%s' "About to recursively delete $prefix with sudo. Type 'yes' to proceed: "
    read -r reply
    if [ "$reply" != "yes" ]; then
        echo "Aborted; nothing was deleted"
        exit 1
    fi
else
    echo "Refusing to delete $prefix unattended." >&2
    echo "  stdin is not a terminal and DOTFILES_ASSUME_YES is not set." >&2
    exit 1
fi

sudo rm -rf "$prefix"
echo "removed $prefix"
