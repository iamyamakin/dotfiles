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
| Test changes without provisioning macOS | [Verification](#verification) |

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
access and administrator credentials. Custom XDG roots must be absolute paths
and must not point to your home directory or any of its ancestors.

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
official Homebrew uninstaller against the prefix. Review leftovers carefully,
especially on Intel Macs where other tools may share `/usr/local`.

The bootstrap removes its own shell initialization from the original profile,
even if you switched shells. For profiles predating ownership tracking, it
prints the path and exact `brew shellenv` line to review and remove.

## Troubleshooting

| Symptom | First check |
| --- | --- |
| Setup stopped after a developer tools prompt | Finish [Command Line Tools setup](#check-the-environment) and retry. |
| A cask needs authorization | Run [installation](#install-or-reapply) from an interactive terminal. |
| Reinstall left a file unchanged | Check [local edits and directory identity](#when-cleanup-leaves-files-behind). |
| Neovim refuses to start | Compare `nvim --version` with the [minimum](#neovim-project-tools). |
| Plugins remain on old revisions | Compare the [live and repository lockfiles](#install-or-reapply). |
| Cleanup left files or reported `changed=false` | Check the [original path and records](#retry-cleanup-for-one-tree). |
| Ubuntu checks fail to start | Check Docker and network access before [retrying](#ubuntu-parity). |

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

Snacks replaces the old FzfLua commands.

| Action | Current command | Previous command |
| --- | --- | --- |
| Find files | `:lua Snacks.picker.files()` | `:FzfLua files` |
| Find TODO comments | `:lua Snacks.picker.todo_comments()` | `:TodoFzfLua` |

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
`ansible-playbook --check` previews synchronization and restoration of managed
configuration files.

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

## Verification

Run checks from the repository root. The [verification matrix](AGENTS.md#verification)
maps changes to required tests.

Run `make docs-check` with markdownlint, Python 3 and a shell. It lints this README
and the [root](AGENTS.md) and [Neovim](roles/nvim/AGENTS.md) agent guides.
The [offline check](scripts/test-documentation.py) validates local inline links,
heading anchors, Make targets and test paths. It checks shell syntax without
running examples. Verify external URLs and command behavior separately.

With the project dependencies, StyLua, Luacheck
and markdownlint installed, `make lint` checks YAML, Ansible, Lua and Markdown.
Run the relevant regression suites separately.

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

### Ubuntu parity

Use a running Docker daemon and network access. The [parity harness](scripts/container-parity.sh)
runs installation and removal inside Ubuntu. It does not exercise macOS casks or preferences.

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

```sh
python3 scripts/test-review-bootstrap.py
python3 scripts/test-bootstrap-lifecycle.py
python3 scripts/test-deployment-ownership.py
bash scripts/test-mobile-tooling.sh
bash scripts/test-remove-prefix.sh
poetry run python3 scripts/test-playbook-contract.py
python3 scripts/test-commit-msg.py
poetry run python3 scripts/test-config-ownership.py
poetry run python3 scripts/test-zsh-ownership.py
poetry run python3 scripts/test-nvim-ownership.py
poetry run python3 scripts/test-screenshots-ownership.py
```
