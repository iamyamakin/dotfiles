# AGENTS.md — dotfiles

## Safety and permissions

Follow higher-priority instructions and owner requirements. Use the nearest applicable local conventions.
Apply safety and publication limits to all scopes, agents, skills and scripts. If a workflow requires a
prohibited step, complete the permitted work, preserve local changes and report the blocked step.
Ask if an unresolved conflict prevents further work.

- Inspect `git status --short` before editing. Preserve staged, unstaged and untracked work, even in files you edit.
  Review staged and unstaged diffs for affected files and distinguish existing edits from your own in the final review.
  If files change concurrently, reread them, preserve compatible edits and flag conflicts before overwriting anything.
  Never discard user changes with reset, clean, restore or equivalent operations without explicit authorization.
- Commit only on explicit request. Never push. Inspect `git diff` and `git diff --cached` before committing.
  Stage only task changes. Avoid blanket staging and exclude unrelated staged work without disturbing the index.
- Never bypass Git hooks, secret scanning or commit validation. Diagnose and fix failures.
- Obtain explicit authorization before changing live configuration, software or system preferences on the host.
  This includes copying files into `~/.config` and running host install or uninstall commands.
- Never delete shared XDG roots or operator data. Never manually delete records in `~/.dotfiles-ownership`.
  Let the ownership helper retire completed records after successful cleanup.
- Inspect only relevant configuration. Redact secrets (credentials, tokens, keys and sensitive environment
  values) before display. Keep them out of the repository, command output, logs and reports.
- Never force-add or commit [ignored local state](.gitignore), including tool metadata and local agent settings.
- Never update installed Neovim plugins without explicit authorization.

## Workflow

