local function modify_tags(flag, prompt)
    local buf = vim.api.nvim_get_current_buf()
    local cursor = vim.api.nvim_win_get_cursor(0)
    local offset = vim.api.nvim_buf_get_offset(buf, cursor[1] - 1) + cursor[2]
    local tick = vim.api.nvim_buf_get_changedtick(buf)

    vim.ui.input({ prompt = prompt }, function(tags)
        if not tags or tags == '' or not vim.api.nvim_buf_is_loaded(buf) then return end
        if vim.api.nvim_buf_get_changedtick(buf) ~= tick then
            vim.notify('Buffer changed while entering tags. Select the struct again.', vim.log.levels.WARN)
            return
        end

        local source = table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false), '\n') .. '\n'
        -- The archive key identifies the in-memory file, including for unnamed buffers.
        local archive = ('buffer.go\n%d\n%s'):format(#source, source)
        local command = {
            'gomodifytags',
            '-modified',
            '-file',
            'buffer.go',
            '-offset',
            tostring(offset),
            '-format',
            'json',
            flag,
            tags,
        }
        local ok, output = pcall(vim.fn.system, command, archive)
        if not ok or vim.v.shell_error ~= 0 then
            vim.notify('gomodifytags: ' .. vim.trim(output), vim.log.levels.ERROR)
            return
        end

        local edit = vim.json.decode(output)
        if edit.errors and #edit.errors > 0 then
            vim.notify(table.concat(edit.errors, '\n'), vim.log.levels.ERROR)
            return
        end
        vim.api.nvim_buf_set_lines(buf, edit.start - 1, edit['end'], true, edit.lines)
    end)
end

return {
    {
        'mason-org/mason.nvim',
        optional = true,
        opts = {
            ensure_installed = {
                'goimports',
                'gofumpt',
                'golangci-lint',
                'gomodifytags',
                'impl',
            },
        },
    },
    {
        'neovim/nvim-lspconfig',
        optional = true,
        opts = {
            servers = {
                gopls = {
                    settings = {
                        gopls = {
                            analyses = {
                                nilness = true,
                                unusedparams = true,
                                unusedwrite = true,
                                useany = true,
                            },
                            codelenses = {
                                gc_details = false,
                                generate = true,
                                regenerate_cgo = true,
                                run_govulncheck = true,
                                test = true,
                                tidy = true,
                                upgrade_dependency = true,
                                vendor = true,
                            },
                            completeUnimported = true,
                            directoryFilters = { '-.git', '-.vscode', '-.idea', '-.vscode-test', '-node_modules' },
                            gofumpt = true,
                            hints = {
                                assignVariableTypes = true,
                                compositeLiteralFields = true,
                                compositeLiteralTypes = true,
                                constantValues = true,
                                functionTypeParameters = true,
                                parameterNames = true,
                                rangeVariableTypes = true,
                            },
                            semanticTokens = true,
                            staticcheck = true,
                            usePlaceholders = true,
                        },
                    },
                    keys = {
                        {
                            '<leader>cgt',
                            function() modify_tags('-add-tags', 'Add tags: ') end,
                            desc = 'Add struct tags',
                            ft = 'go',
                        },
                        {
                            '<leader>cgT',
                            function() modify_tags('-remove-tags', 'Remove tags: ') end,
                            desc = 'Remove struct tags',
                            ft = 'go',
                        },
                        {
                            '<leader>cgi',
                            function()
                                vim.ui.input({ prompt = 'Interface to implement: ' }, function(iface)
                                    if iface then
                                        vim.ui.input({ prompt = 'Receiver name: ' }, function(recv)
                                            if recv then
                                                local cmd = string.format(
                                                    'impl %s %s',
                                                    vim.fn.shellescape(recv),
                                                    vim.fn.shellescape(iface)
                                                )
                                                vim.fn.execute('r!' .. cmd)
                                            end
                                        end)
                                    end
                                end)
                            end,
                            desc = 'Implement interface',
                            ft = 'go',
                        },
                    },
                },
            },
            setup = {
                gopls = function()
                    GlobalUtils.lsp.on_attach(function(client, _)
                        if not client.server_capabilities.semanticTokensProvider then
                            local semantic = client.config.capabilities.textDocument.semanticTokens

                            client.server_capabilities.semanticTokensProvider = {
                                full = true,
                                legend = {
                                    tokenTypes = semantic.tokenTypes,
                                    tokenModifiers = semantic.tokenModifiers,
                                },
                                range = true,
                            }
                        end
                    end, 'gopls')
                end,
            },
        },
    },
    {
        'mfussenegger/nvim-lint',
        optional = true,
        opts = {
            linters_by_ft = {
                go = { 'golangcilint' },
            },
        },
    },
    {
        'stevearc/conform.nvim',
        optional = true,
        opts = {
            formatters_by_ft = {
                go = { 'goimports', 'gofumpt' },
            },
        },
    },
    {
        'nvim-treesitter/nvim-treesitter',
        optional = true,
        opts = {
            ensure_installed = {
                'go',
                'gomod',
                'gosum',
                'gowork',
            },
        },
    },
}
