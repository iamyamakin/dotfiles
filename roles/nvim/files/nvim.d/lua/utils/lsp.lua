local action = setmetatable({}, {
    __index = function(_, action)
        return function()
            vim.lsp.buf.code_action({
                apply = true,
                context = {
                    diagnostics = {},
                    only = { action },
                },
            })
        end
    end,
})
local supports_method = {}

local function check_methods(client, buffer)
    if not vim.api.nvim_buf_is_valid(buffer) or not vim.bo[buffer].buflisted or vim.bo[buffer].buftype == 'nofile' then
        return
    end
    for method, clients in pairs(supports_method) do
        clients[client] = clients[client] or {}
        if not clients[client][buffer] then
            if client:supports_method(method, buffer) then
                clients[client][buffer] = true
                vim.api.nvim_exec_autocmds('User', {
                    pattern = 'LspSupportsMethod',
                    data = { client_id = client.id, buffer = buffer, method = method },
                })
            end
        end
    end
end

local function execute(opts)
    local params = {
        command = opts.command,
        arguments = opts.arguments,
    }
    if opts.open then
        require('trouble').open({
            mode = 'lsp_command',
            params = params,
        })
    else
        local filter = opts.filter or {}
        filter = type(filter) == 'string' and { name = filter } or filter
        local buffer = vim.api.nvim_get_current_buf()
        local client = vim.lsp.get_clients(vim.tbl_extend('force', {}, filter, { bufnr = buffer }))[1]

        if not client then
            GlobalUtils.warn('No LSP client available for command: ' .. opts.command)
            return
        end

        params.title = opts.title
        return client:exec_cmd(params, { bufnr = buffer }, opts.handler)
    end
end

local function get_clients(opts)
    local result = vim.lsp.get_clients(opts)

    if opts and opts.filter then result = vim.tbl_filter(opts.filter, result) end

    return result
end

local function format(opts)
    local defaults = GlobalUtils.opts('nvim-lspconfig').format or {}
    vim.lsp.buf.format(vim.tbl_extend('force', {}, defaults, opts or {}))
end

local function uses_default_formatter(client)
    for _, registered in ipairs(GlobalUtils.format.formatters) do
        if registered.primary == false and registered.filter == client.name then return false end
    end
    return true
end

local function formatter(opts)
    opts = opts or {}

    local filter = opts.filter or { filter = uses_default_formatter }

    filter = type(filter) == 'string' and { name = filter } or filter

    local result = {
        name = 'LSP',
        primary = true,
        priority = 1,
        format = function(buf) format(GlobalUtils.merge({}, filter, { bufnr = buf })) end,
        sources = function(buf)
            local clients = get_clients(GlobalUtils.merge({}, filter, { bufnr = buf }))
            local result = vim.tbl_filter(
                function(client)
                    return client:supports_method('textDocument/formatting')
                        or client:supports_method('textDocument/rangeFormatting')
                end,
                clients
            )

            return vim.tbl_map(function(client) return client.name end, result)
        end,
    }

    return GlobalUtils.merge(result, opts)
end

local function get_config(server) return rawget(require('lspconfig.configs'), server) end

local function is_enabled(server)
    local config = get_config(server)

    return config and config.enabled ~= false
end

local function on_attach(fn, name)
    vim.api.nvim_create_autocmd('LspAttach', {
        callback = function(args)
            local buffer = args.buf
            local client = vim.lsp.get_client_by_id(args.data.client_id)

            if client and (not name or client.name == name) then return fn(client, buffer) end
        end,
    })
end

local function on_dynamic_capability(fn, opts)
    return vim.api.nvim_create_autocmd('User', {
        pattern = 'LspDynamicCapability',
        group = opts and opts.group or nil,
        callback = function(args)
            local client = vim.lsp.get_client_by_id(args.data.client_id)

            if client then return fn(client, args.data.buffer) end
        end,
    })
end

local function on_supports_method(method, fn)
    supports_method[method] = supports_method[method] or setmetatable({}, { __mode = 'k' })

    return vim.api.nvim_create_autocmd('User', {
        pattern = 'LspSupportsMethod',
        callback = function(args)
            local client = vim.lsp.get_client_by_id(args.data.client_id)
            local buffer = args.data.buffer

            if client and method == args.data.method then return fn(client, buffer) end
        end,
    })
end

local function setup()
    local register_capability = vim.lsp.handlers['client/registerCapability']

    vim.lsp.handlers['client/registerCapability'] = function(err, res, context)
        local result = register_capability(err, res, context)
        local client = vim.lsp.get_client_by_id(context.client_id)

        if client then
            for buffer in pairs(client.attached_buffers) do
                vim.api.nvim_exec_autocmds('User', {
                    pattern = 'LspDynamicCapability',
                    data = { client_id = client.id, buffer = buffer },
                })
            end
        end

        return result
    end
    on_attach(check_methods)
    on_dynamic_capability(check_methods)
    vim.api.nvim_create_autocmd('LspDetach', {
        group = vim.api.nvim_create_augroup('globalutils_lsp_capabilities', { clear = true }),
        callback = function(event)
            for _, clients in pairs(supports_method) do
                for client, buffers in pairs(clients) do
                    if client.id == event.data.client_id then buffers[event.buf] = nil end
                end
            end
        end,
    })
end

local function toggle_client(name)
    if vim.lsp.config[name] == nil then return end

    local found = false

    for _, client in pairs(vim.lsp.get_clients({ name = name })) do
        found = true
        client:stop(true)
        vim.notify(client.name .. ': stopped')
    end
    if not found then
        vim.lsp.start(vim.lsp.config[name])
        vim.notify(name .. ': started')
    end
end

return {
    action = action,
    format = format,
    formatter = formatter,
    execute = execute,
    get_clients = get_clients,
    get_config = get_config,
    is_enabled = is_enabled,
    on_attach = on_attach,
    on_dynamic_capability = on_dynamic_capability,
    on_supports_method = on_supports_method,
    setup = setup,
    toggle_client = toggle_client,
}
