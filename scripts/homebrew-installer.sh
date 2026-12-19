#!/usr/bin/env bash
set -euo pipefail
action=${1:?expected install or uninstall}
shift
case "$action" in install|uninstall) ;; *) exit 2 ;; esac

download_only=false
if [[ ${1:-} == --download-to ]]; then
    [[ $# == 2 ]] || exit 2
    installer=$2
    download_only=true
else
    installer=$(mktemp "${TMPDIR:-/tmp}/dotfiles-brew.XXXXXXXX")
    trap 'rm -f "$installer"' EXIT
fi
curl -fsSL -o "$installer" "https://raw.githubusercontent.com/Homebrew/install/HEAD/${action}.sh"
test -s "$installer"
/bin/bash -n "$installer"
if [[ $download_only == false ]]; then
    /bin/bash "$installer" "$@"
fi
