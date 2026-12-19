-- Run: nvim --headless -u NONE -l scripts/test-nvim-languages.lua
local root = vim.env.DOTFILES_NVIM_CONFIG or vim.fn.getcwd() .. '/roles/nvim/files/nvim.d'
local data = vim.fn.stdpath('data')
vim.env.PATH = data .. '/mason/bin:' .. vim.env.PATH
for _, plugin in ipairs({ 'schemastore.nvim', 'conform.nvim', 'nvim-lint' }) do
    vim.opt.rtp:prepend(data .. '/lazy/' .. plugin)
end
local function spec(lang, plugin)
    for _, entry in ipairs(dofile(root .. '/lua/plugins/langs/' .. lang .. '.lua')) do
        if entry[1] == plugin then return entry.opts end
    end
    error('Missing ' .. plugin .. ' configuration for ' .. lang)
end

local go = spec('go', 'neovim/nvim-lspconfig').servers.gopls
local buf = vim.api.nvim_get_current_buf()
local original = { 'package example', '// 未保存', 'type Item struct {', '\tCount int', '}' }
vim.api.nvim_buf_set_lines(buf, 0, -1, false, original)
vim.api.nvim_win_set_cursor(0, { 4, 2 })
vim.ui.input = function(_, callback) callback('json') end
go.keys[1][2]()
assert(vim.api.nvim_buf_get_lines(buf, 3, 4, false)[1]:find('json:"count"', 1, true))
go.keys[2][2]()
local removed = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
assert(removed[2] == original[2] and vim.trim(removed[4]) == 'Count int')
local failure
vim.notify = function(message) failure = message end
vim.api.nvim_win_set_cursor(0, { 1, 2 })
go.keys[1][2]()
assert(failure and failure:find('offset is not inside a struct', 1, true))
assert(vim.deep_equal(removed, vim.api.nvim_buf_get_lines(buf, 0, -1, false)))
print('PASS: Go tag keys add/remove at byte offset and preserve unsaved edits after an error')

for lang, server in pairs({ json = 'jsonls', yaml = 'yamlls' }) do
    local opts = spec(lang, 'neovim/nvim-lspconfig')
    local config = opts.servers[server]
    opts.setup[server](server, config)
    vim.lsp.config(server, config)
    assert(vim.tbl_count(vim.lsp.config[server].settings[lang].schemas) > 1, 'Missing ' .. lang .. ' schema catalog')
end
print('PASS: native JSON and YAML LSP configurations receive SchemaStore catalogs')

local formatter = spec('bash', 'stevearc/conform.nvim').formatters_by_ft.sh[1]
local linter = spec('bash', 'mfussenegger/nvim-lint').linters_by_ft.sh[1]
local examples = {
    { shebang = '#!/usr/bin/env bash', code = 0 },
    { shebang = '#!/bin/sh', code = 1 },
}
for _, example in ipairs(examples) do
    local lines = { example.shebang, 'arr=(one two)', 'printf "%s\\n" "${arr[0]}"' }
    assert(vim.filetype.match({ filename = 'sample.sh', contents = lines }) == 'sh')
    local ctx = { dirname = vim.fn.tempname(), buf = buf, shiftwidth = 4 }
    local fmt = require('conform.formatters.' .. formatter)
    local fmt_args = fmt.args(nil, ctx)
    local command = { fmt.command }
    for _, arg in ipairs(fmt_args) do
        command[#command + 1] = arg == '$FILENAME' and 'sample.sh' or tostring(arg)
    end
    local stdin = table.concat(lines, '\n') .. '\n'
    assert(vim.system(command, { stdin = stdin }):wait().code == example.code)
    local lint = require('lint.linters.' .. linter)
    local lint_command = { lint.cmd }
    for _, arg in ipairs(lint.args) do
        lint_command[#lint_command + 1] = type(arg) == 'function' and arg() or arg
    end
    assert(vim.system(lint_command, { stdin = stdin }):wait().code == example.code)
end
print('PASS: shfmt and shellcheck distinguish Bash from POSIX sh in .sh files')
