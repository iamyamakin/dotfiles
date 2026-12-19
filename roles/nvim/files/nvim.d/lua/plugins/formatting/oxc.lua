local lint_configs = { '.oxlintrc.json', '.oxlintrc.jsonc', 'oxlint.config.ts', 'oxlint.config.mts' }
local format_configs = { '.oxfmtrc.json', '.oxfmtrc.jsonc', 'oxfmt.config.ts', 'oxfmt.config.mts' }
local supported = {
    'javascript',
    'javascriptreact',
    'typescript',
    'typescriptreact',
    'json',
    'jsonc',
    'vue',
    'svelte',
    'astro',
}

local function config_root(buf, markers)
    local filename = vim.api.nvim_buf_get_name(buf)
    local git = vim.fs.root(buf, '.git')
    local config = vim.fs.find(markers, {
        path = vim.fs.dirname(filename),
        upward = true,
        stop = git and vim.fs.dirname(git) or nil,
        type = 'file',
    })[1]

    return config and vim.fs.dirname(config) or nil
end

return {
    {
        'neovim/nvim-lspconfig',
        optional = true,
        opts = {
            servers = {
                oxlint = {
                    workspace_required = true,
                    root_dir = function(buf, on_dir)
                        local root = config_root(buf, lint_configs)
                        if root then on_dir(root) end
                    end,
                    settings = { fixKind = 'all' },
                },
                oxfmt = { enabled = false },
            },
        },
    },
    {
        'mason-org/mason.nvim',
        optional = true,
        opts = { ensure_installed = { 'oxfmt' } },
    },
    {
        'stevearc/conform.nvim',
        optional = true,
        -- Select after all language specs have merged their formatter lists.
        config = function(_, opts)
            opts.formatters_by_ft = opts.formatters_by_ft or {}
            for _, ft in ipairs(supported) do
                local fallback = opts.formatters_by_ft[ft]
                opts.formatters_by_ft[ft] = function(buf)
                    if config_root(buf, format_configs) then return { 'oxfmt' } end

                    return type(fallback) == 'function' and fallback(buf) or fallback or {}
                end
            end

            opts.formatters = opts.formatters or {}
            opts.formatters.oxfmt = vim.tbl_deep_extend('force', opts.formatters.oxfmt or {}, {
                require_cwd = true,
                cwd = function(_, ctx) return config_root(ctx.buf, format_configs) end,
            })
            require('conform').setup(opts)
        end,
    },
}
