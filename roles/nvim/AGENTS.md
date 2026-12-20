# Neovim role

Follow the [repository instructions](../../AGENTS.md), including the [test rules](../../AGENTS.md#neovim-tests).

## Configuration

- [files/nvim.d](files/nvim.d) is self-contained. [init.lua](files/nvim.d/init.lua) bootstraps lazy.nvim
  and imports the `plugins.*` categories. Shared helpers in `lua/utils` are exposed as `GlobalUtils`.
  Settings live in `lua/configs`.
- The bootstrap is fail-closed ([utils/bootstrap.lua](files/nvim.d/lua/utils/bootstrap.lua), SEC-004):
  it runs only the `lazy.nvim` commit pinned in [lazy-lock.json](files/nvim.d/lazy-lock.json), from a
  pristine checkout, and exits with a diagnostic before any lazy.nvim code executes if the lockfile is
  missing, the pin is not a full 40-hex SHA, the commit cannot be fetched/checked out, or the worktree
  is dirty. There is no fallback to a moving branch, and it never resets or cleans local changes. A
  missing lockfile is therefore an error, not a silent `stable` clone.
- Verify version-sensitive changes against the minimum version in `init.lua`. Follow existing API conventions
  such as `vim.uri`, `vim.hl.hl_op`, `nvim_win_resize` and the `buf=` autocmd key.

## Plugins and tools

- Plugin revisions are pinned in [lazy-lock.json](files/nvim.d/lazy-lock.json). The installer seeds it
  once and never overwrites the live copy. Mason's `ensure_installed` checks presence without pinning versions;
  moving Mason tools are an [accepted risk](../../README.md#supply-chain-pins-and-accepted-risks).
- Use `make nvim-lock` only for intentional plugin updates. It replaces the repository lockfile with the live copy.
  Preserve pending edits before syncing, check the diff for unrelated revisions and rerun the headless suites.
- When plugin revisions change, compare the installed commits used by tests with the repository lockfile.
  Report mismatches as gaps in verification. Never update installed plugins without explicit authorization.
- Deno support was deliberately removed; do not reintroduce it (servers, Mason packages or formulas).

## Live configuration

- Resolve the installed directory `${XDG_CONFIG_HOME:-$HOME/.config}/nvim` before inspecting or deploying files.
- Before copying, explain that manual copies can look like local edits. Reinstall may skip updates and
  uninstall may skip restoration. Never rewrite ownership records to mark a manual copy as managed.
- For explicitly requested narrow deployments, inspect each destination file and its parent directories.
  Verify the configuration root is a real directory. Never follow unexpected symlinks or overwrite local edits
  or deletions. Prefer deployment records to establish ownership. Compare files with committed history as
  supporting evidence. After copying, byte-compare the files with their sources.
- Before a live headless startup, verify that lazy.nvim, required plugins and tools are installed. If startup
  could trigger bootstrap, installation or updates without explicit authorization, skip it and report the gap.
  Otherwise run the startup check after deployment.
