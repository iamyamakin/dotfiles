-- Run: nvim --headless -u NONE -l scripts/test-nvim-oxc.lua
local config = vim.env.DOTFILES_NVIM_CONFIG or vim.fn.getcwd() .. '/roles/nvim/files/nvim.d'
local function load(path) return dofile(config .. '/lua/' .. path .. '.lua') end
local function equal(expected, actual) assert(vim.deep_equal(expected, actual), vim.inspect(actual)) end
local temp = vim.fn.tempname()
local repo = temp .. '/repo'
vim.fn.mkdir(repo .. '/packages/app/src', 'p')
vim.fn.mkdir(repo .. '/plain', 'p')
vim.fn.mkdir(repo .. '/configured', 'p')
vim.fn.mkdir(repo .. '/.git', 'p')
temp = vim.uv.fs_realpath(temp)
repo = temp .. '/repo'
local function file(path, content) vim.fn.writefile({ content or '{}' }, path) end
local function buffer(path)
    local buf = vim.api.nvim_create_buf(true, false)
    vim.api.nvim_buf_set_name(buf, path)
    return buf
end
local app = buffer(repo .. '/packages/app/src/file.tsx')
local plain = buffer(repo .. '/plain/file.tsx')
local specs = load('plugins/formatting/oxc')
local servers = specs[1].opts.servers
equal(false, servers.oxfmt.enabled)
equal(true, servers.oxlint.workspace_required)
local function lint_root(buf)
    local root
    servers.oxlint.root_dir(buf, function(path) root = path end)
    return root
end

-- A parent-directory config must not opt an unrelated Git repo into Oxc.
file(temp .. '/oxlint.config.ts')
file(temp .. '/oxfmt.config.ts')
equal(nil, lint_root(app))
file(repo .. '/packages/app/oxlint.config.ts')
equal(repo .. '/packages/app', lint_root(app))
equal(nil, lint_root(plain))
vim.fn.delete(repo .. '/packages/app/oxlint.config.ts')
file(repo .. '/.oxlintrc.jsonc')
equal(repo, lint_root(app))
print('PASS: Oxlint roots respect nested configs and repository boundaries')

local original = package.loaded.conform
local configured
package.loaded.conform = { setup = function(opts) configured = opts end }
local opts = {
    formatters_by_ft = {
        typescriptreact = { 'biome', 'prettier' },
        javascript = function() return { 'custom' } end,
        lua = { 'stylua' },
    },
}
specs[3].config(nil, opts)
package.loaded.conform = original
equal({ 'biome', 'prettier' }, configured.formatters_by_ft.typescriptreact(app))
file(repo .. '/packages/app/.oxfmtrc.json')
equal({ 'oxfmt' }, configured.formatters_by_ft.typescriptreact(app))
equal({ 'biome', 'prettier' }, configured.formatters_by_ft.typescriptreact(plain))
equal({ 'custom' }, configured.formatters_by_ft.javascript(plain))
equal({ 'stylua' }, configured.formatters_by_ft.lua)
equal(repo .. '/packages/app', configured.formatters.oxfmt.cwd(nil, { buf = app }))
vim.fn.delete(repo .. '/packages/app/.oxfmtrc.json')
equal({ 'biome', 'prettier' }, configured.formatters_by_ft.typescriptreact(app))
file(repo .. '/oxfmt.config.mts')
equal({ 'oxfmt' }, configured.formatters_by_ft.typescriptreact(plain))
print('PASS: Oxfmt selection is exclusive, dynamic and preserves non-Oxc formatters')

-- Native GraphQL config may call on_dir(nil); workspace_required prevents activation.
local lspconfig = vim.fn.stdpath('data') .. '/lazy/nvim-lspconfig'
vim.opt.rtp:prepend(lspconfig)
local native = dofile(lspconfig .. '/lsp/graphql.lua')
local graphql = vim.tbl_deep_extend('force', native, load('plugins/langs/graphql')[2].opts.servers.graphql)
equal(true, graphql.workspace_required)
local function graphql_root(buf)
    local root
    graphql.root_dir(buf, function(path) root = path end)
    return root
end
equal(nil, graphql_root(plain))
file(repo .. '/configured/graphql.config.yml', 'schema: schema.graphql')
local configured_buf = buffer(repo .. '/configured/component.tsx')
equal(repo .. '/configured', graphql_root(configured_buf))
assert(vim.tbl_contains(graphql.filetypes, 'typescriptreact'), 'embedded GraphQL support must remain')
print('PASS: GraphQL requires a configured workspace and retains embedded TSX support')
vim.fn.delete(temp, 'rf')
