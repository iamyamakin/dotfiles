return {
    {
        'mason-org/mason.nvim',
        optional = true,
        opts = {
            ensure_installed = {
                'biome',
                'prettier',
            },
        },
    },
    {
        'neovim/nvim-lspconfig',
        optional = true,
        opts = {
            servers = {
                vue_ls = {},
                vtsls = {},
            },
        },
    },
    {
        'neovim/nvim-lspconfig',
        optional = true,
        opts = function(_, opts)
            local function mason_package_path(package_name, relative_path)
                local ok, registry = pcall(require, 'mason-registry')
                if not ok then return end

                local pkg_ok, package = pcall(registry.get_package, package_name)
                if not pkg_ok then return end

                return package:get_install_path() .. relative_path
            end

            local vtsls = opts.servers and opts.servers.vtsls
            if not vtsls then return end

            vtsls.filetypes = vtsls.filetypes or {}
            if not vim.tbl_contains(vtsls.filetypes, 'vue') then table.insert(vtsls.filetypes, 'vue') end

            local vue_language_server = mason_package_path('vue-language-server', '/node_modules/@vue/language-server')
            if not vue_language_server then return end

            local global_plugins = vim.tbl_get(vtsls, 'settings', 'vtsls', 'tsserver', 'globalPlugins') or {}

            local has_vue_plugin = vim.iter(global_plugins)
                :any(function(plugin) return plugin.name == '@vue/typescript-plugin' end)
            if not has_vue_plugin then
                table.insert(global_plugins, {
                    name = '@vue/typescript-plugin',
                    location = vue_language_server,
                    languages = { 'vue' },
                    configNamespace = 'typescript',
                    enableForWorkspaceTypeScriptVersions = true,
                })
            end

            vtsls.settings = vim.tbl_deep_extend('force', vtsls.settings or {}, {
                vtsls = {
                    tsserver = {
                        globalPlugins = global_plugins,
                    },
                },
            })
        end,
    },
    {
        'stevearc/conform.nvim',
        optional = true,
        opts = {
            formatters_by_ft = {
                vue = { 'biome', 'prettier' },
            },
        },
    },
    {
        'nvim-treesitter/nvim-treesitter',
        optional = true,
        opts = {
            ensure_installed = {
                'vue',
            },
        },
    },
}
