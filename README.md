# Personal macOS dotfiles

This is my work-in-progress setup for a macOS development account. Ansible manages
Homebrew packages, shell and editor configuration, and macOS preferences.
An Ubuntu container exercises the shared roles. If you only want a Neovim
distribution, start with [LazyVim](https://www.lazyvim.org).

**Before installing**, review the [macOS inventory](inventory/group_vars/personal.yaml)
and back up your configuration. The installer can change your login shell and
adopt existing apps. **Uninstall removes Homebrew itself**, even if it was
already installed. File restoration does not protect packages or apps.

| Task | Where to start |
| --- | --- |
| Set up or remove the account configuration | [macOS installation and removal](#install-and-uninstall-on-macos) |
| Diagnose a failed or incomplete run | [Troubleshooting](#troubleshooting) |
| Restore a file or retry cleanup | [Deployment ownership](#deployment-ownership-and-local-cleanup) |
| Configure Android or iOS tools | [Mobile development](#mobile-development-on-macos) |
| Check editor behavior | [Neovim project tools](#neovim-project-tools) |
| Review dependency versions and trust assumptions | [Supply-chain pins and accepted risks](#supply-chain-pins-and-accepted-risks) |
| Test changes without provisioning macOS | [Verification](#verification) |
| Test installation and removal on Linux | [Ubuntu parity](#ubuntu-parity) |

## What the installer manages

| Component | Scope |
| --- | --- |
| [Homebrew](roles/brew/) | Formulas, casks and taps from the inventory |
| [Zsh](roles/zsh/) | Shell profiles and login shell |
| [Kitty](roles/kitty/) and [tmux](roles/tmux/) | Terminal and multiplexer configuration |
| [Neovim](roles/nvim/) | Editor configuration, initial lockfile and plugin restoration |
| [Git](roles/git/) and [ripgrep](roles/ripgrep/) | Configuration and managed Git plugin checkouts |
| [macOS](roles/osx/) | System preferences and screenshot location |
| [Mobile tools](#mobile-development-on-macos) | Android Studio and Command Line Tools setup. Install full Xcode separately. |

See the [repository map](AGENTS.md#repository-map) for playbooks, inventory, roles and test locations.

## Install and uninstall on macOS

Run commands from the repository root.
For installation, use a terminal with Bash or Zsh as your login shell, network
access and administrator credentials. Custom XDG roots must be absolute paths,
must not point to your home directory or any of its ancestors, and must not
coincide with or nest inside one another. Every existing root must belong to
your user; a missing root must live under a directory your user owns. Running
the installer as root is refused. Existing roots keep their current
permissions: only missing roots are created, private (`0700`) except a newly
created bin root (`0755`). The bootstrap `xdg-dirs` step creates intermediate
directories such as `~/.local` under `umask 077`.

Avoid sensitive directories such as `~/.ssh` even if they pass XDG validation.
Initial deployment can replace existing files at managed paths after saving
their originals in the [ownership records](#deployment-ownership-and-local-cleanup).
Unrelated files in the configuration tree stay in place.

### Check the environment

```sh
uname -s
uname -m
echo "$SHELL"
xcode-select -p
make help
```

Expect `Darwin`, `arm64` or `x86_64`, and a Bash or Zsh path. The last two commands
show the active developer directory and available targets. On a fresh Mac, a missing
developer directory is expected. If `make` itself requests Command Line Tools,
finish installing them before continuing.

### Install or reapply

```sh
make personal-install
```

If macOS prompts for Command Line Tools, finish the installation and rerun the
command. The [Makefile](Makefile) sets up Homebrew, Python 3.13, pipx, Poetry,
[project dependencies](pyproject.toml) and [Ansible collections](requirements.yml).
`make install` reaches the same provisioning target.

The [playbook](playbooks/personal.yaml) applies the `personal` inventory with
`desired_state=present`. Make then installs missing casks in the foreground so
macOS can request authorization. Direct playbook runs need prior authorization
for privileged casks or a separate interactive installation.

On a repeat run, [managed files](#deployment-ownership-and-local-cleanup) with
local edits or deletions stay that way. The [Neovim role](roles/nvim/tasks/main.yaml)
seeds the plugin lockfile once and runs `Lazy! restore` against the live configuration
when available. Updating the repository lockfile alone will not replace a live copy.

The Neovim bootstrap is fail-closed: it runs only the `lazy.nvim` commit pinned in the
lockfile, from a pristine checkout, and exits with a diagnostic before loading any plugin
if the lockfile is missing, the pin is invalid or unfetchable, or the checkout is modified.
The first launch needs network access to fetch the pinned commit. There is no
fallback to a moving branch.

After deliberately updating live plugin revisions, use `make nvim-lock` to copy
the live lockfile into the repository. This overwrites the repository lockfile
without updating installed plugins. Save any pending edits first and review
the resulting diff before committing.

### Verify installation

Open a new login shell to load the deployed environment. Check that each command
resolves and prints a version. Compare Neovim with the [minimum version](#neovim-project-tools).

```sh
brew --version
poetry --version
nvim --version
git --version
tmux -V
```

### Uninstall

To restore a single configuration tree, follow the [cleanup example](#retry-cleanup-for-one-tree).
For full removal, keep Poetry and its dependencies available, use the original XDG
paths and ensure the network is available to download the Homebrew uninstaller.

**Back up personal files in Neovim's data, state and cache directories and the
Tree-sitter cache before uninstalling.** If the installer created a directory
and its filesystem identity still matches the recorded one, uninstall removes
the entire directory, including files you added later.

The target normally requires a terminal and asks you to type `yes`. Check that
`DOTFILES_ASSUME_YES` is unset before running it. A value of `1` bypasses the
prompt and allows unattended removal.

```sh
make uninstall
```

Make removes installed [inventory casks](scripts/brew-casks.py) and runs the
playbook with `desired_state=absent`. The [Homebrew role](roles/brew/tasks/main.yaml)
removes matching non-Python formulas with `--ignore-dependencies` and runs
`brew autoremove`. These steps can affect other software. Make then runs the
[Homebrew uninstaller](#homebrew-installer-pin) against the prefix if the
download step ran. Review leftovers carefully, especially on Intel Macs where
other tools may share `/usr/local`.

The bootstrap removes its own shell initialization from the original profile,
even if you switched shells. For profiles predating ownership tracking, it
prints the path and exact `brew shellenv` line to review and remove.

### Homebrew installer pin

[scripts/homebrew-installer.sh](scripts/homebrew-installer.sh) downloads the upstream
installer and uninstaller from a pinned commit (`INSTALL_REF`) and verifies each script's
SHA-256 before execution. The Ubuntu parity harness uses the same script.
When the configured Homebrew executable is available, `make uninstall` downloads
and verifies the uninstaller before removing casks and running the absent playbook.
It runs the saved script after the playbook succeeds, trusting that processes
under your account have left the temporary file intact.

To review a new pin, run this from the repository root. It compares the current
pin with upstream HEAD in a temporary clone and hashes both candidate scripts
without running them.

```sh
(
  set -eu
  old=$(sed -n 's/^INSTALL_REF=//p' scripts/homebrew-installer.sh)
  tmp=$(mktemp -d)
  trap 'rm -rf "$tmp"' EXIT
  git clone --bare https://github.com/Homebrew/install.git "$tmp/upstream"
  cd "$tmp"
  ref=$(git --git-dir=upstream rev-parse HEAD)
  git --git-dir=upstream diff "$old" "$ref" -- install.sh uninstall.sh
  printf 'INSTALL_REF=%s\n' "$ref"
  for script in install.sh uninstall.sh; do
    git --git-dir=upstream show "$ref:$script" > "$script"
  done
  shasum -a 256 install.sh uninstall.sh
)
```

Review the diff before accepting the revision. Set `INSTALL_REF` to the printed
commit, `INSTALL_SHA256` to the hash of `install.sh` and `UNINSTALL_SHA256` to the
hash of `uninstall.sh`. Keep all three in one commit. Run the following checks
before committing, with Docker running for [Ubuntu parity](#ubuntu-parity).

```sh
python3 scripts/test-review-bootstrap.py
python3 scripts/test-bootstrap-lifecycle.py
make ubuntu-check-fast
```

The pin covers only the installer scripts. Homebrew core and bottles still
move with upstream.

## Troubleshooting

| Symptom | First check |
| --- | --- |
| Setup stopped after a developer tools prompt | Finish [Command Line Tools setup](#check-the-environment) and retry. |
| XDG root validation failed | Check [path ownership and overlap](#install-and-uninstall-on-macos), including symlink targets. |
| Homebrew checksum mismatch | Stop and verify the [pinned revision and script hashes](#homebrew-installer-pin) before retrying. |
| A cask needs authorization | Run [installation](#install-or-reapply) from an interactive terminal. |
| Reinstall left a file unchanged | Check [local edits and directory identity](#when-cleanup-leaves-files-behind). |
| Neovim refuses to start | Compare `nvim --version` with the [minimum](#neovim-project-tools). |
| Neovim reports a missing lockfile | Check the live `nvim/lazy-lock.json` under your XDG config root and the [ownership records](#when-cleanup-leaves-files-behind). |
| Modified lazy.nvim checkout | Run `git status` in the reported checkout and save local work before recovery. |
| Plugins remain on old revisions | Compare the [live and repository lockfiles](#install-or-reapply). |
| Cleanup left files or reported `changed=false` | Check the [original path and records](#retry-cleanup-for-one-tree). |
| Ubuntu checks fail to start | Check Docker and network access before [retrying](#ubuntu-parity). |
| Build context hygiene check failed | Inspect the reported paths inside the [allowed source trees](#ubuntu-parity), including untracked files. |

## Mobile development on macOS

### Android

The macOS inventory installs Android Studio through the `android-studio`
Homebrew cask. Open it once to install the Android SDK and create an ARM64
virtual device on Apple silicon. The SDK stays in `~/Library/Android/sdk`;
virtual devices are shared between Android Studio and the emulator CLI through
`ANDROID_AVD_HOME=$XDG_CONFIG_HOME/.android/avd`. The [macOS
inventory](inventory/group_vars/personal.yaml) supplies that export to the [zsh
environment template](roles/zsh/templates/zshenv.j2), deployed as `~/.zshenv`.
SDK commands are added to login-shell PATH by the [login
template](roles/zsh/templates/zprofile.j2), deployed under
`$XDG_CONFIG_HOME/zsh`.

On an existing installation, add the export to `~/.zshenv` without running the
full installer:

```sh
export ANDROID_AVD_HOME="$XDG_CONFIG_HOME/.android/avd"
```

Start a new login shell, then list and launch a device without opening Android
Studio:

```sh
emulator -list-avds
emulator -avd Pixel_9
```

Existing devices under `~/.android/avd` are not moved by the installer. To keep
one, stop it first, move its `.avd` directory and matching `.ini` file into
`ANDROID_AVD_HOME`, and update the `.ini` file's absolute `path=` entry. Keep a
backup and never overwrite another device. The Android SDK and ADB keys do not
need to move.

### iOS

The historical `make xcode-install` target only checks or requests Apple's
Command Line Tools, which Homebrew needs. A GUI installation request stops the
bootstrap; finish it and rerun. For iOS development, install the **full Xcode
app** separately through the Mac App Store or Apple Developer downloads, open it
to finish setup and license acceptance, and install an iOS Simulator runtime in
Xcode. Select the installed Xcode when necessary:

```sh
sudo xcode-select --switch /Applications/Xcode.app/Contents/Developer
xcodebuild -version
xcrun simctl list devices available
```

Xcode manages its own SDKs and simulator storage; do not move those into the XDG
config root. See Apple's [Command Line Tools installation
guide](https://developer.apple.com/documentation/xcode/installing-the-command-line-tools/)
and Google's [emulator environment
variables](https://developer.android.com/tools/variables).

## Neovim project tools

[init.lua](roles/nvim/files/nvim.d/init.lua) requires **Neovim 0.13.0 or newer**.
Both inventories use the Homebrew `neovim` formula. Check `nvim --version` if
startup reports an unsupported version.

### Formatting and language servers

The [Oxc integration](roles/nvim/files/nvim.d/lua/plugins/formatting/oxc.lua)
starts Oxlint LSP only beneath an Oxlint config. For supported JS/TS, JSON and
component filetypes, an Oxfmt config selects Oxfmt through Conform instead of
the existing formatter list. Other projects keep their Biome/Prettier settings.
Config discovery stops at the Git repository boundary, so nested package configs
work without picking up a config above the repository. Mason installs the tools;
Oxfmt's separate LSP is disabled to keep formatting in Conform.

The [GraphQL integration](roles/nvim/files/nvim.d/lua/plugins/langs/graphql.lua)
requires a GraphQL workspace config before starting, including for embedded
queries in JSX/TSX. TypeScript navigation, completion and type diagnostics remain
with vtsls. Its configuration prefers the workspace TypeScript SDK when installed
and falls back to the SDK bundled with vtsls.

The TypeScript debugger provides Node.js launch and attach presets. Deno users
must supply their own DAP configuration.

### Navigation and clipboard

| Action | Command |
| --- | --- |
| Find files | `:lua Snacks.picker.files()` |
| Find TODO comments | `:lua Snacks.picker.todo_comments()` |

For other sources, use `:lua Snacks.picker.<source>()` or
`GlobalUtils.pick.open(<source>, <options>)`. Flash jump uses `<leader>j` and
Treesitter jump uses `<leader>J`. Native `s` and `S` remain available.
Commands that support `autowrite` save changes automatically.

Over SSH, ordinary yank/paste uses `unnamedplus` and the OSC 52 provider unless
you configured a custom clipboard provider. Kitty asks before clipboard reads;
allow the request when pasting external clipboard contents, or use the terminal's
paste shortcut. Clipboard writes need no read permission.

### Parser maintenance

This command can download and build parsers. Run it separately from regression tests.
The Treesitter `main` branch replaces `:TSUpdateSync` with an asynchronous
`:TSUpdate`. Headless automation must wait for the update task before exiting:

```sh
nvim --headless '+lua require("nvim-treesitter").update():wait(300000)' '+qa'
```

## Deployment ownership and local cleanup

Git, Kitty, Neovim, ripgrep, tmux and zsh record the files they deploy in
`~/.dotfiles-ownership`. A reinstall updates files that still match the last
deployment. Local edits, local deletions and additional files survive.
Uninstall restores the original file or symlink when its deployed version still
matches. A pre-existing or locally changed Git plugin checkout also survives.
Keep the ownership records to enable restoration.

Avoid editing managed files during install or uninstall. The ownership helper
serializes runs that share the same lock directory and rechecks files in
managed trees before changing them. It trusts other processes running under
your account. An editor can still save a change between the final check and
the write, and the helper can overwrite that change (a TOCTOU race).

File ownership covers recorded paths only. Keep separate backups of untracked data
and symlink targets. Packages, apps and arbitrary system changes are outside file
recovery. Some [preferences and shell settings](#shell-preferences-and-runtime-data)
have their own restoration rules.

| Goal | Operation | Scope |
| --- | --- | --- |
| Preview cleanup | [`unsync --check`](#retry-cleanup-for-one-tree) | One tree, no writes |
| Export a backup | [`recover-original`](#recover-a-saved-original) | One saved entry at an unused path |
| Restore managed files | [`unsync`](#apply-cleanup) | One tree, including removal of unchanged deployed files |
| Remove the installation | [`make uninstall`](#uninstall) | Account configuration, inventory packages and Homebrew |

### Retry cleanup for one tree

When an update replaces a managed file with a directory, the installer keeps
the original file or symlink in the ownership record. Uninstall restores it
after removing the managed children. If you have added files to that directory,
move those files aside and leave the directory in place. When several originals
are nested, move each restored child to a safe place before restoring its parent.

You can retry cleanup after removing Homebrew. Run the [helper](scripts/deployment-ownership.py)
from the repository root, using the original installation path.
For Kitty on macOS with Command Line Tools installed, first preview the operation
in a shell where the XDG configuration path matches the original installation:

```sh
tree="${XDG_CONFIG_HOME:-$HOME/.config}/kitty"
records="$HOME/.dotfiles-ownership"
helper=scripts/deployment-ownership.py
/usr/bin/python3 "$helper" unsync "$records" "$tree" --check
```

Check the target and any preservation warnings. The final `changed=true` or
`changed=false` reports whether cleanup would change files or records.
`changed=false` can also mean the path has no matching record or the files
are protected. If originals are missing, verify the installation path and
records before assuming restoration succeeded.

**Export any backups you want to keep before cleanup.** Successful restoration
retires completed records. The last record can disappear along with the empty
`~/.dotfiles-ownership` directory.

### Recover a saved original

Use the variables from the [preview](#retry-cleanup-for-one-tree).
If you replaced or deleted the directory yourself, automatic cleanup preserves
that choice. To recover one saved original, provide its name relative to the
tree root and an unused output path. This also works for saved symlinks and
leaves the ownership record available for further recovery:

```sh
/usr/bin/python3 "$helper" recover-original "$records" "$tree" \
  --entry kitty.conf --output "$HOME/kitty.conf.recovered"
```

For a symlink, the helper copies the link text verbatim. A relative target
resolves from the export directory and may point elsewhere or be missing.
Inspect it with `readlink "$HOME/kitty.conf.recovered"` before use.

### Apply cleanup

To clean up the **whole Kitty tree**, run this in the same shell as the [preview](#retry-cleanup-for-one-tree).

```sh
/usr/bin/python3 "$helper" unsync "$records" "$tree"
```

### When cleanup leaves files behind

Cleanup removes an empty configuration directory only when its filesystem
identity matches the recorded one. If an older installation lacks a directory
identity, updates and cleanup leave its files in place, even when their contents
match the deployed version. This also applies to individually tracked files,
including the Neovim plugin lockfile. If you move the Neovim configuration
before the first lockfile is installed, returning the original directory to its
recorded path lets a retry finish installing the lockfile and plugins.

An older Neovim installation may have recorded a user-created directory during
a retry. If the ownership records cannot confirm that the installer created
the root, uninstall restores managed files and leaves the empty root in place.

Saved originals remain in the records while restoration is pending. After a permission error, fix
the permissions and retry with the directory still in place to complete
automatic restoration.
If an older installer stopped during cleanup and the directory is already gone,
use `recover-original` to export the saved tree entry.

If a run stops between cloning a managed Git checkout and recording its
identity, the next run reports the checkout path. Move that directory aside
and rerun to finish installation or removal. Keep the copy for any local work.

### Preview managed file changes

On macOS with Homebrew, Poetry, project dependencies and Ansible collections
installed, run the first command to preview installation or the second to
preview removal. Use the original XDG paths and keep `--check` in both commands.

```sh
poetry run ansible-playbook playbooks/personal.yaml --check -l personal \
  -e desired_state=present -e brew_casks_from_terminal=true
poetry run ansible-playbook playbooks/personal.yaml --check -l personal \
  -e desired_state=absent -e brew_casks_from_terminal=true
```

The playbook may prompt for a sudo password. It renders temporary files and
previews managed file changes. It skips Git checkout management, login shell
changes and macOS preference updates. These commands also omit Make's cask
operations and Homebrew installer or uninstaller. For one tree, use the
[cleanup preview](#retry-cleanup-for-one-tree).

### Shell, preferences and runtime data

The zsh role records the original login shell. When that shell is supplied by
the Homebrew installation being removed, it uses the system shell selected in
the inventory. The macOS role records the original value and type of each
preference it changes and preserves subsequent user edits.

The [Neovim role](roles/nvim/tasks/main.yaml) preserves runtime directories that
predate installation. See the [uninstall warning](#uninstall) for directories
it created under `$XDG_DATA_HOME/nvim`, `$XDG_STATE_HOME/nvim`, `$XDG_CACHE_HOME/nvim`
and `$XDG_CACHE_HOME/tree-sitter`.

Screenshots directories are removed only when
created by this installer and still empty. Installations predating the manifest
are preserved when ownership cannot be established; inspect legacy leftovers and
backups manually.

## Supply-chain pins and accepted risks

What is pinned versus what moves with upstream:

| Component | Mechanism | State |
| --- | --- | --- |
| Python dependencies | [poetry.lock](poetry.lock) | pinned |
| Ansible collections | [requirements.yml](requirements.yml) | pinned |
| Neovim plugins | [lazy-lock.json](roles/nvim/files/nvim.d/lazy-lock.json) | pinned |
| Homebrew install/uninstall scripts | commit SHA + SHA-256 ([installer](scripts/homebrew-installer.sh)) | pinned |
| tmux plugin manager (tpm) | full commit SHA in [the tmux role defaults](roles/tmux/defaults/main.yaml) | pinned |
| Homebrew formulas and casks | the brew index | moving |
| Mason tools | `ensure_installed` presence checks | moving |
| tpm plugins | `prefix+I` / `prefix+U` | moving |
| Ubuntu parity base image | `ubuntu:24.04` tag | moving |

Pins fix the addressed revision; they do not imply a vulnerability scan of the pinned content.
Moving layers are accepted deliberately and reviewed periodically:

- **Mason tools** have no native lockfile; custom version pins would be unused complexity for a
  minimal tool list. Presence is checked, versions are not pinned.
- **The parity base image** uses the `ubuntu:24.04` tag. The disposable container
  (`--rm`) provides passwordless sudo for Ansible `become` and the Homebrew installer.
  Keep secrets out of the [build context](#ubuntu-parity) and the container environment.
- **This repository is public** by choice; the operator data in it is intentional. The macOS
  `personal.yaml` group vars are excluded from the parity image.
- **Kitty clipboard** allows writes and prompts for both read selections; the policy is pinned by
  [a regression](scripts/test-review-bootstrap.py).
- **The [MAP 3.39.1 patch](scripts/mapify-3.39.1.patch)** includes agent instructions.
  Treat them as data during review. Review the full patch whenever it or the upstream version changes.
- **Homebrew formula versions** are not pinned; `brew_update` keeps the index current and
  versioned formulas (for example `postgresql@18`) stay explicit.

The [ownership manifest](scripts/deployment-ownership.py) stores saved originals in a `0700`
directory with `0600` record files, readable only by the owning user; encryption is not warranted
inside that trust boundary. Keep secrets out of managed configuration files.
Ownership tracking starts when the installer first records each path. It cannot
recover earlier contents lost before that point. Back up configurations deployed
by older installers before migrating.

AI assistance uses loopback proxies and CLI agents. With cloud forwarding, code
leaves the machine. Keep credentials out of the configuration and forwarded content.

## Verification

Run checks from the repository root. The [verification matrix](AGENTS.md#verification)
maps changes to required tests.

- [Neovim tests](#neovim-tests)
- [Ubuntu parity](#ubuntu-parity)
- [Filesystem and bootstrap tests](#filesystem-and-bootstrap-tests)
- [Secret scanning](#secret-scanning)

Check each test summary for skipped cases. A suite can exit successfully even
when a missing dependency caused every test to be skipped.

Run `make docs-check` with markdownlint, Python 3 and a shell. It lints this README
and the [root](AGENTS.md) and [Neovim](roles/nvim/AGENTS.md) agent guides.
The [offline check](scripts/test-documentation.py) validates local inline links,
heading anchors, Make targets and test paths. It checks shell syntax without
running examples. Verify external URLs and command behavior separately.

With the project dependencies, StyLua, Luacheck
and markdownlint installed, `make lint` checks YAML, Ansible, Lua and Markdown.
Run the relevant regression suites separately.

Run `make deps-audit` with osv-scanner installed (`brew install osv-scanner`) and network
access. It matches the versions in `poetry.lock` against the OSV advisory database, the same
kind of check GitHub Dependabot runs after a push. The lefthook pre-push hook runs it
automatically when a push changes `poetry.lock`; other pushes are not scanned.

### Neovim tests

Use the installed plugins and language tools. Leave `DOTFILES_NVIM_CONFIG` unset
to test the repository configuration.
The language suite exercises gomodifytags, shfmt and ShellCheck from Mason.

```sh
nvim --headless -u NONE -l scripts/test-nvim-root.lua
nvim --headless -u NONE -l scripts/test-nvim-integrations.lua
nvim --headless -u NONE -l scripts/test-nvim-oxc.lua
nvim --headless -u NONE -l scripts/test-nvim-languages.lua
```

The [bootstrap regression](scripts/test-nvim-bootstrap.py) runs the fail-closed `lazy.nvim`
bootstrap in isolated temporary XDG roots (it does not load plugins). Its clone/fetch cases
need network access and skip when GitHub is unreachable.

```sh
python3 scripts/test-nvim-bootstrap.py
```

### Ubuntu parity

Use a running Docker daemon and network access. The [parity harness](scripts/container-parity.sh)
runs installation and removal inside Ubuntu. It does not exercise macOS casks or preferences.

**Before building**, check for untracked files in `playbooks/`, `inventory/`,
`roles/` and `scripts/`. The [Docker rules](.dockerignore) allow these trees plus
`ansible.cfg`, `requirements.yml` and `poetry.lock`. They exclude the exact path
`inventory/group_vars/personal.yaml` and, at any depth, `__pycache__/`, `*.pyc`,
`.DS_Store`, `*.log`, `.ansible/`, `.qwen/`, `.map/` and `.git/`.
Other files in allowed trees can enter the local image even when Git ignores them.

**After the build**, the harness checks the repository inside the image for
those excluded paths and for `SECURITY_*.md` at any depth. A nested audit report
can therefore enter the image and then fail the check. The check covers only
the listed patterns. Keep the image local.

| Command | Coverage |
| --- | --- |
| `make ubuntu-check-fast` | [Minimal formula set](inventory/group_vars/linux.yaml) for quick iteration |
| `make ubuntu-check MINIMAL=false` | Full Linux inventory, even with `MINIMAL=true`. Allow hours. |

After a build, `make ubuntu-shell` opens a fresh container from the parity image.
`make ubuntu-clean` removes only stopped containers and unused images carrying
the parity project's label. It preserves unrelated resources, networks and shared
build cache. Legacy unlabeled images require manual inspection.

### Filesystem and bootstrap tests

The Ansible checks use existing local dependencies and temporary directories.
They do not provision the host or change its login shell. The screenshots suite
also runs the Swift preference tests on macOS only.

#### Bootstrap and installation

```sh
python3 scripts/test-review-bootstrap.py
python3 scripts/test-bootstrap-lifecycle.py
bash scripts/test-remove-prefix.sh
poetry run python3 scripts/test-playbook-contract.py
```

#### Deployment and ownership

```sh
python3 scripts/test-deployment-ownership.py
poetry run python3 scripts/test-config-ownership.py
poetry run python3 scripts/test-zsh-ownership.py
poetry run python3 scripts/test-nvim-ownership.py
```

#### Security and repository policies

The allowlist tests require both Git and Gitleaks on `PATH`.

```sh
python3 scripts/test-commit-msg.py
python3 scripts/test-gitleaks-allowlist.py
```

#### Mobile tooling and macOS preferences

```sh
bash scripts/test-mobile-tooling.sh
poetry run python3 scripts/test-screenshots-ownership.py
```

### Secret scanning

Gitleaks runs in the [pre-commit hook](lefthook.yaml) on staged files and can be run manually
(`gitleaks dir . --redact`, `gitleaks git . --redact`). [.gitleaks.toml](.gitleaks.toml) extends
the default ruleset with one narrow rule-level allowlist: it suppresses `generic-api-key`
false positives only for the confirmed MAP identifier formats (`finalization_token`, 48 hex;
`finding_key`, 64 hex) under the git-ignored `.map/` directory.

The allowlist applies to individual matches (`regexTarget = "match"`). Other
matches on the same line, other rules and findings outside `.map/` remain
unaffected. The [regression tests](scripts/test-gitleaks-allowlist.py) exercise
these cases with synthetic data, including force-staged files.

Review each finding. Gitleaks can truncate a match and still flag a valid
identifier. Conversely, the allowlist can suppress a credential that matches
the exact field and format inside `.map/`. Scanning cannot guarantee detection
of every credential. Never force-add or commit ignored local state.
