return {
    'saghen/blink.cmp',
    version = '*',
    event = { 'InsertEnter', 'CmdlineEnter' },
    dependencies = { 'rafamadriz/friendly-snippets' },
    opts = {
        keymap = {
            preset = 'default',
        },
        appearance = {
            kind_icons = GlobalUtils.icons.kinds,
            nerd_font_variant = 'mono',
            use_nvim_cmp_as_default = false,
        },
        completion = {
            menu = {
                auto_show = true,
                auto_show_delay_ms = 0,
                draw = {
                    treesitter = { 'lsp' },
                },
            },
            documentation = {
                auto_show = true,
                auto_show_delay_ms = 200,
            },
        },
        sources = {
            default = { 'lsp', 'path', 'snippets', 'buffer' },
            per_filetype = {
                lua = { inherit_defaults = true, 'lazydev' },
            },
            providers = {
                lazydev = {
                    name = 'LazyDev',
                    module = 'lazydev.integrations.blink',
                    score_offset = 100,
                },
            },
        },
        cmdline = {
            enabled = true,
            keymap = {
                preset = 'cmdline',
                ['<Right>'] = false,
                ['<Left>'] = false,
            },
            completion = {
                list = {
                    selection = {
                        preselect = false,
                    },
                },
                menu = {
                    auto_show = function() return vim.fn.getcmdtype() == ':' end,
                },
                ghost_text = {
                    enabled = true,
                },
            },
        },
    },
    opts_extend = {
        'sources.default',
    },
    config = function(_, opts) require('blink.cmp').setup(opts) end,
}
