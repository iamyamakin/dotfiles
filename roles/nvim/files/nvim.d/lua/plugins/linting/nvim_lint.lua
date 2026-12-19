return {
    'mfussenegger/nvim-lint',
    event = { 'BufReadPost', 'BufNewFile', 'BufWritePre' },
    dependencies = { 'mason-org/mason.nvim' },
    opts = {
        events = { 'BufWritePost', 'BufReadPost', 'InsertLeave' },
        linters_by_ft = {},
        linters = {},
    },
    config = function(_, opts)
        local function debounce(ms, fn)
            local timer = vim.uv.new_timer()

            return function(...)
                local argv = { ... }

                if timer ~= nil then
                    timer:start(ms, 0, function()
                        timer:stop()
                        vim.schedule_wrap(fn)(unpack(argv))
                    end)
                end
            end
        end

        local lint = require('lint')

        for name, linter in pairs(opts.linters) do
            if type(linter) == 'table' and type(lint.linters[name]) == 'table' then
                lint.linters[name] = vim.tbl_deep_extend('force', lint.linters[name], linter)
                if type(linter.prepend_args) == 'table' then
                    lint.linters[name].args = lint.linters[name].args or {}
                    for i, arg in ipairs(linter.prepend_args) do
                        table.insert(lint.linters[name].args, i, arg)
                    end
                end
            else
                lint.linters[name] = linter
            end
        end

        lint.linters_by_ft = opts.linters_by_ft

        local function run_lint()
            local names = lint._resolve_linter_by_ft(vim.bo.filetype)
            names = vim.list_extend({}, names)

            if #names == 0 then vim.list_extend(names, lint.linters_by_ft['_'] or {}) end

            vim.list_extend(names, lint.linters_by_ft['*'] or {})

            local ctx = { filename = vim.api.nvim_buf_get_name(0) }
            ctx.dirname = vim.fn.fnamemodify(ctx.filename, ':h')
            names = vim.tbl_filter(function(name)
                local linter = lint.linters[name]
                if not linter then GlobalUtils.warn('Linter not found: ' .. name, { title = 'nvim-lint' }) end

                return linter and not (type(linter) == 'table' and linter.condition and not linter.condition(ctx))
            end, names)

            if #names > 0 then lint.try_lint(names) end
        end

        vim.api.nvim_create_autocmd(opts.events, {
            group = vim.api.nvim_create_augroup('nvim-lint', { clear = true }),
            callback = debounce(100, run_lint),
        })
    end,
}
