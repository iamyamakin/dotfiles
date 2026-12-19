return {
    {
        'nvim-treesitter/nvim-treesitter',
        branch = 'main',
        version = false,
        event = { 'BufReadPost', 'BufNewFile', 'BufWritePre', 'VeryLazy' },
        build = function()
            local ts = require('nvim-treesitter')
            if not ts.get_installed then
                GlobalUtils.error('Please restart Neovim and run `:TSUpdate` to use the nvim-treesitter main branch.')
                return
            end
            package.loaded['utils.treesitter'] = nil
            GlobalUtils.treesitter.build(function() ts.update(nil, { summary = true }) end)
        end,
        cmd = { 'TSUpdate', 'TSInstall', 'TSLog', 'TSUninstall' },
        lazy = vim.fn.argc(-1) == 0,
        opts = {
            highlight = { enable = true },
            indent = { enable = true },
            folds = { enable = true },
            ensure_installed = {
                'c',
                'diff',
                'editorconfig',
                'jq',
                'latex',
                'query',
                'regex',
                'svelte',
                'typst',
            },
        },
        opts_extend = { 'ensure_installed' },
        config = function(_, opts)
            local ts = require('nvim-treesitter')

            setmetatable(require('nvim-treesitter.install'), {
                __newindex = function(_, key)
                    if key == 'compilers' then
                        vim.schedule(
                            function()
                                GlobalUtils.error({
                                    'Setting custom compilers for `nvim-treesitter` is no longer supported.',
                                    '',
                                    'For more info, see:',
                                    '- https://docs.rs/cc/latest/cc/#compile-time-requirements',
                                })
                            end
                        )
                    end
                end,
            })

            if not ts.get_installed or not ts.install then
                GlobalUtils.error('Please run `:Lazy update nvim-treesitter` to use the nvim-treesitter main branch.')
                return
            end

            if type(opts.ensure_installed) == 'table' then
                opts.ensure_installed = GlobalUtils.dedup(opts.ensure_installed)
            else
                GlobalUtils.error('nvim-treesitter opts.ensure_installed must be a table')
                return
            end

            ts.setup(opts)
            GlobalUtils.treesitter.get_installed(true)

            local install = vim.tbl_filter(
                function(lang) return not GlobalUtils.treesitter.have(lang) end,
                opts.ensure_installed or {}
            )

            if #install > 0 then
                GlobalUtils.treesitter.build(function()
                    ts.install(install, { summary = true })
                        :await(function() GlobalUtils.treesitter.get_installed(true) end)
                end)
            end

            vim.api.nvim_create_autocmd('FileType', {
                group = vim.api.nvim_create_augroup('globalutils_treesitter', { clear = true }),
                callback = function(event)
                    local filetype = event.match
                    local lang = vim.treesitter.language.get_lang(filetype)
                    if not GlobalUtils.treesitter.have(filetype) then return end

                    local function enabled(feature, query)
                        local cfg = opts[feature] or {}
                        return cfg.enable ~= false
                            and not (type(cfg.disable) == 'table' and vim.tbl_contains(cfg.disable, lang))
                            and GlobalUtils.treesitter.have(filetype, query)
                    end

                    if enabled('highlight', 'highlights') then pcall(vim.treesitter.start, event.buf) end

                    if enabled('indent', 'indents') then
                        local default = vim.api.nvim_get_option_info2('indentexpr', { buf = event.buf }).default
                        if vim.bo[event.buf].indentexpr == default then
                            vim.bo[event.buf].indentexpr = 'v:lua.GlobalUtils.treesitter.indentexpr()'
                        end
                    end

                    if enabled('folds', 'folds') then
                        GlobalUtils.use_foldexpr('v:lua.GlobalUtils.treesitter.foldexpr()')
                    end
                end,
            })
        end,
    },
}
