return {
    {
        'b0o/schemastore.nvim',
    },
    {
        'mason-org/mason.nvim',
        optional = true,
        opts = {
            ensure_installed = {
                'prettier',
                'yamlfmt',
                'yamllint',
            },
        },
    },
    {
        'neovim/nvim-lspconfig',
        optional = true,
        opts = {
            servers = {
                yamlls = {
                    settings = {
                        yaml = {
                            capabilities = {
                                textDocument = {
                                    foldingRange = {
                                        lineFoldingOnly = true,
                                    },
                                },
                            },
                            schemaStore = {
                                enable = false,
                                url = '',
                            },
                            validate = true,
                        },
                    },
                },
            },
            setup = {
                yamlls = function(_, opts)
                    local yaml = opts.settings.yaml
                    yaml.schemas = vim.tbl_extend('keep', yaml.schemas or {}, require('schemastore').yaml.schemas())
                end,
            },
        },
    },
    {
        'stevearc/conform.nvim',
        optional = true,
        opts = {
            formatters_by_ft = {
                yaml = { 'prettier' },
                ['yaml.ansible'] = { 'yamlfmt' },
            },
        },
    },
    {
        'mfussenegger/nvim-lint',
        optional = true,
        opts = {
            linters_by_ft = {
                yaml = { 'yamllint' },
            },
        },
    },
    {
        'nvim-treesitter/nvim-treesitter',
        optional = true,
        opts = {
            ensure_installed = {
                'yaml',
            },
        },
    },
}
