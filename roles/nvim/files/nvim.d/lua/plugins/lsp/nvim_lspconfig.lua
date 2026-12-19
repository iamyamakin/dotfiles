local function setup_editor(opts)
    GlobalUtils.format.register(GlobalUtils.lsp.formatter())
    GlobalUtils.lsp.on_attach(function(client, buffer) require('plugins.lsp.keymaps').on_attach(client, buffer) end)
    GlobalUtils.lsp.setup()
    GlobalUtils.lsp.on_dynamic_capability(require('plugins.lsp.keymaps').on_attach)

    vim.api.nvim_create_user_command(
        'LspClientToggle',
        function(cmd_opts) GlobalUtils.lsp.toggle_client(cmd_opts.args) end,
        { nargs = 1, complete = function() return require('mason-lspconfig').get_installed_servers() end }
    )

    if opts.inlay_hints.enabled then
        GlobalUtils.lsp.on_supports_method('textDocument/inlayHint', function(_, buffer)
            if
                vim.api.nvim_buf_is_valid(buffer)
                and vim.bo[buffer].buftype == ''
                and not vim.tbl_contains(opts.inlay_hints.exclude, vim.bo[buffer].filetype)
            then
                vim.lsp.inlay_hint.enable(true, { bufnr = buffer })
            end
        end)
    end

    if opts.folds.enabled then
        GlobalUtils.lsp.on_supports_method(
            'textDocument/foldingRange',
            function() GlobalUtils.use_foldexpr('v:lua.vim.lsp.foldexpr()') end
        )
    end

    if opts.codelens.enabled and vim.lsp.codelens then
        GlobalUtils.lsp.on_supports_method('textDocument/codeLens', function(_, buffer)
            vim.lsp.codelens.refresh()
            vim.api.nvim_create_autocmd({ 'BufEnter', 'CursorHold', 'InsertLeave' }, {
                buf = buffer,
                callback = vim.lsp.codelens.refresh,
            })
        end)
    end

    vim.diagnostic.config(vim.deepcopy(opts.diagnostics))
end

local function setup_servers(opts)
    local capabilities = vim.tbl_deep_extend(
        'force',
        {},
        vim.lsp.protocol.make_client_capabilities(),
        require('blink.cmp').get_lsp_capabilities() or {},
        opts.capabilities or {}
    )
    local servers = opts.servers or {}

    local packages = require('mason-lspconfig').get_mappings().lspconfig_to_package
    local mason_exclude = {}
    local ensure_installed = {}

    for server, setting in pairs(servers) do
        local server_opts = setting == true and {} or setting
        if server_opts == false or server_opts.enabled == false then
            mason_exclude[#mason_exclude + 1] = server
        else
            server_opts = vim.tbl_deep_extend('force', { capabilities = vim.deepcopy(capabilities) }, server_opts)
            local use_mason = server_opts.mason ~= false and packages[server] ~= nil
            if use_mason then ensure_installed[#ensure_installed + 1] = server end

            local setup = opts.setup[server] or opts.setup['*']
            if setup and setup(server, server_opts) then
                mason_exclude[#mason_exclude + 1] = server
            else
                vim.lsp.config(server, server_opts)
                if not use_mason then vim.lsp.enable(server) end
            end
        end
    end

    local mason_opts = GlobalUtils.opts('mason-lspconfig.nvim')
    ensure_installed = vim.list_extend(ensure_installed, mason_opts.ensure_installed or {})
    ensure_installed = GlobalUtils.dedup(ensure_installed)

    require('mason-lspconfig').setup({
        automatic_enable = { exclude = mason_exclude },
        ensure_installed = ensure_installed,
    })
end

return {
    'neovim/nvim-lspconfig',
    -- BufReadPre/BufNewFile mirror upstream, so the LSP attaches before the buffer is read.
    -- BufWritePre is kept as a catch-all: a buffer created with :enew and saved to a new path
    -- fires neither of the first two, and would otherwise never get an LSP client this session.
    event = { 'BufReadPre', 'BufNewFile', 'BufWritePre' },
    dependencies = {
        'mason-org/mason.nvim',
        'mason-org/mason-lspconfig.nvim',
    },
    opts = {
        diagnostics = {
            underline = true,
            update_in_insert = false,
            severity_sort = true,
            signs = {
                text = {
                    [vim.diagnostic.severity.ERROR] = GlobalUtils.icons.diagnostics.Error,
                    [vim.diagnostic.severity.WARN] = GlobalUtils.icons.diagnostics.Warn,
                    [vim.diagnostic.severity.HINT] = GlobalUtils.icons.diagnostics.Hint,
                    [vim.diagnostic.severity.INFO] = GlobalUtils.icons.diagnostics.Info,
                },
            },
        },
        inlay_hints = {
            enabled = true,
            exclude = { 'vue' },
        },
        codelens = {
            enabled = false,
        },
        folds = {
            enabled = true,
        },
        capabilities = {
            workspace = {
                fileOperations = {
                    didRename = true,
                    willRename = true,
                },
            },
        },
        format = {
            formatting_options = nil,
            timeout_ms = nil,
        },
        setup = {
            ['*'] = function(_, _) end,
        },
    },
    config = function(_, opts)
        setup_editor(opts)
        setup_servers(opts)
    end,
}
