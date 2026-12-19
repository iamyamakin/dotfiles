if vim.fn.has('nvim-0.13') ~= 1 then
    if #vim.api.nvim_list_uis() == 0 then
        io.stderr:write('This config requires Neovim >= 0.13.0\n')
        os.exit(1)
    end
    vim.api.nvim_echo({ { 'This config requires Neovim >= 0.13.0', 'ErrorMsg' } }, true, {})
    vim.cmd('qa!')
end

_G.GlobalUtils = require('utils')

local lazypath = vim.fn.stdpath('data') .. '/lazy/lazy.nvim'

if not vim.uv.fs_stat(lazypath) then
    local out = vim.fn.system({
        'git',
        'clone',
        '--filter=blob:none',
        '--branch=stable',
        'https://github.com/folke/lazy.nvim.git',
        lazypath,
    })

    if vim.v.shell_error ~= 0 then
        if #vim.api.nvim_list_uis() == 0 then
            io.stderr:write('Failed to clone lazy.nvim:\n', out, '\n')
            os.exit(1)
        end
        vim.api.nvim_echo({
            { 'Failed to clone lazy.nvim:\n', 'ErrorMsg' },
            { out, 'WarningMsg' },
            { '\nPress any key to exit...' },
        }, true, {})
        vim.fn.getchar()
        os.exit(1)
    end
end
vim.opt.rtp:prepend(lazypath)

GlobalUtils.root.setup()
GlobalUtils.format.setup()

local function load(modname)
    if require('lazy.core.cache').find(modname)[1] then
        GlobalUtils.try(function() require(modname) end, { msg = 'Failed loading ' .. modname })
    end
end

local is_argc_empty = vim.fn.argc(-1) == 0

if not is_argc_empty then load('configs.autocmds') end

vim.api.nvim_create_autocmd('User', {
    group = vim.api.nvim_create_augroup('LazyVimStartup', { clear = true }),
    pattern = 'VeryLazy',
    callback = function()
        if is_argc_empty then load('configs.autocmds') end
        load('configs.keymaps')
    end,
})

load('configs.options')

require('lazy').setup({
    spec = {
        { import = 'plugins.colorschemes' },
        { import = 'plugins.coding' },
        { import = 'plugins.editor' },
        { import = 'plugins.formatting' },
        { import = 'plugins.linting' },
        { import = 'plugins.lsp.mason' },
        { import = 'plugins.lsp.nvim_lspconfig' },
        { import = 'plugins.treesitter' },
        { import = 'plugins.langs' },
        { import = 'plugins.dap' },
        { import = 'plugins.ui' },
        { import = 'plugins.misc' },
        { import = 'plugins.ai' },
    },
    defaults = {
        lazy = false,
        version = false,
    },
    install = { colorscheme = { 'onedark_dark' } },
    checker = {
        enabled = true,
        notify = false,
    },
    change_detection = { notify = false },
    performance = {
        rtp = {
            disabled_plugins = {
                'gzip',
                'netrwPlugin',
                'tarPlugin',
                'tohtml',
                'tutor',
                'zipPlugin',
            },
        },
    },
})

vim.cmd([[colorscheme onedark_dark]])
