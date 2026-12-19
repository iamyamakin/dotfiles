return {
    {
        'folke/sidekick.nvim',
        dependencies = { 'folke/snacks.nvim' },
        opts = {
            -- Next Edit Suggestions require the Copilot LSP server, which is not used here
            nes = { enabled = false },
            cli = {
                watch = true,
                mux = {
                    backend = 'tmux',
                    enabled = true,
                },
            },
        },
        keys = {
            {
                '<c-.>',
                function() require('sidekick.cli').focus() end,
                mode = { 'n', 'x', 'i', 't' },
                desc = 'Focus (Sidekick)',
            },
            {
                '<leader>as',
                function() require('sidekick.cli').toggle() end,
                desc = 'Toggle CLI (Sidekick)',
            },
            {
                '<leader>aS',
                function() require('sidekick.cli').select({ filter = { installed = true } }) end,
                desc = 'Select CLI (Sidekick)',
            },
            {
                '<leader>ad',
                function() require('sidekick.cli').close() end,
                desc = 'Detach session (Sidekick)',
            },
            {
                '<leader>at',
                function() require('sidekick.cli').send({ msg = '{this}' }) end,
                mode = { 'n', 'x' },
                desc = 'Send this (Sidekick)',
            },
            {
                '<leader>af',
                function() require('sidekick.cli').send({ msg = '{file}' }) end,
                desc = 'Send file (Sidekick)',
            },
            {
                '<leader>av',
                function() require('sidekick.cli').send({ msg = '{selection}' }) end,
                mode = 'x',
                desc = 'Send selection (Sidekick)',
            },
            {
                '<leader>aP',
                function() require('sidekick.cli').prompt() end,
                mode = { 'n', 'x' },
                desc = 'Select prompt (Sidekick)',
            },
        },
    },
    {
        'nvim-lualine/lualine.nvim',
        optional = true,
        opts = function(_, opts)
            table.insert(opts.sections.lualine_x, 2, {
                function()
                    local sessions = require('sidekick.status').cli()

                    return ' ' .. (#sessions > 1 and #sessions or '')
                end,
                cond = function() return package.loaded['sidekick'] and #require('sidekick.status').cli() > 0 end,
                color = function() return { fg = GlobalUtils.color('Special') } end,
            })
        end,
    },
    {
        'folke/snacks.nvim',
        optional = true,
        opts = {
            picker = {
                actions = {
                    sidekick_send = function(...) return require('sidekick.cli.picker.snacks').send(...) end,
                },
                win = {
                    input = {
                        keys = {
                            ['<a-a>'] = { 'sidekick_send', mode = { 'n', 'i' } },
                        },
                    },
                },
            },
        },
    },
}