For review-only requests, follow [Code review](#code-review) and leave the working tree unchanged.

1. Identify the scope and applicable instructions. Read [roles/nvim/AGENTS.md](roles/nvim/AGENTS.md) for
   Neovim work, including inventory formulas, Mason, lockfiles, tests in `scripts/` and live configuration.
2. Inspect the owning role's relevant tasks and defaults, [README](README.md) sections and [Makefile](Makefile)
   targets (`make help`) before editing. For documentation changes, verify the referenced implementation.
3. Follow the [implementation guidelines](#implementation-guidelines) and update affected tests and documentation.
4. Run [verification](#verification), review the diff and [report results](#definition-of-done).

## Repository map

| Path | Responsibility |
| --- | --- |
| [playbooks/personal.yaml](playbooks/personal.yaml) | Select the host by controller OS and gate roles on `desired_state` |
| [inventory/](inventory/) | Shared and platform-specific variables |
| [roles/](roles/) | Configuration and lifecycle tasks for macOS and the Ubuntu parity container |
| [roles/xdg/](roles/xdg/) | XDG defaults and ownership tasks |
| [scripts/](scripts/) | Helpers and regression tests |
| [Makefile](Makefile) | Provisioning, parity and lint targets |

## Implementation guidelines

- Stay in scope. Ask before touching other roles, adding or upgrading dependencies or refactoring nearby
  code unless explicitly requested. Leave unrelated files and comments alone.
- Follow [.editorconfig](.editorconfig) and lint rules. Explain hidden constraints and invariants in comments.
- Reuse helpers and patterns. Add abstractions only for concrete requirements or demonstrated duplication.
- Reproduce bugs with a regression test before fixing them, then verify the fix. Extend a harness or follow
  `scripts/` conventions.
  If reproduction is blocked, add the closest meaningful test and document the limitation and uncertainty.
- Never weaken assertions, skip failures, suppress errors or relax lint to pass. Change expectations only
  for intentional behavior changes and explain the revised contract.
- Check current official docs for integration, framework or API changes against supported or pinned versions.
- Document behavior, operational constraints and design decisions in the README. Keep details near the code.
  Update instructions and remove obsolete guidance when commands, tests, ownership or supported versions change.
  Refine existing rules before adding new ones. Keep role-specific details in the nearest relevant guide.

## Architecture and invariants

- Keep Ansible tasks idempotent and `present` and `absent` symmetric across platforms.
- Define `xdg_*` only in [XDG defaults](roles/xdg/defaults/main.yaml) and shared inventory variables in
  [dotfiles.yaml](inventory/group_vars/dotfiles.yaml). Define each variable once.
- Deploy through [sync_tree.yaml](roles/xdg/tasks/sync_tree.yaml) and [ownership.yaml](roles/xdg/tasks/ownership.yaml)
  backed by [deployment-ownership.py](scripts/deployment-ownership.py). In managed configuration trees,
  preserve local edits, deletions and additions. Update or restore tracked files only when their current
  state matches the recorded deployment or the pending state of an interrupted operation.
- If a tracked directory's identity is missing or changed, preserve its files even when contents match.
- Remove runtime directories only if the installer created them and their recorded filesystem identity matches.
  [Neovim cleanup](README.md#uninstall) removes these directories recursively, including files added later.

## Verification

For documentation changes, verify examples and commands against the implementation. Use isolated fixtures
for examples that would change the host. For implementation changes, also inspect `scripts/` for relevant regressions.
Combine all applicable rows below. Run each distinct check once, smallest first, and rerun affected checks after edits.

Run checks from the repository root. Use [Poetry](pyproject.toml) for Ansible tools.
When active, [Lefthook](lefthook.yaml) runs Gitleaks and selected staged checks.
Run applicable checks even outside hook patterns, including Ansible `.yml` files.

Test destructive operations in isolated containers or temporary directories. Use a temporary HOME and unset
or redirect inherited XDG and tool-specific paths. Stub commands that could modify the host.
Verify unrelated files and user edits survive.

| Area changed | Checks in `scripts/` or commands |
| --- | --- |
| YAML | `poetry run yamllint` on affected files |
| All `.yaml` files (including inventory) and Ansible `.yml` files | Also run `poetry run ansible-lint -s` on them |
| Host selection, limits, `desired_state`, `git_repos` pins | `poetry run python3 scripts/test-playbook-contract.py` |
| README, agent guides or documentation checks | `make docs-check` |
| Other Markdown | `markdownlint` on affected files |
| Neovim Lua | `stylua --check`, `luacheck` on affected files and [affected suites](#neovim-tests) |
| lazy.nvim bootstrap or lockfile pinning | `python3 scripts/test-nvim-bootstrap.py` |
| Deployment, ownership, XDG root validation or permissions | [Filesystem and playbook checks](#deployment-tests) |
| macOS screenshots or preferences | `poetry run python3 scripts/test-screenshots-ownership.py` |
| Host bootstrap, Homebrew retries, Kitty clipboard, parity targets, `.dockerignore`, `brew shellenv` removal | [Review tests](#bootstrap-tests) |
| Host bootstrap, XDG roots, casks, shell profiles, Gitleaks hook | [Lifecycle tests](#bootstrap-tests) |
| Gitleaks allowlist or `.gitleaks.toml` | `python3 scripts/test-gitleaks-allowlist.py` |
| Prefix removal | `bash scripts/test-remove-prefix.sh` |
| Mobile tooling | `bash scripts/test-mobile-tooling.sh` |
| Commit message rules | `python3 scripts/test-commit-msg.py` |
| `poetry.lock` dependency versions | `make deps-audit` (osv-scanner; network) |
| Lint rules or multiple roles | `make lint` for YAML, Ansible, Neovim Lua and Markdown, plus applicable regressions |
| Linux installs, deployment, Linux behavior, Docker context rules or parity harness | [Ubuntu parity](#ubuntu-parity) |

Include inventory overrides of Git pins in the playbook contract checks.
The screenshots suite runs `test-osx-preferences.swift` only on macOS. Report it as skipped elsewhere.

### Bootstrap tests

Run both suites for host bootstrap changes, including Homebrew installer pins and checksums.
For lazy.nvim bootstrap changes, use `python3 scripts/test-nvim-bootstrap.py` and the
[Neovim suites](#neovim-tests).

- Review tests — `python3 scripts/test-review-bootstrap.py`
- Lifecycle tests — `python3 scripts/test-bootstrap-lifecycle.py`

### Deployment tests

- Run all [deployment and ownership checks](README.md#deployment-and-ownership) and
  `test-playbook-contract.py` from [Bootstrap and installation](README.md#bootstrap-and-installation).
- For ownership changes, verify repeated installs, repeated removals, restoration after uninstall and safe retries
  after partial installs. Check that edits survive reinstall and uninstall and that reinstall respects local deletions.

### Neovim tests

Run [Neovim suites](README.md#neovim-tests) from the repository root with installed plugins and tools.
`test-nvim-root.lua` always uses the repository config. Only `test-nvim-integrations.lua`, `test-nvim-oxc.lua`
and `test-nvim-languages.lua` accept `DOTFILES_NVIM_CONFIG` to override that default.
Unset `DOTFILES_NVIM_CONFIG` when verifying repository changes so an inherited override cannot select live files.
Run all four for changes to shared helpers, plugin loading, plugin revisions or multiple integrations.

### Ubuntu parity

Use the first matching rule. [Both targets](README.md#ubuntu-parity) require Docker and network access.
Explicitly set `MINIMAL=false` for full coverage because Make inherits `MINIMAL` from the environment.

1. Skip parity for documentation-only or macOS-only changes. Also skip for isolated regression tests
   or configuration edits such as keymaps when targeted tests cover them and they leave provisioning,
   Linux behavior, deployment, Docker context selection and the parity harness unchanged.
2. Run `make ubuntu-check MINIMAL=false` (hours) if any affected formula falls outside
   [`brew_formulas_minimal`](inventory/group_vars/linux.yaml). Fast parity covers only that subset.
3. Run `make ubuntu-check-fast` for other Linux install, deployment, Linux behavior, Docker context selection
   or parity harness changes.

### Missing prerequisites and failures

- Read test summaries. A zero exit code can hide a fully skipped suite. Report missing prerequisites and
  obtain authorization before installing dependencies or starting system services.
- Diagnose failures, fix task-related regressions and rerun affected checks. Continue independent checks.
  Classify failures as pre-existing only with evidence. Leave unrelated failures alone unless asked.

## Code review

Confirm findings with targeted, non-destructive checks. Order by severity and separate defects from suggestions.
Give locations, impact, reproduction conditions and a focused fix. Prioritize ownership, install/uninstall symmetry
and user-visible regressions. Flag weakened tests and unrelated changes. Report verification gaps and state
when no actionable issues remain.

## Commit messages

The [hook](scripts/check-commit-msg.py) rejects empty and whitespace-padded subjects. Autosquash prefixes
(`fixup!`, `squash!`, `amend!`) skip further checks on capitalization, length, punctuation and selected patterns.

Start the final subject with a capitalized imperative verb. Describe one logical change in at most 100 characters.
Omit conventional prefixes, trailing periods, co-author and AI-attribution trailers. Do not highlight upstream
derivations of the Neovim config in commit messages.

## Definition of done

- Review `git status --short` and the final diff. Read new untracked task files in full. Check their whitespace,
  references and applicable lint separately, and account for them in the delivery.
- Run `git diff --check` and, for staged changes, `git diff --cached --check`.
- Report changes and user-visible effects, checks passed, failed or skipped and the reasons for failures
  or skips. Explain their impact, remaining uncertainty and any required follow-up.
