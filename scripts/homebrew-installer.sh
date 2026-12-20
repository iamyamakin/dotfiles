#!/usr/bin/env bash
set -euo pipefail
action=${1:?expected install or uninstall}
shift
case "$action" in install|uninstall) ;; *) exit 2 ;; esac

# Pinned upstream commit plus per-script content checksums, verified before execution.
# Bump all three constants together following the README procedure (Homebrew installer pin).
INSTALL_REF=6e00322e1cb8d4a9f048a35857771ab8a3f4eb00
INSTALL_SHA256=1a3e980f037257256f665a6dd3a67091d6f760e62459ea73c1bbd2e454c6530b
UNINSTALL_SHA256=135878e8e970e0ae72db8ee68b18a6cc99a1a43423a679d82b26943171acbb05

download_only=false
if [[ ${1:-} == --download-to ]]; then
    [[ $# == 2 ]] || exit 2
    installer=$2
    download_only=true
else
    installer=$(mktemp "${TMPDIR:-/tmp}/dotfiles-brew.XXXXXXXX")
    trap 'rm -f "$installer"' EXIT
fi
curl -fsSL -o "$installer" "https://raw.githubusercontent.com/Homebrew/install/${INSTALL_REF}/${action}.sh"
test -s "$installer"
case "$action" in
    install) expected=$INSTALL_SHA256 ;;
    uninstall) expected=$UNINSTALL_SHA256 ;;
esac
if command -v sha256sum >/dev/null 2>&1; then
    actual=$(sha256sum "$installer" | cut -d' ' -f1)
else
    actual=$(shasum -a 256 "$installer" | cut -d' ' -f1)
fi
if [[ $actual != "$expected" ]]; then
    echo "Homebrew ${action}.sh checksum mismatch; refusing to execute" >&2
    exit 1
fi
# uninstall.sh enables extglob at runtime; plain -n parses the whole file without shopt.
/bin/bash -O extglob -n "$installer"
if [[ $download_only == false ]]; then
    /bin/bash "$installer" "$@"
fi