local ts_lsp = vim.g.lazyvim_ts_lsp
-- TS7 renamed the native server; nvim-lspconfig deprecates tsgo in favor of tsc.
if ts_lsp == 'tsgo' then ts_lsp = 'tsc' end
if ts_lsp ~= 'vtsls' and ts_lsp ~= 'tsc' then ts_lsp = 'vtsls' end
vim.g.lazyvim_ts_lsp = ts_lsp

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
                ts_ls = {
                    enabled = false,
                },
                tsserver = {
                    enabled = false,
                },
                tsgo = {
                    enabled = false,
                },
                tsc = {
                    enabled = ts_lsp == 'tsc',
                },
                vtsls = {
                    enabled = ts_lsp == 'vtsls',
                    filetypes = {
                        'javascript',
                        'javascriptreact',
                        'javascript.jsx',
                        'typescript',
                        'typescriptreact',
                        'typescript.tsx',
                    },
                    settings = {
                        complete_function_calls = true,
                        vtsls = {
                            enableMoveToFileCodeAction = true,
                            autoUseWorkspaceTsdk = true,
                            experimental = {
                                maxInlayHintLength = 30,
                                completion = {
                                    enableServerSideFuzzyMatch = true,
                                },
                            },
                        },
                        typescript = {
                            updateImportsOnFileMove = { enabled = 'always' },
                            suggest = {
                                completeFunctionCalls = true,
                            },
                            inlayHints = {
                                enumMemberValues = { enabled = true },
                                functionLikeReturnTypes = { enabled = true },
                                parameterNames = { enabled = 'literals' },
                                parameterTypes = { enabled = true },
                                propertyDeclarationTypes = { enabled = true },
                                variableTypes = { enabled = false },
                            },
                        },
                    },
                    keys = {
                        {
                            'gD',
                            function()
                                local win = vim.api.nvim_get_current_win()
                                local params = vim.lsp.util.make_position_params(win, 'utf-16')

                                GlobalUtils.lsp.execute({
                                    command = 'typescript.goToSourceDefinition',
                                    arguments = { params.textDocument.uri, params.position },
                                    open = true,
                                })
                            end,
                            desc = 'Goto Source Definition',
                        },
                        {
                            'gR',
                            function()
                                GlobalUtils.lsp.execute({
                                    command = 'typescript.findAllFileReferences',
                                    arguments = { GlobalUtils.uri.from_buf(0) },
                                    open = true,
                                })
                            end,
                            desc = 'File References',
                        },
                        {
                            '<leader>co',
                            GlobalUtils.lsp.action['source.organizeImports'],
                            desc = 'Organize Imports',
                        },
                        {
                            '<leader>cM',
                            GlobalUtils.lsp.action['source.addMissingImports.ts'],
                            desc = 'Add missing imports',
                        },
                        {
                            '<leader>cu',
                            GlobalUtils.lsp.action['source.removeUnused.ts'],
                            desc = 'Remove unused imports',
                        },
                        {
                            '<leader>cD',
                            GlobalUtils.lsp.action['source.fixAll.ts'],
                            desc = 'Fix all diagnostics',
                        },
                        {
                            '<leader>cV',
                            function()
                                GlobalUtils.lsp.execute({
                                    title = 'Select TypeScript Version',
                                    filter = 'vtsls',
                                    command = 'typescript.selectTypeScriptVersion',
                                })
                            end,
                            desc = 'Select TS workspace version',
                        },
                    },
                },
            },
            setup = {
                ts_ls = function() return false end,
                vtsls = function(_, opts)
                    GlobalUtils.lsp.on_attach(function(client, _)
                        client.commands['_typescript.moveToFileRefactoring'] = function(command, _)
                            local action, uri, range = unpack(command.arguments)
                            local function move(newf)
                                client.request('workspace/executeCommand', {
                                    command = command.command,
                                    arguments = { action, uri, range, newf },
                                })
                            end
                            local fname = GlobalUtils.uri.to_fname(uri)

                            client.request('workspace/executeCommand', {
                                command = 'typescript.tsserverRequest',
                                arguments = {
                                    'getMoveToRefactoringFileSuggestions',
                                    {
                                        file = fname,
                                        startLine = range.start.line + 1,
                                        startOffset = range.start.character + 1,
                                        endLine = range['end'].line + 1,
                                        endOffset = range['end'].character + 1,
                                    },
                                },
                            }, function(_, result)
                                local files = result.body.files

                                table.insert(files, 1, 'Enter new path...')
                                vim.ui.select(files, {
                                    prompt = 'Select move destination:',
                                    format_item = function(f) return vim.fn.fnamemodify(f, ':~:.') end,
                                }, function(f)
                                    if f and f:find('^Enter new path') then
                                        vim.ui.input({
                                            prompt = 'Enter move destination:',
                                            default = vim.fn.fnamemodify(fname, ':h') .. '/',
                                            completion = 'file',
                                        }, function(newf)
                                            return newf and move(newf)
                                        end)
                                    elseif f then
                                        move(f)
                                    end
                                end)
                            end)
                        end
                    end, 'vtsls')
                    opts.settings.javascript =
                        vim.tbl_deep_extend('force', {}, opts.settings.typescript, opts.settings.javascript or {})
                end,
            },
        },
    },
    {
        'stevearc/conform.nvim',
        optional = true,
        opts = {
            formatters_by_ft = {
                typescript = { 'biome', 'prettier' },
                typescriptreact = { 'biome', 'prettier' },
            },
        },
    },
    {
        'nvim-treesitter/nvim-treesitter',
        optional = true,
        opts = {
            ensure_installed = {
                'tsx',
                'typescript',
            },
        },
    },
    {
        'mfussenegger/nvim-dap',
        optional = true,
        dependencies = {
            {
                'mason-org/mason.nvim',
                opts = function(_, opts)
                    opts.ensure_installed = opts.ensure_installed or {}
                    table.insert(opts.ensure_installed, 'js-debug-adapter')
                end,
            },
        },
        opts = function()
            local dap = require('dap')

            for _, adapterType in ipairs({ 'node', 'chrome', 'msedge' }) do
                local pwaType = 'pwa-' .. adapterType

                if not dap.adapters[pwaType] then
                    dap.adapters[pwaType] = {
                        type = 'server',
                        host = 'localhost',
                        port = '${port}',
                        executable = {
                            command = 'js-debug-adapter',
                            args = { '${port}' },
                        },
                    }
                end

                if not dap.adapters[adapterType] then
                    dap.adapters[adapterType] = function(cb, config)
                        local nativeAdapter = dap.adapters[pwaType]

                        config.type = pwaType

                        if type(nativeAdapter) == 'function' then
                            nativeAdapter(cb, config)
                        else
                            cb(nativeAdapter)
                        end
                    end
                end
            end

            local js_filetypes = { 'typescript', 'javascript', 'typescriptreact', 'javascriptreact' }
            local vscode = require('dap.ext.vscode')

            vscode.type_to_filetypes['node'] = js_filetypes
            vscode.type_to_filetypes['pwa-node'] = js_filetypes

            for _, language in ipairs(js_filetypes) do
                if not dap.configurations[language] then
                    local runtimeExecutable = nil

                    if language:find('typescript') then
                        runtimeExecutable = vim.fn.executable('tsx') == 1 and 'tsx' or 'ts-node'
                    end
                    dap.configurations[language] = {
                        {
                            type = 'pwa-node',
                            request = 'launch',
                            name = 'Launch Node.js file',
                            program = '${file}',
                            cwd = '${workspaceFolder}',
                            sourceMaps = true,
                            runtimeExecutable = runtimeExecutable,
                            skipFiles = {
                                '<node_internals>/**',
                                'node_modules/**',
                            },
                            resolveSourceMapLocations = {
                                '${workspaceFolder}/**',
                                '!**/node_modules/**',
                            },
                        },
                        {
                            type = 'pwa-node',
                            request = 'attach',
                            name = 'Attach to Node.js',
                            processId = require('dap.utils').pick_process,
                            cwd = '${workspaceFolder}',
                            sourceMaps = true,
                            runtimeExecutable = runtimeExecutable,
                            skipFiles = {
                                '<node_internals>/**',
                                'node_modules/**',
                            },
                            resolveSourceMapLocations = {
                                '${workspaceFolder}/**',
                                '!**/node_modules/**',
                            },
                        },
                    }
                end
            end
        end,
    },

    {
        'jay-babu/mason-nvim-dap.nvim',
        optional = true,
    },
    {
        'nvim-mini/mini.icons',
        opts = {
            file = {
                ['.eslintrc.js'] = { glyph = '󰱺', hl = 'MiniIconsYellow' },
                ['.node-version'] = { glyph = '', hl = 'MiniIconsGreen' },
                ['.prettierrc'] = { glyph = '', hl = 'MiniIconsPurple' },
                ['.yarnrc.yml'] = { glyph = '', hl = 'MiniIconsBlue' },
                ['eslint.config.js'] = { glyph = '󰱺', hl = 'MiniIconsYellow' },
                ['package.json'] = { glyph = '', hl = 'MiniIconsGreen' },
                ['tsconfig.json'] = { glyph = '', hl = 'MiniIconsAzure' },
                ['tsconfig.build.json'] = { glyph = '', hl = 'MiniIconsAzure' },
                ['yarn.lock'] = { glyph = '', hl = 'MiniIconsBlue' },
            },
        },
    },
}
